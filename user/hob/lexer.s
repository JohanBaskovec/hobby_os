# =============================================================================
# lexer.s - the Hob lexer: cuts source code into tokens
# =============================================================================
#
# The compiler doesn't read source code character by character: it reads
# TOKENS, the words of the language. For
#
#     x: i64 = 0x2a;   // the answer
#
# the lexer produces six tokens, and the comment disappears:
#
#     name x   symbol :   name i64   symbol =   number 42   symbol ;
#
# How to use it:
#
#     lex_add_file(name, length)    read a file (a program is made of
#                                   several: import) -> its number
#     lex_find_file(name, length)   its number if it's read already, or -1
#     lex_select(number)            cut this file into tokens, from its start
#     lex_next()                    read the next token into the tok_ variables
#     lex_peek()                    the kind of the token AFTER the current
#                                   one, without moving (lookahead)
#     lex_rewind()                  go back to the start of the file, to read
#                                   it again (the compiler reads it twice)
#
#     tok_kind       what it is: T_NAME, T_NUMBER, T_FN, T_LBRACE... (see
#                    tokens.inc); T_EOF at the end of the file
#     tok_start      where its text starts, in the source
#     tok_len        how long its text is
#     tok_value      a number or character: its value
#                    a string: the address of its bytes, escapes decoded
#     tok_value_len  a string: how many bytes
#     tok_line       where it is in the file, counted from 1
#     tok_col
#
# An error (a character that can't start any token, a string without its
# closing quote...) prints "file:line:column: error: message" and stops the
# program. A compiler can't do anything sensible with code it can't read.
# The rest of the compiler reports its errors the same way, with tok_error.
# =============================================================================

.include "tokens.inc"

.equ MAX_FILES,     16
.equ FILE_NAME_MAX, 31
.equ F_NAME,        0           # A file's entry: its name (32 bytes)...
.equ F_NAME_LEN,    32
.equ F_SRC,         40          # ...its source...
.equ F_END,         48          # ...the 0 after it...
.equ F_STRINGS,     56          # ...and the area for decoded strings
.equ FILE_SIZE,     64
.equ FILE_SHIFT,    6

.equ QUOTE,         39          # '
.equ DOUBLE_QUOTE,  34          # "
.equ BACKSLASH,     92          # \

.section .text
.global lex_add_file, lex_find_file, lex_select, files_count, lex_file
.global lex_file_name
.global lex_next, lex_peek, lex_rewind, lex_error, tok_error, report_error
.global tok_kind, tok_start, tok_len, tok_value, tok_value_len
.global tok_line, tok_col

# -----------------------------------------------------------------------------
# lex_add_file: read a source file, and add it to the table of files.
#   a0 = the file's name, a1 = the name's length
#   returns a0 = its number (0, 1...), or -1 if the file can't be read,
#   -2 if there's not enough memory, -3 if there are too many files
#
# Memory for each file, from one sbrk:
#
#   [ the source ][ 0 ][ room for the strings' decoded bytes ]
#
# The 0 after the source marks its end, so the lexer never needs to compare
# its position with the length: it reads a 0 and stops. (A 0 byte INSIDE the
# source is an error.)
#
# Why room for strings? "a\tb" is 6 characters in the source but 3 bytes in
# the program: the lexer decodes it into this area. The decoded strings can't
# be longer than the source that contains them, so a second area the size of
# the source is always enough: no allocator needed.
# -----------------------------------------------------------------------------
lex_add_file:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s0, a0              # s0 = name
    mv      s1, a1              # s1 = its length
    li      t0, FILE_NAME_MAX   # (No file has a longer name.)
    bgtu    s1, t0, .Lload_unreadable
    la      t0, files_count
    ld      t1, 0(t0)
    li      t2, MAX_FILES
    bgeu    t1, t2, .Lload_too_many
    slli    t1, t1, FILE_SHIFT
    la      s4, files
    add     s4, s4, t1          # s4 = its entry

    li      a2, 0               # Buffer size 0: just ask for the size.
    li      a3, 0
    call    read_file
    bltz    a0, .Lload_unreadable
    mv      s2, a0              # s2 = size
    slli    a0, s2, 1           # source + the strings' area + the 0
    addi    a0, a0, 1
    call    sbrk
    li      t0, -1
    beq     a0, t0, .Lload_no_memory
    mv      s3, a0              # s3 = the source's address
    mv      a0, s0
    mv      a1, s1
    mv      a2, s3
    mv      a3, s2
    call    read_file
    bltz    a0, .Lload_unreadable

    add     t0, s3, s2          # The end marker.
    sb      zero, 0(t0)
    sd      t0, F_END(s4)
    sd      s3, F_SRC(s4)
    addi    t0, t0, 1           # The strings' area starts after it.
    sd      t0, F_STRINGS(s4)
    sd      s1, F_NAME_LEN(s4)
    li      t0, 0               # Its name, kept for error messages.
