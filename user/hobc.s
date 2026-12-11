# hobc - the Hob compiler.
#
#   hobc <name>.hob        compiles it into the program <name>
#
# Step 12: functions, variables, constants, globals and statements, with
# two types, i64 and bool (unchecked for now). See docs/12-statements.md.
#
# It reads the source twice:
#   1. decl_pass: every declaration (functions, constants, globals)
#   2. compile_program: every function's body, into machine code
#
# The program it writes:
#
#   [ runtime ][ globals: 8 bytes each ][ the functions' code ]
#   ^ the start: the runtime calls main, then exits with its result
#
# The parts (user/hob/):
#   lexer.s    the source, cut into tokens
#   decl.s     pass 1: the declarations
#   stmt.s     pass 2: functions and statements
#   expr.s     expressions, names and calls
#   symbols.s  the tables of names
#   emit.s     the machine code being written
#   runtime.s  the code copied at the start of every program

.include "tokens.inc"
.include "emit.inc"
.include "symbols.inc"

.section .text
.global main
main:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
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

    call    sym_init            # The built-in names.
    call    decl_pass           # Pass 1: the declarations.

    la      t0, data_start      # The runtime ends on a multiple of 4: pad
    ld      s2, 0(t0)           # it to the globals' start (a multiple of 8).
1:  la      t0, code_pos
    ld      t0, 0(t0)
    bgeu    t0, s2, 2f
    li      a0, 0
    call    emit_word
    j       1b
2:  la      s2, globals         # The globals' initial values, in the order
    la      t0, globals_count   # they were declared (the order of their
    ld      s3, 0(t0)           # positions).
3:  beqz    s3, 5f
    ld      t0, G_KIND(s2)
    li      t1, SYM_GLOBAL
    bne     t0, t1, 4f
    lw      a0, G_INIT(s2)      # Low half, then high half: little-endian.
    call    emit_word
    lw      a0, G_INIT+4(s2)
    call    emit_word
4:  addi    s2, s2, G_SIZE
    addi    s3, s3, -1
    j       3b

5:  call    compile_program     # Pass 2: the code.
    call    resolve_calls       # Every function's position is known now.
    la      a0, word_main       # The runtime's first instruction becomes
    li      a1, 4               # "jal ra, main".
    call    find_global
    ld      a1, G_VALUE(a0)
    li      a0, 0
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
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

.section .rodata
word_main:          .ascii "main"
msg_usage:          .asciz "Usage: hobc <name>.hob   (writes the program <name>)\n"
msg_no_file:        .asciz "hobc: can't read that file\n"
msg_no_memory:      .asciz "hobc: not enough memory\n"
msg_write_failed:   .asciz "hobc: can't write the program (disk full?)\n"
msg_wrote:          .asciz "hobc: wrote "
msg_open:           .asciz " ("
msg_bytes:          .asciz " bytes)\n"
