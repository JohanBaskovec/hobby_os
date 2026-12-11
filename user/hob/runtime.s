# =============================================================================
# runtime.s - the code the compiler puts at the start of every Hob program
# =============================================================================
#
# This code is NOT run by the compiler. The compiler copies its bytes, as
# they are, to the start of each program it produces:
#
#   [ the runtime ][ the program's own code ... ]
#   ^ 0x40000000: where the kernel loads programs and starts them
#
# It does what the language promises around the program's own code:
#   - start: call main, then exit with what main returned
#   - panics: print "panic: <what>, line N" and exit with code 255
#
# Because it's copied somewhere else, it must work at any address: only
# jumps and addresses RELATIVE to the current instruction (jal, branches,
# lla = auipc + addi). That's the normal way RISC-V code is written anyway.
#
# Two assembler options make sure the bytes are exactly what's written:
#   norvc    no compressed (16-bit) instructions: the compiler patches the
#            first instruction, which must be a 32-bit jal
#   norelax  the linker must not shorten anything later
# =============================================================================

.option norvc
.option norelax

.equ SYS_EXIT,  0
.equ SYS_WRITE, 1

.section .rodata                # (Data for the compiler: bytes to copy.)
.balign 4
.global rt_start, rt_size, rt_div_zero_offset

rt_start:
    jal     ra, rt_start        # Patched by the compiler: "call main".
    li      a7, SYS_EXIT        # exit(main's result, still in a0)
    ecall

# --- Panics: a0 = the line number in the source ---
rt_div_zero:
    mv      a1, a0
    lla     a0, rt_msg_div_zero

# rt_panic: a0 = what went wrong, a1 = the line
rt_panic:
    mv      s0, a0
    mv      s1, a1
    lla     a0, rt_msg_panic
    jal     ra, rt_print
    mv      a0, s0
    jal     ra, rt_print
    lla     a0, rt_msg_line
    jal     ra, rt_print
    mv      a0, s1
    jal     ra, rt_print_dec
    lla     a0, rt_msg_newline
    jal     ra, rt_print
    li      a0, 255
    li      a7, SYS_EXIT
    ecall

# rt_print: a0 = a zero-terminated string
rt_print:
    mv      t0, a0
1:  lbu     t1, 0(t0)
    beqz    t1, 2f
    addi    t0, t0, 1
    j       1b
2:  sub     a1, t0, a0
    li      a7, SYS_WRITE
    ecall
    ret

# rt_print_dec: a0 = an unsigned number
rt_print_dec:
    addi    sp, sp, -32
    addi    t0, sp, 24
    li      t1, 10
1:  remu    t2, a0, t1
    addi    t2, t2, '0'
    addi    t0, t0, -1
    sb      t2, 0(t0)
    divu    a0, a0, t1
    bnez    a0, 1b
    mv      a0, t0
    addi    a1, sp, 24
    sub     a1, a1, t0
    li      a7, SYS_WRITE
    ecall
    addi    sp, sp, 32
    ret

rt_msg_panic:       .asciz "panic: "
rt_msg_div_zero:    .asciz "division by zero"
rt_msg_line:        .asciz ", line "
rt_msg_newline:     .asciz "\n"
.balign 4
rt_end:

# For the compiler: the runtime's size, and where things are in it.
.balign 8
rt_size:            .dword rt_end - rt_start
rt_div_zero_offset: .dword rt_div_zero - rt_start
