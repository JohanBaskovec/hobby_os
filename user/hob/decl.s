# =============================================================================
# decl.s - the first pass: reading the declarations
# =============================================================================
#
# Before compiling any code, the compiler reads the whole file once and
# records every top-level declaration:
#
#   fn name(params) -> results { ... }   its name, how many parameters and
#                                        results; the body is skipped
#   const NAME: type = value;            its value
#   name: type = value;                  a global variable: its place in the
#                                        program's data, its initial value
#
# Then the second pass (stmt.s) compiles the bodies, and a call to a
# function defined further down the file is no problem: its entry is
# already in the table.
#
# The data of the global variables goes between the runtime and the code:
#
#   [ runtime ][ globals: 8 bytes each ][ code ... ]
#
# so each global's position is known before any code is written.
# =============================================================================

.include "tokens.inc"
.include "symbols.inc"
.include "types.inc"

.equ MAX_PARAMS, 8              # a0-a7

.section .text
.global decl_pass, parse_const_value, skip_results
.global data_start, data_size

# -----------------------------------------------------------------------------
# decl_pass: read all the declarations, from the start of the file.
# -----------------------------------------------------------------------------
decl_pass:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      t0, rt_size         # The globals' data starts after the
    ld      t0, 0(t0)           # runtime, at a multiple of 8 (ld and sd
    addi    t0, t0, 7           # want their 8 bytes aligned).
    andi    t0, t0, -8
    la      t1, data_start
    sd      t0, 0(t1)
    la      t1, data_size
    sd      zero, 0(t1)
    call    lex_next
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 9f              # The end of the file.
    li      t1, T_FN
    beq     t0, t1, 2f
    li      t1, T_CONST
    beq     t0, t1, 3f
    li      t1, T_NAME
    beq     t0, t1, 4f
    li      t1, T_IMPORT
    beq     t0, t1, 5f
    li      t1, T_STRUCT
    beq     t0, t1, 5f
    la      a0, err_top_level
    call    tok_error
2:  call    decl_function
    j       1b
3:  call    decl_const
    j       1b
4:  call    decl_global
    j       1b
5:  la      a0, err_later
    call    tok_error

9:  la      a0, name_main       # A program needs main.
    li      a1, 4
    call    find_global
    beqz    a0, .Lno_main
    ld      t0, G_KIND(a0)
    li      t1, SYM_FUNC
    bne     t0, t1, .Lno_main
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
.Lno_main:
    la      a0, err_no_main
    call    tok_error

# -----------------------------------------------------------------------------
# decl_function: fn name(a: T, b: T) -> T { ... }
#                fn name() -> (T, T) { ... }
#                fn name() { ... }
# -----------------------------------------------------------------------------
decl_function:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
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
1:  la      t0, tok_kind        # name: type, name: type...
    ld      t0, 0(t0)
    li      t1, T_RPAREN
    beq     t0, t1, 2f
    li      t1, MAX_PARAMS
    bge     s1, t1, .Ltoo_many_params
    li      a0, T_NAME
    la      a1, err_param
    call    expect
    li      a0, T_COLON
    la      a1, err_param
    call    expect
    call    parse_type
    slli    t0, s1, 3           # Its type, in G_PTYPES.
    add     t0, t0, s0
    sd      a0, G_PTYPES(t0)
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

    ld      a0, G_NAME(s0)      # main: fn main() -> i64, nothing else.
    ld      a1, G_LEN(s0)
    la      a2, name_main
    li      a3, 4
    call    same_name
    beqz    a0, 3f
    ld      t0, G_PARAMS(s0)
    bnez    t0, .Lbad_main
    ld      t0, G_RESULTS(s0)
    li      t1, 1
    bne     t0, t1, .Lbad_main
    ld      t0, G_RTYPES(s0)
    li      t1, TY_I64
    bne     t0, t1, .Lbad_main

3:  call    skip_block
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret
.Lfn_name:
    la      a0, err_fn_name
    call    tok_error
.Ltoo_many_params:
    la      a0, err_too_many_params
    call    tok_error
.Lbad_main:
    la      a0, err_bad_main
    call    tok_error

# -----------------------------------------------------------------------------
# skip_results: after the parameters: nothing, -> T, or -> (T, T, ...)
#   a0 = where to write their types
#   returns a0 = the number of results
# -----------------------------------------------------------------------------
skip_results:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s1, a0              # s1 = where their types go
    li      s0, 0
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_ARROW
    bne     t0, t1, 9f
    call    lex_next
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_LPAREN
    beq     t0, t1, 1f
    call    parse_type          # One result.
    sd      a0, 0(s1)
    li      s0, 1
    j       9f
1:  call    lex_next            # Several: (T, T, ...)
2:  li      t0, MAX_PARAMS
    bge     s0, t0, .Ltoo_many_results
    call    parse_type
    slli    t0, s0, 3
    add     t0, t0, s1
    sd      a0, 0(t0)
    addi    s0, s0, 1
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
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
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
    call    add_named_global    # (with SYM_CONST, from a0)
    mv      s0, a0
    li      a0, T_ASSIGN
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

# -----------------------------------------------------------------------------
# decl_global: name: T;  or  name: T = value;
# -----------------------------------------------------------------------------
decl_global:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      a0, SYM_GLOBAL
    call    add_named_global_kind
    mv      s0, a0
    la      t0, data_start      # Its 8 bytes in the data.
    ld      t0, 0(t0)
    la      t1, data_size
    ld      t2, 0(t1)
    add     t0, t0, t2
    sd      t0, G_VALUE(s0)
    addi    t2, t2, 8
    sd      t2, 0(t1)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_ASSIGN
    bne     t0, t1, 1f
    call    lex_next
    mv      a0, s0
    call    const_value_for
    sd      a0, G_INIT(s0)
    la      a1, err_global_const
    j       2f
1:  la      a1, err_global_end
2:  li      a0, T_SEMICOLON
    call    expect
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# add_named_global: NAME: T at the current token, as a constant
# add_named_global_kind: the same, a0 = the kind
#   returns a0 = the new entry
add_named_global:
    li      a0, SYM_CONST
add_named_global_kind:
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
err_top_level:          .asciz "expected a declaration: fn, const, or a global variable (name: type)"
err_later:              .asciz "structures and import come in steps 14 and 15"
err_no_main:            .asciz "there's no main function: a program needs fn main() -> i64"
err_bad_main:           .asciz "main must be: fn main() -> i64 (arguments come in step 14)"
err_fn_name:            .asciz "expected the function's name after fn"
err_lparen:             .asciz "expected ( after the function's name"
err_param:              .asciz "expected a parameter: name: type"
err_rparen_params:      .asciz "expected ) after the parameters"
err_rparen_results:     .asciz "expected ) after the results"
err_too_many_params:    .asciz "too many parameters: 8 at most (use a structure)"
err_too_many_results:   .asciz "too many results: 8 at most"
err_lbrace:             .asciz "expected { to start the function's body"
err_unclosed:           .asciz "the file ends inside a function: a } is missing"
err_const_value:        .asciz "a constant needs a value: const NAME: type = value;"
err_global_end:         .asciz "expected = value or ; after the global's type"
err_global_const:       .asciz "expected ; : the value must be one constant (a number, a character, true, false or null), not a calculation"
err_name:               .asciz "expected a name"
err_colon:              .asciz "expected : and a type after the name"
err_const:              .asciz "expected a constant: a number, a character, true, false or null"

.section .bss
.balign 8
data_start:     .dword 0        # where the globals' data starts
data_size:      .dword 0        # its size