1:  beq     t0, s1, 2f
    add     t1, s0, t0
    lbu     t1, 0(t1)
    add     t2, s4, t0
    sb      t1, F_NAME(t2)
    addi    t0, t0, 1
    j       1b
2:  la      t0, files_count     # One more file.
    ld      a0, 0(t0)
    addi    t1, a0, 1
    sd      t1, 0(t0)
    j       9f
.Lload_unreadable:
    li      a0, -1
    j       9f
.Lload_no_memory:
    li      a0, -2
    j       9f
.Lload_too_many:
    li      a0, -3
9:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# lex_find_file: a0 = a name, a1 = its length -> a0 = the number of the file
# of that name, or -1 if it isn't read yet
lex_find_file:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0
    mv      s1, a1
    li      s2, 0               # s2 = the file's number
1:  la      t0, files_count
    ld      t0, 0(t0)
    bgeu    s2, t0, 2f
    slli    t0, s2, FILE_SHIFT
    la      s3, files
    add     s3, s3, t0
    ld      t0, F_NAME_LEN(s3)  # The same length...
    bne     t0, s1, 5f
    li      t0, 0               # ...and the same characters?
4:  beq     t0, s1, 3f
    add     t1, s3, t0
    lbu     t1, F_NAME(t1)
    add     t2, s0, t0
    lbu     t2, 0(t2)
    bne     t1, t2, 5f
    addi    t0, t0, 1
    j       4b
5:  addi    s2, s2, 1
    j       1b
2:  li      s2, -1
3:  mv      a0, s2
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# lex_file_name: a0 = a file's number -> a0 = its name (zero-terminated)
lex_file_name:
    slli    a0, a0, FILE_SHIFT
    la      t0, files
    add     a0, a0, t0
    addi    a0, a0, F_NAME
    ret

# lex_select: a0 = a file's number. From now on, the tokens come from this
# file, from its start.
lex_select:
    la      t0, lex_file
    sd      a0, 0(t0)
    slli    a0, a0, FILE_SHIFT
    la      t0, files
    add     t0, t0, a0
    addi    t1, t0, F_NAME
    la      t2, lex_name
    sd      t1, 0(t2)
    ld      t1, F_NAME_LEN(t0)
    la      t2, lex_name_len
    sd      t1, 0(t2)
    ld      t1, F_SRC(t0)
    la      t2, lex_src
    sd      t1, 0(t2)
    ld      t1, F_END(t0)
    la      t2, lex_end
    sd      t1, 0(t2)
    ld      t1, F_STRINGS(t0)
    la      t2, lex_strings_start
    sd      t1, 0(t2)
    j       lex_rewind

