# =============================================================================
# decl.s - the first pass: reading the declarations
# =============================================================================
#
# Before compiling any code, the compiler reads every file and records the
# top-level declarations, in two rounds:
#
#   decl_first: imports and constants
#     import "std";                      read std.hob too (once)
#     const NAME: type = value;          its value
#
#   decl_pass: functions and globals
#     fn name(params) -> results { ... } its parameters and results; the body
#                                        is skipped
#     name: type = value;                a global with a value: in the data
#     name: type;                        a global without: in the bss
#
# Why constants first? So that an array's length can be a constant declared
# anywhere: buf: [BUF_SIZE]u8; works even if BUF_SIZE comes further down.
# (A constant's value is a plain number: it never needs anything else.)
#
# Then the second pass (stmt.s) compiles the bodies, and a call to a
# function defined further down, or in another file, is no problem: its
# entry is already in the table.
# =============================================================================

.include "tokens.inc"
.include "symbols.inc"
.include "types.inc"

.equ MAX_REGS, 8                # arguments in a0-a7, results too
.equ IMPORT_MAX, 27             # a name, then ".hob": 31 characters at most

.section .text
.global decl_first, decl_pass, parse_const_value, skip_results

# -----------------------------------------------------------------------------
# decl_first: the imports and constants of every file. An import adds a
# file at the end of the table: the loop reaches it too.
# -----------------------------------------------------------------------------
decl_first:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      s0, 0               # s0 = the file's number
1:  la      t0, files_count
    ld      t0, 0(t0)
    bgeu    s0, t0, 9f
    mv      a0, s0
    call    lex_select
    call    lex_next
2:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 8f              # The end of this file.
    li      t1, T_IMPORT
    beq     t0, t1, 3f
    li      t1, T_CONST
    beq     t0, t1, 4f
    li      t1, T_FN
    beq     t0, t1, 5f
    li      t1, T_NAME
    beq     t0, t1, 6f
    li      t1, T_STRUCT
    beq     t0, t1, .Lstruct
    la      a0, err_top_level
    call    tok_error
3:  call    decl_import
    j       2b
4:  call    decl_const
    j       2b
5:  call    skip_function       # (For the next round.)
    j       2b
6:  call    skip_to_semicolon
    j       2b
8:  addi    s0, s0, 1
    j       1b
9:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Lstruct:
    la      a0, err_struct
    call    tok_error

# -----------------------------------------------------------------------------
# decl_pass: the functions and globals of every file.
# -----------------------------------------------------------------------------
decl_pass:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    la      t0, rt_size         # The globals' data starts after the
    ld      t0, 0(t0)           # runtime, at a multiple of 8 (ld and sd
    addi    t0, t0, 7           # want their 8 bytes aligned).
    andi    t0, t0, -8
    la      t1, data_start
    sd      t0, 0(t1)
    li      s0, 0
1:  la      t0, files_count
    ld      t0, 0(t0)
    bgeu    s0, t0, 9f
    mv      a0, s0
    call    lex_select
    call    lex_next
2:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 8f
    li      t1, T_FN
    beq     t0, t1, 3f
    li      t1, T_NAME
    beq     t0, t1, 4f
    call    skip_to_semicolon   # import, const: done in the first round.
    j       2b
3:  call    decl_function
    j       2b
4:  call    decl_global
    j       2b
8:  addi    s0, s0, 1
    j       1b

9:  la      a0, name_main       # A program needs main.
    li      a1, 4
    call    find_global
    beqz    a0, .Lno_main
    ld      t0, G_KIND(a0)
    li      t1, SYM_FUNC
    bne     t0, t1, .Lno_main
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Lno_main:
    li      a0, 0               # (Reported at the end of the main file,
    call    lex_select          # where it could go.)
1:  call    lex_next
    la      t0, tok_kind
    ld      t0, 0(t0)
    bnez    t0, 1b
    la      a0, err_no_main
    call    tok_error

