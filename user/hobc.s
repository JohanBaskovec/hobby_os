# hobc - the Hob compiler.
#
#   hobc <name>.hob        compiles it into the program <name>
#
# Step 11: it compiles one function, main, made of one statement:
#
#     fn main() -> i64 {
#         return <expression>;
#     }
#
# The expression's value becomes the program's exit code, which the shell
# shows: "[exited with code 7]". Statements, variables and other functions
# come in step 12; types, slices and main's arguments in step 13.
#
# The parts (user/hob/):
#   lexer.s    the source, cut into tokens
#   expr.s     expressions: parsing them and emitting their code
#   emit.s     the machine code being written
#   runtime.s  the code copied at the start of every program

.include "tokens.inc"
.include "emit.inc"

.section .text
.global main
main:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    mv      s0, a0              # s0 = the source file's name

    mv      t0, s0              # It ends at a space or at the end.
1:  lbu     t1, 0(t0)
    beqz    t1, 2f
    li      t2, ' '
    beq     t1, t2, 2f
    addi    t0, t0, 1
    j       1b
2:  sub     s1, t0, s0          # s1 = its length

    li      t0, 5               # "x.hob" at least, ending in ".hob".
    blt     s1, t0, .Lusage
    add     t0, s0, s1
    lbu     t1, -4(t0)
    li      t2, '.'
    bne     t1, t2, .Lusage
    lbu     t1, -3(t0)
    li      t2, 'h'
    bne     t1, t2, .Lusage
    lbu     t1, -2(t0)
    li      t2, 'o'
    bne     t1, t2, .Lusage
    lbu     t1, -1(t0)
    li      t2, 'b'
    bne     t1, t2, .Lusage

    mv      a0, s0
    mv      a1, s1
    call    lex_load
    li      t0, -2
    beq     a0, t0, .Lno_memory
    bltz    a0, .Lno_file
    call    emit_init
    bnez    a0, .Lno_memory

    la      a0, rt_start        # The runtime first: it's where the program
    la      t0, rt_size         # starts.
    ld      a1, 0(t0)
    call    emit_bytes

    call    lex_next            # The first token.
    call    compile_main        # -> a0 = main's position
    mv      a1, a0              # The runtime's first instruction becomes
    li      a0, 0               # "jal ra, main".
    call    patch_j

    mv      a0, s0              # Write the program: the same name without
    addi    a1, s1, -4          # ".hob".
    la      t0, code_buf
    ld      a2, 0(t0)
    la      t0, code_pos
    ld      a3, 0(t0)
    call    write_file
    bltz    a0, .Lwrite_failed

    la      a0, msg_wrote       # "hobc: wrote calc (52 bytes)"
    call    print
    mv      a0, s0
    addi    a1, s1, -4
    call    write
    la      a0, msg_open
    call    print
    la      t0, code_pos
    ld      a0, 0(t0)
    call    print_dec
    la      a0, msg_bytes
    call    print
    li      a0, 0
    j       .Ldone

.Lusage:
    la      a0, msg_usage
    li      s2, 1
    j       .Lfail
.Lno_file:
    la      a0, msg_no_file
    li      s2, 2
    j       .Lfail
.Lno_memory:
    la      a0, msg_no_memory
    li      s2, 3
    j       .Lfail
.Lwrite_failed:
    la      a0, msg_write_failed
    li      s2, 4
.Lfail:
    call    print
    mv      a0, s2
.Ldone:
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# compile_main: fn main() -> i64 { return <expression>; }
#   returns a0 = the position of main's code
#
# main's code is the expression's, then "ret": the runtime called it with
# jal ra, and the result is in a0, where the runtime expects it.
# -----------------------------------------------------------------------------
compile_main:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      a0, T_FN
    la      a1, err_shape
    call    expect
    la      a0, word_main
    li      a1, 4
    call    expect_name
    li      a0, T_LPAREN
    la      a1, err_shape
    call    expect
    li      a0, T_RPAREN
    la      a1, err_no_params
    call    expect
    li      a0, T_ARROW
    la      a1, err_shape
    call    expect
    la      a0, word_i64
    li      a1, 3
    call    expect_name
    li      a0, T_LBRACE
    la      a1, err_shape
    call    expect
    li      a0, T_RETURN
    la      a1, err_only_return
    call    expect

    la      t0, code_pos        # main starts here.
    ld      s0, 0(t0)
    call    compile_expr
    li      a0, T_SEMICOLON
    la      a1, err_semicolon
    call    expect
    li      a0, JALR            # ret = jalr zero, 0(ra)
    li      a1, ZERO
    li      a2, RA
    li      a3, 0
    call    emit_i
    li      a0, T_RBRACE
    la      a1, err_only_return
    call    expect
    la      t0, tok_kind        # And nothing after it.
    ld      t0, 0(t0)
    beqz    t0, 1f
    la      a0, err_one_function
    call    tok_error
1:  mv      a0, s0
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# expect_name: a0 = a word, a1 = its length. The current token must be
# that name (main, i64...): skip it. Otherwise, it's an error.
expect_name:
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    bne     t0, t1, 3f
    la      t0, tok_len
    ld      t0, 0(t0)
    bne     t0, a1, 3f
    la      t0, tok_start
    ld      t0, 0(t0)
    li      t1, 0
1:  beq     t1, a1, 2f
    add     t2, t0, t1
    lbu     t2, 0(t2)
    add     t3, a0, t1
    lbu     t3, 0(t3)
    bne     t2, t3, 3f
    addi    t1, t1, 1
    j       1b
2:  j       lex_next
3:  la      a0, err_shape
    j       tok_error

.section .rodata
word_main:          .ascii "main"
word_i64:           .ascii "i64"
msg_usage:          .asciz "Usage: hobc <name>.hob   (writes the program <name>)\n"
msg_no_file:        .asciz "hobc: can't read that file\n"
msg_no_memory:      .asciz "hobc: not enough memory\n"
msg_write_failed:   .asciz "hobc: can't write the program (disk full?)\n"
msg_wrote:          .asciz "hobc: wrote "
msg_open:           .asciz " ("
msg_bytes:          .asciz " bytes)\n"
err_shape:          .asciz "for now, a program is: fn main() -> i64 { return <expression>; }"
err_no_params:      .asciz "for now, main has no parameters: fn main() -> i64"
err_only_return:    .asciz "for now, main contains one statement: return <expression>;"
err_semicolon:      .asciz "expected ; after the expression"
err_one_function:   .asciz "for now, a program is just main: nothing can come after it"