# -----------------------------------------------------------------------------
# lex_rewind: go back to the start of the source.
# The decoded strings are decoded again, into the same area.
# -----------------------------------------------------------------------------
lex_rewind:
    la      t0, lex_src
    ld      t0, 0(t0)
    la      t1, lex_pos
    sd      t0, 0(t1)
    la      t1, lex_line_start
    sd      t0, 0(t1)
    li      t0, 1
    la      t1, lex_line
    sd      t0, 0(t1)
    la      t0, lex_strings_start
    ld      t0, 0(t0)
    la      t1, lex_strings
    sd      t0, 0(t1)
    la      t1, peek_valid
    sd      zero, 0(t1)
    ret

# -----------------------------------------------------------------------------
# lex_peek: -> a0 = the kind of the next token, without moving.
#
# At the start of a statement, the compiler sees a name, x, and must know
# what follows to decide: x: (a declaration), x = (an assignment), x( (a
# call)... So the lexer reads one token ahead, and keeps it: the next
# lex_next hands it over instead of reading a new one. Each token is still
# read once, so each string is decoded once.
#
# The tok_ variables (7 of them) are in a row in memory, and so are the
# peek_ ones: copy7 copies one group to the other.
# -----------------------------------------------------------------------------
lex_peek:
    la      t0, peek_valid
    ld      t0, 0(t0)
    bnez    t0, 1f
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, tok_kind        # Keep the current token aside...
    la      a1, saved_tok
    call    copy7
    call    read_token          # ...read the next one...
    la      a0, tok_kind        # ...move it to peek_...
    la      a1, peek_kind
    call    copy7
    la      a0, saved_tok       # ...and put the current one back.
    la      a1, tok_kind
    call    copy7
    li      t0, 1
    la      t1, peek_valid
    sd      t0, 0(t1)
    ld      ra, 8(sp)
    addi    sp, sp, 16
1:  la      t0, peek_kind
    ld      a0, 0(t0)
    ret

# copy7: a0 = from, a1 = to: copy 7 double words
copy7:
    li      t0, 7
1:  ld      t1, 0(a0)
    sd      t1, 0(a1)
    addi    a0, a0, 8
    addi    a1, a1, 8
    addi    t0, t0, -1
    bnez    t0, 1b
    ret

# -----------------------------------------------------------------------------
# lex_next: move to the next token: the one peeked at, if any, else read it.
# -----------------------------------------------------------------------------
lex_next:
    la      t0, peek_valid
    ld      t1, 0(t0)
    beqz    t1, read_token
    sd      zero, 0(t0)
    la      a0, peek_kind
    la      a1, tok_kind
    j       copy7

# -----------------------------------------------------------------------------
# read_token: read the next token from the source into the tok_ variables.
#
# The first character decides what the token is:
#   a letter or _   a name, or a keyword if it's in the keyword table
#   a digit         a number
#   '               a character
#   "               a string
#   anything else   a symbol, looked up in the symbol table
#
# s0 = the position in the source, s1 = where the token started,
# s2 = where the next decoded string byte goes.
# -----------------------------------------------------------------------------
read_token:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    la      t0, lex_pos
    ld      s0, 0(t0)

    # --- Skip spaces, newlines and comments ---
.Lskip:
    lbu     t0, 0(s0)
    li      t1, ' '
    beq     t0, t1, .Lskip_one
    li      t1, '\t'
    beq     t0, t1, .Lskip_one
    li      t1, '\r'
    beq     t0, t1, .Lskip_one
    li      t1, '\n'
    bne     t0, t1, 1f
    addi    s0, s0, 1           # A new line starts after the '\n':
    la      t2, lex_line        # count it, and remember where it starts
    ld      t3, 0(t2)           # (for the column numbers).
    addi    t3, t3, 1
    sd      t3, 0(t2)
    la      t2, lex_line_start
    sd      s0, 0(t2)
    j       .Lskip
1:  li      t1, '/'             # "//": a comment, to the end of the line.
    bne     t0, t1, .Ltoken
    lbu     t2, 1(s0)
    bne     t2, t1, .Ltoken
    addi    s0, s0, 2