# skip_to_semicolon: skip tokens up to and including the next ; (or to the
# end of the file). A global's value can hold { } but never a ;.
skip_to_semicolon:
    addi    sp, sp, -16
    sd      ra, 8(sp)
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 2f
    li      t1, T_SEMICOLON
    beq     t0, t1, 3f
    call    lex_next
    j       1b
3:  call    lex_next
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# skip_function: fn ... { ... }: skip to the {, then the body. (If the {
# never comes, the second round reports it.)
skip_function:
    addi    sp, sp, -16
    sd      ra, 8(sp)
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 2f
    li      t1, T_LBRACE
    beq     t0, t1, 3f
    call    lex_next
    j       1b
3:  call    skip_block
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# decl_import: import "name";  read name.hob, unless it's read already.
# -----------------------------------------------------------------------------
decl_import:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    call    lex_next            # (import)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_STRING
    bne     t0, t1, .Limport_string
    la      t0, tok_value_len   # The file's name: the string, then ".hob".
    ld      s0, 0(t0)
    beqz    s0, .Limport_string
    li      t0, IMPORT_MAX
    bgtu    s0, t0, .Limport_long
    la      t0, tok_value
    ld      t0, 0(t0)
    la      t1, import_name
    li      t2, 0
1:  beq     t2, s0, 2f
    add     t3, t0, t2
    lbu     t3, 0(t3)
    add     t4, t1, t2
    sb      t3, 0(t4)
    addi    t2, t2, 1
    j       1b
2:  add     t1, t1, s0
    la      t0, hob_extension   # (5 bytes: ".hob" and a 0, for the error
    li      t2, 5               # message.)
21: lbu     t3, 0(t0)
    sb      t3, 0(t1)
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t2, t2, -1
    bnez    t2, 21b
    addi    s0, s0, 4
    la      a0, import_name
    mv      a1, s0
    call    lex_find_file
    bgez    a0, 3f              # Read already: nothing to do.
    la      a0, import_name
    mv      a1, s0
    call    lex_add_file
    li      t0, -3
    beq     a0, t0, .Ltoo_many_files
    li      t0, -2
    beq     a0, t0, .Limport_memory
    bltz    a0, .Limport_unreadable
3:  call    lex_next            # (the string)
    li      a0, T_SEMICOLON
    la      a1, err_semicolon
    call    expect
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Limport_string:
    la      a0, err_import
    call    tok_error
.Limport_long:
    la      a0, err_import_long
    call    tok_error
.Ltoo_many_files:
    la      a0, err_too_many_files
    call    tok_error
.Limport_memory:
    la      a0, err_memory
    call    tok_error
.Limport_unreadable:            # "can't read std.hob"
    la      a0, msg_cant_read
    li      a1, 0
    la      a2, import_name
    li      a3, 0
    la      t0, tok_line
    ld      a4, 0(t0)
    la      t0, tok_col
    ld      a5, 0(t0)
    call    type_error          # (It writes text and types: here, text.)

# -----------------------------------------------------------------------------
# decl_function: fn name(a: T, b: T) -> T { ... }
#                fn name() -> (T, T) { ... }
#                fn name() { ... }
#
# The arguments go in a0...a7, and a slice takes two of them (its pointer and
# its length): 8 registers' worth at most. The results come back the same
# way.
# -----------------------------------------------------------------------------
decl_function:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    call    lex_next            # (fn)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    bne     t0, t1, .Lfn_name
    li      a0, SYM_FUNC
    la      t0, tok_start
    ld      a1, 0(t0)
    la      t0, tok_len
    ld      a2, 0(t0)
    call    sym_add_global
    mv      s0, a0              # s0 = the entry
    li      t0, -1              # (Not compiled yet.)
    sd      t0, G_VALUE(s0)
    call    lex_next
    li      a0, T_LPAREN
    la      a1, err_lparen
    call    expect

    li      s1, 0               # s1 = number of parameters
    li      s2, 0               # s2 = registers they take
