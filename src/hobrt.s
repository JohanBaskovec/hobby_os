# =============================================================================
# hobrt.s - what the parts of the kernel written in Hob need from the kernel
# =============================================================================
#
# A part of the kernel written in Hob (like dtb.hob) is compiled by
# "hobc -k" into machine code that calls nothing of its own runtime but its
# panics: an index out of bounds, a null pointer... In a program, they print
# a message and exit. In the kernel, they call hob_panic, below, which
# prints the same message and stops the machine, like panic (trap.s).
# (docs/30-kernel-in-hob.md)
# =============================================================================

.include "riscv.inc"

.section .text
.global hob_panic

# -----------------------------------------------------------------------------
# hob_panic: a panic in Hob code.
#   a0 = what went wrong: 1 an index out of bounds (a2 = the index, a3 = the
#        length), 2 a slice out of bounds (a2, a3 = its start and end, a4 =
#        the length), 3 a function that ended without a return, 4 a null
#        pointer, 5 a division by zero, 6 no case in a switch (a2 = the
#        value; step 56)
#   a1 = the line, in the Hob source
# Never returns. It prints, for example:
#   *** KERNEL PANIC: index 12 out of bounds (length 10), line 27 (in Hob code)
# -----------------------------------------------------------------------------
hob_panic:
    li      t0, SSTATUS_SIE     # No more interrupts: nothing else should run.
    csrc    sstatus, t0
    mv      s0, a0              # (No need to save the s-registers: we never
    mv      s1, a1              # return.)
    mv      s2, a2
    mv      s3, a3
    mv      s4, a4

    la      a0, msg_title
    call    uart_puts

    li      t0, 1
    beq     s0, t0, hp_index
    li      t0, 2
    beq     s0, t0, hp_slice
    li      t0, 6
    beq     s0, t0, hp_switch
    la      a0, msg_no_return
    li      t0, 3
    beq     s0, t0, hp_print
    la      a0, msg_null
    li      t0, 4
    beq     s0, t0, hp_print
    la      a0, msg_div_zero
    li      t0, 5
    beq     s0, t0, hp_print
    la      a0, msg_unknown
hp_print:
    call    uart_puts
    j       hp_line

hp_index:                       # "index 12 out of bounds (length 10)"
    la      a0, msg_index
    call    uart_puts
    mv      a0, s2
    call    print_signed
    mv      s4, s3              # (s4 = the length)
    j       hp_length

hp_switch:                      # "no case for 7 in this switch"
    la      a0, msg_switch
    call    uart_puts
    mv      a0, s2
    call    print_signed
    la      a0, msg_in_switch
    j       hp_print

hp_slice:                       # "slice 3..12 out of bounds (length 10)"
    la      a0, msg_slice
    call    uart_puts
    mv      a0, s2
    call    print_signed
    la      a0, msg_dotdot
    call    uart_puts
    mv      a0, s3
    call    print_signed
hp_length:
    la      a0, msg_length
    call    uart_puts
    mv      a0, s4
    call    print_dec
    la      a0, msg_rparen
    call    uart_puts

hp_line:                        # ", line 27 (in Hob code)"
    la      a0, msg_line
    call    uart_puts
    mv      a0, s1
    call    print_dec
    la      a0, msg_end
    call    uart_puts
    call    display_flush
1:  wfi
    j       1b

# --- Messages ----------------------------------------------------------------
.section .rodata
msg_title:      .asciz "\r\n*** KERNEL PANIC: "
msg_index:      .asciz "index "
msg_slice:      .asciz "slice "
msg_dotdot:     .asciz ".."
msg_length:     .asciz " out of bounds (length "
msg_rparen:     .asciz ")"
msg_no_return:  .asciz "the function ended without a return"
msg_null:       .asciz "null pointer"
msg_div_zero:   .asciz "division by zero"
msg_unknown:    .asciz "?"
msg_switch:     .asciz "no case for "
msg_in_switch:  .asciz " in this switch"
msg_line:       .asciz ", line "
msg_end:        .asciz " (in Hob code)\r\nSystem halted.\r\n"