2:  lbu     t0, 0(s0)
    beqz    t0, .Lskip          # (The end: .Ltoken will deal with it.)
    li      t1, '\n'
    beq     t0, t1, .Lskip      # (The newline is counted above.)
    addi    s0, s0, 1
    j       2b
.Lskip_one:
    addi    s0, s0, 1
    j       .Lskip

    # --- A token starts here ---
.Ltoken:
    mv      s1, s0
    la      t1, tok_line
    la      t2, lex_line
    ld      t2, 0(t2)
    sd      t2, 0(t1)
    la      t2, lex_line_start  # column = position - line start + 1
    ld      t2, 0(t2)
    sub     t2, s0, t2
    addi    t2, t2, 1
    la      t1, tok_col
    sd      t2, 0(t1)
    la      t1, tok_value
    sd      zero, 0(t1)
    la      t1, tok_value_len
    sd      zero, 0(t1)

    lbu     t0, 0(s0)
    bnez    t0, 1f
    la      t1, lex_end         # A 0: the end of the file...
    ld      t1, 0(t1)
    li      a0, T_EOF
    beq     s0, t1, .Lfinish
    la      a0, err_zero_byte   # ...or a 0 byte inside it.
    mv      a1, s0
    call    lex_error
1:  ori     t1, t0, 0x20        # A letter? (OR 0x20 turns A-Z into a-z.)
    addi    t1, t1, -'a'
    li      t2, 26
    bltu    t1, t2, .Lname
    li      t1, '_'
    beq     t0, t1, .Lname
    addi    t1, t0, -'0'        # A digit?
    li      t2, 10
    bltu    t1, t2, .Lnumber
    li      t1, QUOTE
    beq     t0, t1, .Lchar
    li      t1, DOUBLE_QUOTE
    beq     t0, t1, .Lstring
    j       .Lsymbol

    # --- A name: letters, digits and _ ---
.Lname:
    addi    s0, s0, 1
    lbu     t0, 0(s0)
    ori     t1, t0, 0x20
    addi    t1, t1, -'a'
    li      t2, 26
    bltu    t1, t2, .Lname
    li      t1, '_'
    beq     t0, t1, .Lname
    addi    t1, t0, -'0'
    li      t2, 10
    bltu    t1, t2, .Lname
    mv      a0, s1              # Is it a keyword?
    sub     a1, s0, s1
    call    find_keyword
    j       .Lfinish

    # --- A number: decimal, 0x hexadecimal or 0b binary ---
    # a2 = base, a3 = value, a4 = number of digits
.Lnumber:
    li      a2, 10
    li      t1, '0'
    bne     t0, t1, 2f
    lbu     t2, 1(s0)           # "0x", "0b", or a lone 0?
    li      t1, 'x'
    bne     t2, t1, 1f
    li      a2, 16
    addi    s0, s0, 2
    j       2f
1:  li      t1, 'b'
    bne     t2, t1, 3f
    li      a2, 2
    addi    s0, s0, 2
    j       2f
3:  addi    t3, t2, -'0'        # 0 followed by a digit: in C, that would
    li      t4, 10              # be octal (017 = 15!). Hob has no octal,
    bltu    t3, t4, .Loctal     # and doesn't let 017 quietly mean 17
    li      t1, '_'             # either.
    beq     t2, t1, .Loctal

2:  li      a3, 0
    li      a4, 0
.Ldigit:
    lbu     t0, 0(s0)
    li      t1, '_'             # _ separates digits: 1_000_000. Skip it.
    bne     t0, t1, 1f
    addi    s0, s0, 1
    j       .Ldigit
1:  addi    t1, t0, -'0'        # t1 = the digit's value: 0-9...
    li      t2, 10
    bltu    t1, t2, 3f
    ori     t1, t0, 0x20        # ...a-f or A-F: 10-15...
    addi    t1, t1, -'a'
    li      t2, 6
    bltu    t1, t2, 2f
    li      t1, 99              # ...or not a digit at all.
    j       3f