1:  la      t0, tok_kind        # name: type, name: type...
    ld      t0, 0(t0)
    li      t1, T_RPAREN
    beq     t0, t1, 2f
    la      t0, tok_line        # (param_pos: where it is, for an error)
    ld      t0, 0(t0)
    la      t1, tok_col
    ld      t1, 0(t1)
    la      t2, param_pos
    sd      t0, 0(t2)
    sd      t1, 8(t2)
    li      a0, T_NAME
    la      a1, err_param
    call    expect
    li      a0, T_COLON
    la      a1, err_param
    call    expect
    call    parse_type
    sd      a0, 8(sp)
    call    no_array_here
    ld      a0, 8(sp)
    call    type_words
    add     s2, s2, a0
    li      t0, MAX_REGS
    bgt     s2, t0, .Ltoo_many_params
    slli    t0, s1, 3           # Its type, in G_PTYPES.
    add     t0, t0, s0
    ld      t1, 8(sp)
    sd      t1, G_PTYPES(t0)
    addi    s1, s1, 1
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 2f
    call    lex_next
    j       1b
2:  sd      s1, G_PARAMS(s0)
    li      a0, T_RPAREN
    la      a1, err_rparen_params
    call    expect

    addi    a0, s0, G_RTYPES    # The results, and their types.
    call    skip_results        # -> a0 = how many
    sd      a0, G_RESULTS(s0)

    ld      a0, G_NAME(s0)      # main: fn main() -> i64, or
    ld      a1, G_LEN(s0)       # fn main(args: []u8) -> i64.
    la      a2, name_main
    li      a3, 4
    call    same_name
    beqz    a0, 3f
    ld      t0, G_RESULTS(s0)
    li      t1, 1
    bne     t0, t1, .Lbad_main
    ld      t0, G_RTYPES(s0)
    li      t1, TY_I64
    bne     t0, t1, .Lbad_main
    ld      t0, G_PARAMS(s0)
    beqz    t0, 3f
    li      t1, 1
    bne     t0, t1, .Lbad_main
    li      a0, TK_SLICE
    li      a1, TY_U8
    li      a2, 0
    call    make_type
    ld      t0, G_PTYPES(s0)
    bne     t0, a0, .Lbad_main

3:  call    skip_block
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret
.Lfn_name:
    la      a0, err_fn_name
    call    tok_error
.Ltoo_many_params:
    la      a0, err_too_many_params
    la      t0, param_pos
    ld      a1, 0(t0)
    ld      a2, 8(t0)
    call    report_error
.Lbad_main:
    la      a0, err_bad_main
    call    tok_error

# no_array_here: a0 = the type just read (for a parameter or a result). An
# array can't be passed or returned: it can be big, and copying it silently
# would be slow. A slice of it can: a[..].
no_array_here:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    is_array
    bnez    a0, 1f
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
1:  la      a0, err_array_param
    call    tok_error

# -----------------------------------------------------------------------------
# skip_results: after the parameters: nothing, -> T, or -> (T, T, ...)
#   a0 = where to write their types
#   returns a0 = the number of results
# -----------------------------------------------------------------------------
skip_results:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    mv      s1, a0              # s1 = where their types go
    li      s0, 0               # s0 = how many
    li      s2, 0               # s2 = registers they take
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_ARROW
    bne     t0, t1, 9f
    call    lex_next
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_LPAREN
    beq     t0, t1, 1f
    call    one_result          # One result.
    j       9f
1:  call    lex_next            # Several: (T, T, ...)
2:  call    one_result
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 3f
    call    lex_next
    j       2b
3:  li      a0, T_RPAREN
    la      a1, err_rparen_results
    call    expect
9:  mv      a0, s0
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

# one_result: read a result's type (in skip_results: s0, s1, s2)
one_result:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    parse_type
    sd      a0, 0(sp)
    call    no_array_here
    ld      a0, 0(sp)
    call    type_words
    add     s2, s2, a0
    li      t0, MAX_REGS
    bgt     s2, t0, .Ltoo_many_results
    slli    t0, s0, 3
    add     t0, t0, s1
    ld      t1, 0(sp)
    sd      t1, 0(t0)
    addi    s0, s0, 1
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
.Ltoo_many_results:
    la      a0, err_too_many_results
    call    tok_error

