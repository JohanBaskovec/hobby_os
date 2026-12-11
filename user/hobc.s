# hobc - the Hob compiler.
#
#   hobc <name>.hob        compiles it into the program <name>
#
# Step 12: functions, variables, constants, globals and statements
# (docs/12-statements.md). Step 13: types, checked: i8 ... u64, bool and
# pointers (docs/13-types.md). Step 14: arrays, slices, strings, import
# (docs/14-slices.md). Step 15: structures (docs/15-structs.md).
#
# It reads the source, and the files it imports, twice:
#   1. decl_first, decl_layout, decl_pass: every declaration (imports,
#      constants and structures' names, then the structures' fields, then
#      functions and globals)
#   2. compile_program: every function's body, into machine code
#
# The program it writes:
#
#   [ runtime ][ data: the globals' values ][ the functions' code ][ strings ]
#   ^ the start: the runtime calls main, then exits with its result
#
# The parts (user/hob/):
#   lexer.s    the source, cut into tokens
#   decl.s     pass 1: the declarations
#   stmt.s     pass 2: functions and statements
#   expr.s     expressions, names and calls
#   symbols.s  the tables of names
#   types.s    types: sizes, cutting values to size, type errors
#   emit.s     the machine code being written
#   data.s     the program's data: globals and strings
#   runtime.s  the code copied at the start of every program

.include "tokens.inc"
.include "emit.inc"
.include "symbols.inc"

.section .text
.equ COMPILER_STACK, 256 * 1024

.global main, stack_limit

# -----------------------------------------------------------------------------
# main: move to a bigger stack, and compile.
#
# The kernel gave each program a 16 KiB stack (256 KiB since step 18). The
# compiler is recursive: each level of parentheses or nested blocks costs
# about 700 bytes of stack, so 16 KiB would stop at about 20 levels. So the
# compiler takes 256 KiB from the heap (sbrk) and moves sp there: a stack is
# just memory that sp points into. stack_limit tells check_stack (expr.s)
# where it ends. (hobc1, the compiler in Hob, can't move sp: it uses the
# kernel's bigger stack instead.)
# -----------------------------------------------------------------------------
main:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0              # (the arguments)
    li      a0, COMPILER_STACK
    call    sbrk
    li      t0, -1
    beq     a0, t0, 1f
    li      t0, 4096            # Stop with an error 4 KiB before the end.
    add     t0, a0, t0
    la      t1, stack_limit
    sd      t0, 0(t1)
    li      t0, COMPILER_STACK  # The new stack starts at the top (it grows
    add     t0, a0, t0          # down), and keeps the old sp.
    mv      t1, sp
    addi    sp, t0, -16
    sd      t1, 0(sp)
    mv      a0, s0
    call    compile_file
    ld      sp, 0(sp)           # Back to the kernel's stack.
    j       2f
1:  la      a0, msg_no_memory
    call    print
    li      a0, 3
2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

compile_file:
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
    call    lex_add_file        # The main file: number 0.
    li      t0, -2
    beq     a0, t0, .Lno_memory
    bltz    a0, .Lno_file
    call    emit_init
    bnez    a0, .Lno_memory
    call    calls_init
    bnez    a0, .Lno_memory
    call    data_init
    bnez    a0, .Lno_memory

    la      a0, rt_start        # The runtime first: it's where the program
    la      t0, rt_size         # starts.
    ld      a1, 0(t0)
    call    emit_bytes

    call    types_init          # No types made yet.
    call    sym_init            # The built-in names.
    call    decl_first          # Pass 1: imports, constants, structures...
    call    decl_layout         # ...the structures' fields...
    call    decl_pass           # ...functions and globals.

    la      t0, data_start      # The runtime ends on a multiple of 4: pad
    ld      s2, 0(t0)           # it to the data's start (a multiple of 8).
1:  la      t0, code_pos
    ld      t0, 0(t0)
    bgeu    t0, s2, 2f
    li      a0, 0
    call    emit_word
    j       1b
2:  la      t0, data_buf        # The globals' values, as pass 1 wrote them.
    ld      a0, 0(t0)
    la      t0, data_size
    ld      a1, 0(t0)
    call    emit_bytes
    la      t0, rt_bss_size_offset  # The runtime must know the bss's size.
    ld      t0, 0(t0)
    la      t1, code_buf
    ld      t1, 0(t1)
    add     t0, t0, t1
    la      t1, bss_size
    ld      t1, 0(t1)
    sd      t1, 0(t0)

    call    compile_program     # Pass 2: the code.
    call    resolve_calls       # Every function's position is known now.
    la      a0, word_main       # The runtime's call of main becomes
    li      a1, 4               # "jal ra, main".
    call    find_global
    ld      a1, G_VALUE(a0)
    la      t0, rt_call_main_offset
    ld      a0, 0(t0)
    call    patch_j
    call    data_finish         # The strings, after the code.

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

.section .bss
.balign 8
stack_limit:    .dword 0

.section .rodata
word_main:          .ascii "main"
msg_usage:          .asciz "Usage: hobc <name>.hob   (writes the program <name>)\n"
msg_no_file:        .asciz "hobc: can't read that file\n"
msg_no_memory:      .asciz "hobc: not enough memory\n"
msg_write_failed:   .asciz "hobc: can't write the program (disk full?)\n"
msg_wrote:          .asciz "hobc: wrote "
msg_open:           .asciz " ("
msg_bytes:          .asciz " bytes)\n"
