# tokens - show the tokens of a Hob source file, one per line.
#
#   tokens <file.hob>
#
# Step 10's tool: it runs the lexer (hob/lexer.s) on a file and prints what
# it finds. The compiler, in the next steps, uses the same lexer.
#
#   1:1       keyword   fn
#   1:4       name      main
#   1:8       symbol    (
#   ...
#   3:11      string    "Hello\n"  (6 bytes)

.include "tokens.inc"

.equ KIND_COLUMN,   10          # where the kind is printed
.equ TEXT_COLUMN,   20          # where the token's text is printed

.section .text
.global main
main:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0              # s0 = the arguments

    lbu     t0, 0(s0)
    bnez    t0, 1f
    la      a0, msg_usage
    call    print
    li      a0, 1
    j       .Ldone

1:  mv      t0, s0              # The name ends at a space or at the end.
2:  lbu     t1, 0(t0)
    beqz    t1, 3f
    li      t2, ' '
    beq     t1, t2, 3f
    addi    t0, t0, 1
    j       2b
3:  mv      a0, s0
    sub     a1, t0, s0
    call    lex_add_file
    li      t0, -2
    beq     a0, t0, .Lno_memory
    bltz    a0, .Lno_file
    call    lex_select          # (a0 = the file's number)

    li      s1, 0               # s1 = number of tokens
.Lloop:
    call    lex_next            # (On an error, the lexer prints it and
    call    show_token          # stops the program.)
    la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 4f              # T_EOF: done.
    addi    s1, s1, 1
    j       .Lloop
4:  mv      a0, s1
    call    print_dec
    la      a0, msg_count
    call    print
    li      a0, 0
    j       .Ldone

.Lno_file:
    la      a0, msg_no_file
    call    print
    li      a0, 2
    j       .Ldone
.Lno_memory:
    la      a0, msg_no_memory
    call    print
    li      a0, 3
.Ldone:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# show_token: print the current token: "line:col  kind  text".
# -----------------------------------------------------------------------------
show_token:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      t0, tok_kind
    ld      s1, 0(t0)           # s1 = kind

    la      a1, line_buf        # "12:5", padded
    la      t0, tok_line
    ld      a0, 0(t0)
    call    fmt_dec
    li      t0, ':'
    sb      t0, 0(a0)
    addi    a1, a0, 1
    la      t0, tok_col
    ld      a0, 0(t0)
    call    fmt_dec
    li      a1, KIND_COLUMN
    call    pad_to

    mv      s0, a0              # The kind's name, padded.
    mv      a0, s1
    call    kind_name
    mv      t0, a0
1:  lbu     t1, 0(t0)
    beqz    t1, 2f
    sb      t1, 0(s0)
    addi    t0, t0, 1
    addi    s0, s0, 1
    j       1b
2:  mv      a0, s0
    li      a1, TEXT_COLUMN
    call    pad_to
    la      t0, line_buf
    sub     a1, a0, t0
    mv      a0, t0
    call    write

    beqz    s1, .Lshow_end      # The end of the file has no text.
    la      t0, tok_start       # The token's text, as in the source.
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    call    write

    li      t0, T_NUMBER        # Then, for some kinds, what the lexer
    beq     s1, t0, .Lshow_number # made of it.
    li      t0, T_CHAR
    beq     s1, t0, .Lshow_value
    li      t0, T_STRING
    beq     s1, t0, .Lshow_string
    j       .Lshow_end

.Lshow_number:
    la      t0, tok_start       # Written in plain decimal? Then the value
    ld      t0, 0(t0)           # is the same as the text: don't repeat it.
    la      t1, tok_len
    ld      t1, 0(t1)
    add     t1, t0, t1
3:  bgeu    t0, t1, .Lshow_end
    lbu     t2, 0(t0)
    addi    t2, t2, -'0'
    li      t3, 10
    bgeu    t2, t3, .Lshow_value
    addi    t0, t0, 1
    j       3b
.Lshow_value:
    la      a0, msg_equals      # " = 42"
    call    print
    la      t0, tok_value
    ld      a0, 0(t0)
    call    print_dec
    j       .Lshow_end
.Lshow_string:
    la      a0, msg_open        # "  (6 bytes)"
    call    print
    la      t0, tok_value_len
    ld      a0, 0(t0)
    call    print_dec
    la      a0, msg_bytes
    call    print
.Lshow_end:
    li      a0, '\n'
    call    putc
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# kind_name: a0 = a token kind -> a0 = a word describing it
kind_name:
    la      t0, name_end
    beqz    a0, 1f
    la      t0, name_name
    li      t1, T_NAME
    beq     a0, t1, 1f
    la      t0, name_number
    li      t1, T_NUMBER
    beq     a0, t1, 1f
    la      t0, name_char
    li      t1, T_CHAR
    beq     a0, t1, 1f
    la      t0, name_string
    li      t1, T_STRING
    beq     a0, t1, 1f
    la      t0, name_keyword
    li      t1, T_LAST_KEYWORD
    bleu    a0, t1, 1f
    la      t0, name_symbol
1:  mv      a0, t0
    ret

# fmt_dec: a0 = a number, a1 = where to write it -> a0 = after it
fmt_dec:
    addi    sp, sp, -32
    addi    t0, sp, 24          # Digits come out last first: build them
    li      t1, 10              # backwards on the stack...
1:  remu    t2, a0, t1
    addi    t2, t2, '0'
    addi    t0, t0, -1
    sb      t2, 0(t0)
    divu    a0, a0, t1
    bnez    a0, 1b
    addi    t3, sp, 24          # ...then copy them forwards.
2:  lbu     t2, 0(t0)
    sb      t2, 0(a1)
    addi    t0, t0, 1
    addi    a1, a1, 1
    bltu    t0, t3, 2b
    mv      a0, a1
    addi    sp, sp, 32
    ret

# pad_to: a0 = position in line_buf, a1 = a column -> a0 = that column
# (at least one space, even if the text already reaches the column)
pad_to:
    la      t0, line_buf
    add     t0, t0, a1
    li      t1, ' '
1:  sb      t1, 0(a0)
    addi    a0, a0, 1
    bltu    a0, t0, 1b
    ret

.section .rodata
msg_usage:      .asciz "Usage: tokens <file.hob>\n"
msg_no_file:    .asciz "tokens: can't read that file\n"
msg_no_memory:  .asciz "tokens: not enough memory\n"
msg_count:      .asciz " tokens\n"
msg_equals:     .asciz " = "
msg_open:       .asciz "  ("
msg_bytes:      .asciz " bytes)"
name_end:       .asciz "end"
name_name:      .asciz "name"
name_number:    .asciz "number"
name_char:      .asciz "char"
name_string:    .asciz "string"
name_keyword:   .asciz "keyword"
name_symbol:    .asciz "symbol"

.section .bss
line_buf:       .space 64