# skip_block: the current token is {: skip to after the matching }.
# Counting braces is enough: strings and comments are already gone, they're
# tokens or nothing.
skip_block:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      a0, T_LBRACE
    la      a1, err_lbrace
    call    expect
    li      s0, 1               # s0 = depth
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, .Lunclosed
    li      t1, T_LBRACE
    bne     t0, t1, 2f
    addi    s0, s0, 1
2:  li      t1, T_RBRACE
    bne     t0, t1, 3f
    addi    s0, s0, -1
3:  call    lex_next
    bnez    s0, 1b
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Lunclosed:
    la      a0, err_unclosed
    call    tok_error

# -----------------------------------------------------------------------------
# decl_const: const NAME: T = value;
# -----------------------------------------------------------------------------
decl_const:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    call    lex_next            # (const)
    li      a0, SYM_CONST
    call    add_named_global
    mv      s0, a0
    ld      a0, G_TYPE(s0)      # A number, a bool or a pointer: one value.
    call    type_kind
    beqz    a0, 1f
    li      t0, TK_POINTER
    bne     a0, t0, .Lconst_type
1:  li      a0, T_ASSIGN
    la      a1, err_const_value
    call    expect
    mv      a0, s0
    call    const_value_for     # (checked against its type)
    sd      a0, G_VALUE(s0)
    li      a0, T_SEMICOLON
    la      a1, err_global_const
    call    expect
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Lconst_type:
    la      a0, err_const_type
    call    tok_error

# -----------------------------------------------------------------------------
# decl_global: name: T;  or  name: T = value;
#
# With a value, it goes into the data, and its value is written there now:
#   counter: i64 = 1;
#   primes: [5]i64 = { 2, 3, 5, 7, 11 };    (missing elements are 0)
#   greeting: []const u8 = "hello";
#   words: [3][]const u8 = { "fn", "if", "else" };
#   name: [8]u8 = "hob";                     (bytes, then zeros)
# Without, it goes into the bss: zeros, and nothing in the file.
# -----------------------------------------------------------------------------
decl_global:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    li      a0, SYM_GLOBAL
    call    add_named_global
    mv      s0, a0
    ld      a0, G_TYPE(s0)
    call    type_size
    mv      s1, a0              # s1 = its size
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_ASSIGN
    bne     t0, t1, 1f
    call    lex_next            # With a value: the data.
    mv      a0, s1
    call    data_alloc
    mv      s1, a0              # (s1 = its offset in the data)
    la      t0, data_start
    ld      t0, 0(t0)
    add     t0, t0, s1
    sd      t0, G_VALUE(s0)
    ld      a0, G_TYPE(s0)
    mv      a1, s1
    call    parse_init
    la      a1, err_global_const
    j       2f
1:  mv      a0, s1              # Without: the bss.
    call    bss_alloc
    sd      a0, G_VALUE(s0)
    li      t0, 1
    sd      t0, G_BSS(s0)
    la      a1, err_global_end
2:  li      a0, T_SEMICOLON
    call    expect
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# parse_init: a global's value. a0 = its type, a1 = where it goes in the
# data. Written there now, in the bytes the program will have.
#   an array:  { value, value, ... }    each value of the element's type
#              "text"                   for an array of u8
#   a slice:   "text"                   (a []const u8)
#   the rest:  a constant: a number, a character, true, false, null
# -----------------------------------------------------------------------------
parse_init:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    sd      s5, 8(sp)
    mv      s0, a0              # s0 = type
    mv      s1, a1              # s1 = offset
    call    check_stack         # ({{{{...}}}}: each { is a call.)
    la      t0, tok_line        # s4, s5 = where the value starts
    ld      s4, 0(t0)
    la      t0, tok_col
    ld      s5, 0(t0)
    mv      a0, s0
    call    type_kind
    li      t0, TK_ARRAY
    beq     a0, t0, .Linit_array
    li      t0, TK_SLICE
    beq     a0, t0, .Linit_slice
    li      t0, TK_CONST_SLICE
    beq     a0, t0, .Linit_slice

    call    parse_const_value   # A constant.
    sd      a1, 0(sp)
    mv      a2, s0
    mv      a3, s4
    mv      a4, s5
    call    check_implicit
    mv      a0, s0
    call    type_size
    mv      a2, a0
    mv      a0, s1
    ld      a1, 0(sp)
    call    data_write
    j       9f