2:  addi    t1, t1, 10
3:  bgeu    t1, a2, 4f          # Not a digit in this base: the end.
    li      t2, -1              # Too big for 64 bits? That's when
    sub     t2, t2, t1          # value * base + digit > 2^64 - 1, so when
    divu    t2, t2, a2          # value > (2^64 - 1 - digit) / base.
    bgtu    a3, t2, .Ltoo_big
    mul     a3, a3, a2
    add     a3, a3, t1
    addi    a4, a4, 1
    addi    s0, s0, 1
    j       .Ldigit
4:  ori     t1, t0, 0x20        # A letter or digit glued to the number
    addi    t1, t1, -'a'        # (12abc, 0b102, 0xfg) is a mistake.
    li      t2, 26
    bltu    t1, t2, .Lbad_digit
    addi    t1, t0, -'0'
    li      t2, 10
    bltu    t1, t2, .Lbad_digit
    beqz    a4, .Lno_digits     # "0x" alone.
    la      t1, tok_value
    sd      a3, 0(t1)
    li      a0, T_NUMBER
    j       .Lfinish

    # --- A character: 'a' or '\n' ---
.Lchar:
    addi    s0, s0, 1
    lbu     t0, 0(s0)
    li      t1, QUOTE
    beq     t0, t1, .Lempty_char
    li      t1, '\n'
    beq     t0, t1, .Lchar_not_closed
    beqz    t0, .Lchar_not_closed
    li      t1, BACKSLASH
    bne     t0, t1, 1f
    mv      a0, s0
    call    read_escape         # a0 = the value, a1 = after the escape
    mv      s0, a1
    j       2f
1:  mv      a0, t0
    addi    s0, s0, 1
2:  la      t1, tok_value
    sd      a0, 0(t1)
    lbu     t0, 0(s0)           # Now the closing quote.
    li      t1, QUOTE
    beq     t0, t1, 3f
    li      t1, '\n'            # The line ends first: it's missing.
    beq     t0, t1, .Lchar_not_closed
    beqz    t0, .Lchar_not_closed
    j       .Lchar_too_long     # Something else: 'ab'.
3:    addi    s0, s0, 1
    li      a0, T_CHAR
    j       .Lfinish

    # --- A string: "..." ---
.Lstring:
    la      t1, lex_strings     # s2 = where its decoded bytes go
    ld      s2, 0(t1)
    la      t1, tok_value
    sd      s2, 0(t1)
    addi    s0, s0, 1
1:  lbu     t0, 0(s0)
    li      t1, DOUBLE_QUOTE
    beq     t0, t1, 3f
    li      t1, '\n'            # A string must end on its line: otherwise
    beq     t0, t1, .Lstring_not_closed # one missing " would swallow
    beqz    t0, .Lstring_not_closed     # the rest of the file.
    li      t1, BACKSLASH
    bne     t0, t1, 2f
    mv      a0, s0
    call    read_escape
    mv      s0, a1
    sb      a0, 0(s2)
    addi    s2, s2, 1
    j       1b
2:  sb      t0, 0(s2)
    addi    s2, s2, 1
    addi    s0, s0, 1
    j       1b
3:  addi    s0, s0, 1
    la      t1, tok_value
    ld      t2, 0(t1)
    sub     t2, s2, t2
    la      t1, tok_value_len
    sd      t2, 0(t1)
    la      t1, lex_strings
    sd      s2, 0(t1)
    li      a0, T_STRING
    j       .Lfinish

    # --- A symbol: the first entry of the table that matches ---
    # The table lists the longest symbols first, so "<<=" is tried before
    # "<<", and "<<" before "<": the lexer always takes the longest match.
.Lsymbol:
    la      t0, symbols