.Linit_slice:                   # "text": a []const u8 (a []u8 can't take it)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_STRING
    bne     t0, t1, .Lexpected_string
    li      a0, TK_CONST_SLICE
    li      a1, TY_U8
    li      a2, 0
    call    make_type
    li      a1, 0
    mv      a2, s0
    mv      a3, s4
    mv      a4, s5
    call    check_implicit
    mv      a0, s1
    la      t0, tok_value
    ld      a1, 0(t0)
    la      t0, tok_value_len
    ld      a2, 0(t0)
    call    data_string
    call    lex_next
    j       9f

.Linit_array:
    mv      a0, s0
    call    array_len
    mv      s2, a0              # s2 = N
    mv      a0, s0
    call    elem_type
    mv      s0, a0              # s0 = the element's type
    call    type_size
    mv      s3, a0              # s3 = its size
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_STRING
    bne     t0, t1, 3f
    li      t0, TY_U8           # A string, for an array of u8.
    bne     s0, t0, .Lexpected_braces
    la      t0, tok_value_len
    ld      t2, 0(t0)
    bgtu    t2, s2, .Ltoo_long
    la      t0, tok_value
    ld      t1, 0(t0)
    la      t0, data_buf
    ld      t0, 0(t0)
    add     t0, t0, s1
1:  beqz    t2, 2f
    lbu     t3, 0(t1)
    sb      t3, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t2, t2, -1
    j       1b
2:  call    lex_next
    j       9f
3:  li      a0, T_LBRACE        # { value, value, ... }
    la      a1, err_expected_braces
    call    expect
4:  la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_RBRACE
    beq     t0, t1, 5f
    beqz    s2, .Ltoo_many_values
    mv      a0, s0
    mv      a1, s1
    call    parse_init
    add     s1, s1, s3          # The next element.
    addi    s2, s2, -1
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 5f
    call    lex_next
    j       4b
5:  li      a0, T_RBRACE
    la      a1, err_rbrace_init
    call    expect

9:  ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    ld      s5, 8(sp)
    addi    sp, sp, 64
    ret
.Lexpected_string:
    la      a0, err_expected_string
    call    tok_error
.Lexpected_braces:
    la      a0, err_expected_braces
    call    tok_error
.Ltoo_long:
    la      a0, err_string_too_long
    call    tok_error
.Ltoo_many_values:
    la      a0, err_too_many_values
    call    tok_error

# add_named_global: a0 = a kind. NAME: T at the current token: a new global
# entry, with its type.
#   returns a0 = the new entry
add_named_global:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    bne     t0, t1, 1f
    la      t0, tok_start
    ld      a1, 0(t0)
    la      t0, tok_len
    ld      a2, 0(t0)
    call    sym_add_global
    mv      s0, a0
    call    lex_next
    li      a0, T_COLON
    la      a1, err_colon
    call    expect
    call    parse_type
    sd      a0, G_TYPE(s0)
    mv      a0, s0
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
1:  la      a0, err_name
    call    tok_error