1:  lbu     t1, 0(t0)           # t1 = kind (0: the end of the table)
    beqz    t1, .Lunknown
    lbu     t2, 1(t0)           # t2 = length
    addi    t3, t0, 2           # t3 = its characters
    li      t4, 0
2:  beq     t4, t2, 4f          # All of them match: found.
    add     t5, t3, t4
    lbu     t5, 0(t5)
    add     t6, s0, t4          # (The source's 0 at the end never
    lbu     t6, 0(t6)           # matches, so this can't read past it.)
    bne     t5, t6, 3f
    addi    t4, t4, 1
    j       2b
3:  add     t0, t3, t2          # Next entry.
    j       1b
4:  add     s0, s0, t2
    mv      a0, t1

    # --- Done: a0 = the kind ---
.Lfinish:
    la      t1, tok_kind
    sd      a0, 0(t1)
    la      t1, tok_start
    sd      s1, 0(t1)
    sub     t2, s0, s1
    la      t1, tok_len
    sd      t2, 0(t1)
    la      t1, lex_pos
    sd      s0, 0(t1)
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

    # --- Errors (lex_error doesn't return) ---
.Loctal:
    la      a0, err_octal
    j       1f
.Ltoo_big:
    la      a0, err_too_big
    j       1f
.Lno_digits:
    la      a0, err_no_digits
    j       1f
.Lempty_char:
    la      a0, err_empty_char
    j       1f
.Lchar_not_closed:
    la      a0, err_char_not_closed
    j       1f
.Lchar_too_long:
    la      a0, err_char_too_long
    j       1f
.Lstring_not_closed:
    la      a0, err_string_not_closed
1:  mv      a1, s1              # These point at the token's start...
    call    lex_error
.Lbad_digit:
    la      a0, err_bad_digit
    j       2f
.Lunknown:
    la      a0, err_unknown
2:  mv      a1, s0              # ...these at the offending character.
    call    lex_error

# -----------------------------------------------------------------------------
# find_keyword: is this name a keyword?
#   a0 = the name's text, a1 = its length
#   returns a0 = the keyword's kind, or T_NAME
# -----------------------------------------------------------------------------
find_keyword:
    la      t0, keywords
1:  lbu     t1, 0(t0)           # kind (0: the end of the table)
    beqz    t1, 4f
    lbu     t2, 1(t0)           # length
    addi    t3, t0, 2           # characters
    bne     t2, a1, 3f          # Different lengths: not this one.
    li      t4, 0
2:  beq     t4, a1, 5f
    add     t5, t3, t4
    lbu     t5, 0(t5)
    add     t6, a0, t4
    lbu     t6, 0(t6)
    bne     t5, t6, 3f
    addi    t4, t4, 1
    j       2b
3:  add     t0, t3, t2
    j       1b
4:  li      a0, T_NAME
    ret
5:  mv      a0, t1
    ret

# -----------------------------------------------------------------------------
# read_escape: decode an escape sequence, in a character or a string.
#   a0 = the position of the backslash
#   returns a0 = the byte's value, a1 = the position after the sequence
#
#   \n  newline (10)    \t  tab (9)     \r  carriage return (13)
#   \0  zero            \\  \           \'  '       \"  "
#   \x41  any byte, as two hexadecimal digits (here 0x41 = 'A')
# -----------------------------------------------------------------------------
read_escape:
    lbu     t0, 1(a0)
    addi    a1, a0, 2
    li      t1, 'n'
    li      t2, 10
    beq     t0, t1, 1f
    li      t1, 't'
    li      t2, 9
    beq     t0, t1, 1f
    li      t1, 'r'
    li      t2, 13
    beq     t0, t1, 1f
    li      t1, '0'
    li      t2, 0
    beq     t0, t1, 1f
    li      t1, BACKSLASH
    li      t2, BACKSLASH
    beq     t0, t1, 1f
    li      t1, QUOTE
    li      t2, QUOTE
    beq     t0, t1, 1f
    li      t1, DOUBLE_QUOTE
    li      t2, DOUBLE_QUOTE
    beq     t0, t1, 1f
    li      t1, 'x'
    beq     t0, t1, 2f
    mv      a1, a0
    la      a0, err_escape
    call    lex_error