# const_value_for: a0 = an entry. Read a constant, and check that it can
# have the entry's type: 300 can't be a u8.
#   returns a0 = its value
const_value_for:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    mv      s0, a0
    la      t0, tok_line        # (Where it starts, for an error.)
    ld      s1, 0(t0)
    la      t0, tok_col
    ld      s2, 0(t0)
    call    parse_const_value   # -> a0 = its type, a1 = its value
    sd      a1, 8(sp)
    ld      a2, G_TYPE(s0)
    mv      a3, s1
    mv      a4, s2
    call    check_implicit
    ld      a0, 8(sp)
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# parse_const_value: a constant: 42, -42, 'x', true, false, null
#   returns a0 = its type (a number, bool or null), a1 = its value
# -----------------------------------------------------------------------------
parse_const_value:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    li      s0, 0               # s0 = 1 if negative
    li      s1, TY_NUMBER       # s1 = its type
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_MINUS
    bne     t0, t1, 1f
    li      s0, 1
    call    lex_next
    la      t0, tok_kind
    ld      t0, 0(t0)
1:  li      t1, T_NUMBER
    beq     t0, t1, 2f
    li      t1, T_CHAR
    beq     t0, t1, 2f
    bnez    s0, .Lbad_const     # (No -true.)
    li      s1, TY_BOOL
    li      a0, 1
    li      t1, T_TRUE
    beq     t0, t1, 3f
    li      a0, 0
    li      t1, T_FALSE
    beq     t0, t1, 3f
    li      s1, TY_NULL
    li      t1, T_NULL
    beq     t0, t1, 3f
.Lbad_const:
    la      a0, err_const
    call    tok_error
2:  la      t0, tok_value
    ld      a0, 0(t0)
    beqz    s0, 3f
    neg     a0, a0
3:  mv      s0, a0
    call    lex_next
    mv      a0, s1
    mv      a1, s0
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

.section .rodata
name_main:              .ascii "main"
hob_extension:          .asciz ".hob"
err_top_level:          .asciz "expected a declaration: fn, const, import, or a global variable (name: type)"
err_struct:             .asciz "structures come in step 15"
err_no_main:            .asciz "there's no main function: a program needs fn main(args: []u8) -> i64"
err_bad_main:           .asciz "main must be: fn main(args: []u8) -> i64, or fn main() -> i64"
err_fn_name:            .asciz "expected the function's name after fn"
err_lparen:             .asciz "expected ( after the function's name"
err_param:              .asciz "expected a parameter: name: type"
err_rparen_params:      .asciz "expected ) after the parameters"
err_rparen_results:     .asciz "expected ) after the results"
err_too_many_params:    .asciz "too many parameters: 8 registers' worth at most (a slice takes 2; use a structure)"
err_too_many_results:   .asciz "too many results: 8 registers' worth at most (a slice takes 2)"
err_array_param:        .asciz "an array can't be passed or returned: use a slice of it (a[..])"
err_lbrace:             .asciz "expected { to start the function's body"
err_unclosed:           .asciz "the file ends inside a function: a } is missing"
err_const_value:        .asciz "a constant needs a value: const NAME: type = value;"
err_const_type:         .asciz "a constant is one value: its type can't be an array or a slice"
err_global_end:         .asciz "expected = value or ; after the global's type"
err_global_const:       .asciz "expected ; : the value must be one constant (a number, a character, true, false or null), not a calculation"
err_name:               .asciz "expected a name"
err_colon:              .asciz "expected : and a type after the name"
err_const:              .asciz "expected a constant: a number, a character, true, false or null"
err_semicolon:          .asciz "expected ;"
err_import:             .asciz "expected a file's name: import \"std\";"
err_import_long:        .asciz "this file's name is too long"
err_too_many_files:     .asciz "too many files (16 at most)"
err_memory:             .asciz "not enough memory"
msg_cant_read:          .asciz "can't read "
err_expected_string:    .asciz "expected a string: a slice's value can only be \"text\""
err_expected_braces:    .asciz "expected { and the elements' values (or \"text\" for a [N]u8)"
err_string_too_long:    .asciz "this string is longer than the array"
err_too_many_values:    .asciz "too many values for this array"
err_rbrace_init:        .asciz "expected , or } after a value"

.section .bss
.balign 8
import_name:    .space 32
param_pos:      .space 16       # a parameter's line and column