1:  mv      a0, t2
    ret
2:  li      t2, 0               # \x: two hex digits.
    addi    t3, a0, 2
    li      t4, 2
3:  lbu     t0, 0(t3)
    addi    t1, t0, -'0'
    li      t5, 10
    bltu    t1, t5, 4f
    ori     t1, t0, 0x20
    addi    t1, t1, -'a'
    li      t5, 6
    bgeu    t1, t5, 5f
    addi    t1, t1, 10
4:  slli    t2, t2, 4
    or      t2, t2, t1
    addi    t3, t3, 1
    addi    t4, t4, -1
    bnez    t4, 3b
    mv      a0, t2
    mv      a1, t3
    ret
5:  mv      a1, a0
    la      a0, err_hex_escape
    call    lex_error

# -----------------------------------------------------------------------------
# lex_error: report an error at a position in the source, and stop.
#   a0 = the message (zero-terminated), a1 = the position it's about
# tok_error: report an error about the current token, and stop.
#   a0 = the message
#
# Both print "file:line:column: error: message" and exit with code 1. They
# never return, so they don't bother saving registers.
# -----------------------------------------------------------------------------
lex_error:
    la      t0, lex_line_start  # The position is on the current line.
    ld      t0, 0(t0)
    sub     a2, a1, t0
    addi    a2, a2, 1
    la      t0, lex_line
    ld      a1, 0(t0)
    j       report_error

tok_error:
    la      t0, tok_line
    ld      a1, 0(t0)
    la      t0, tok_col
    ld      a2, 0(t0)

# report_error: a0 = message, a1 = line, a2 = column
report_error:
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    la      t0, lex_name
    ld      a0, 0(t0)
    la      t0, lex_name_len
    ld      a1, 0(t0)
    call    write
    li      a0, ':'
    call    putc
    mv      a0, s1
    call    print_dec
    li      a0, ':'
    call    putc
    mv      a0, s2
    call    print_dec
    la      a0, msg_error
    call    print
    mv      a0, s0
    call    print
    li      a0, '\n'
    call    putc
    li      a0, 1
    call    exit

# -----------------------------------------------------------------------------
# The tables. Each entry: kind (1 byte), length (1 byte), the characters.
# A kind of 0 ends the table.
# -----------------------------------------------------------------------------
.macro ENTRY kind, text
    .byte   \kind, 9f - 8f
8:  .ascii  "\text"
9:
.endm

.section .rodata
keywords:
    ENTRY   T_FN, "fn"
    ENTRY   T_STRUCT, "struct"
    ENTRY   T_CONST, "const"
    ENTRY   T_IMPORT, "import"
    ENTRY   T_IF, "if"
    ENTRY   T_ELSE, "else"
    ENTRY   T_WHILE, "while"
    ENTRY   T_FOR, "for"
    ENTRY   T_IN, "in"
    ENTRY   T_RETURN, "return"
    ENTRY   T_BREAK, "break"
    ENTRY   T_CONTINUE, "continue"
    ENTRY   T_TRUE, "true"
    ENTRY   T_FALSE, "false"
    ENTRY   T_NULL, "null"
    ENTRY   T_AS, "as"
    .byte   0

symbols:                        # Longest first!
    ENTRY   T_SHL_ASSIGN, "<<="
    ENTRY   T_SHR_ASSIGN, ">>="
    ENTRY   T_DOTDOT, ".."
    ENTRY   T_ARROW, "->"
    ENTRY   T_EQ, "=="
    ENTRY   T_NE, "!="
    ENTRY   T_LE, "<="
    ENTRY   T_GE, ">="
    ENTRY   T_ANDAND, "&&"
    ENTRY   T_OROR, "||"
    ENTRY   T_SHL, "<<"
    ENTRY   T_SHR, ">>"
    ENTRY   T_PLUS_ASSIGN, "+="
    ENTRY   T_MINUS_ASSIGN, "-="
    ENTRY   T_STAR_ASSIGN, "*="
    ENTRY   T_SLASH_ASSIGN, "/="
    ENTRY   T_PERCENT_ASSIGN, "%="
    ENTRY   T_AMP_ASSIGN, "&="
    ENTRY   T_PIPE_ASSIGN, "|="
    ENTRY   T_CARET_ASSIGN, "^="
    ENTRY   T_LPAREN, "("
    ENTRY   T_RPAREN, ")"
    ENTRY   T_LBRACE, "{"
    ENTRY   T_RBRACE, "}"
    ENTRY   T_LBRACKET, "["
    ENTRY   T_RBRACKET, "]"
    ENTRY   T_COMMA, ","
    ENTRY   T_SEMICOLON, ";"
    ENTRY   T_COLON, ":"
    ENTRY   T_DOT, "."
    ENTRY   T_ASSIGN, "="
    ENTRY   T_LT, "<"
    ENTRY   T_GT, ">"
    ENTRY   T_PLUS, "+"
    ENTRY   T_MINUS, "-"
    ENTRY   T_STAR, "*"
    ENTRY   T_SLASH, "/"
    ENTRY   T_PERCENT, "%"
    ENTRY   T_AMP, "&"
    ENTRY   T_PIPE, "|"
    ENTRY   T_CARET, "^"
    ENTRY   T_TILDE, "~"
    ENTRY   T_BANG, "!"
    .byte   0

msg_error:              .asciz ": error: "
err_zero_byte:          .asciz "a zero byte in the source"
err_unknown:            .asciz "this character can't start anything in Hob"
err_octal:              .asciz "a number can't start with 0 (Hob has no octal: write 17, not 017)"
err_too_big:            .asciz "this number doesn't fit in 64 bits"
err_no_digits:          .asciz "a number needs at least one digit after 0x or 0b"
err_bad_digit:          .asciz "this isn't a digit of the number"
err_empty_char:         .asciz "'' is empty: a character literal holds one character"
err_char_not_closed:    .asciz "this character literal has no closing '"
err_char_too_long:      .asciz "a character literal holds one character (use \"...\" for text)"
err_string_not_closed:  .asciz "this string has no closing \" on its line"
err_escape:             .asciz "unknown escape: use \\n \\t \\r \\0 \\\\ \\' \\\" or \\x41"
err_hex_escape:         .asciz "\\x needs two hexadecimal digits, like \\x41"

.section .bss
.balign 8
lex_name:       .dword 0        # the file's name, for error messages
lex_name_len:   .dword 0
lex_pos:        .dword 0        # the next character to read
lex_end:        .dword 0        # the 0 after the source
lex_line:       .dword 0        # the current line, from 1
lex_line_start: .dword 0        # where it starts in the source
lex_strings:    .dword 0        # where the next decoded string goes
lex_src:        .dword 0        # the start of the source
lex_strings_start: .dword 0     # the start of the strings' area
peek_valid:     .dword 0        # 1 if peek_ holds the next token

tok_kind:       .dword 0
tok_start:      .dword 0
tok_len:        .dword 0
tok_value:      .dword 0
tok_value_len:  .dword 0
tok_line:       .dword 0
tok_col:        .dword 0

files:          .space MAX_FILES * FILE_SIZE
files_count:    .dword 0

peek_kind:      .space 7 * 8    # the token after (same layout as tok_)
saved_tok:      .space 7 * 8

.section .data
.balign 8
lex_file:       .dword -1       # the selected file's number (-1: none yet)
