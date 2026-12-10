# =============================================================================
# trap.s - the trap handler: where the CPU goes on exceptions and interrupts
# =============================================================================
#
# A "trap" is the CPU interrupting what it's doing to run the kernel:
#   - an EXCEPTION is caused by the instruction being run (a bad memory
#     access, an illegal instruction, ebreak, ecall...);
#   - an INTERRUPT comes from outside (the timer, a device) at any moment.
#
# On a trap in supervisor mode, the CPU:
#   1. saves the address of the interrupted instruction in sepc,
#   2. writes the reason in scause (and extra info, like a bad address, in
#      stval),
#   3. turns interrupts off (it copies sstatus.SIE to sstatus.SPIE, then
#      clears SIE),
#   4. jumps to the address in stvec.
# The `sret` instruction undoes this: it turns interrupts back on as they
# were and jumps back to sepc.
# =============================================================================

.include "riscv.inc"

.section .text
.global trap_entry
.global panic

# -----------------------------------------------------------------------------
# panic: print a message and stop the system. For situations that mean the
# kernel has a bug and carrying on would only make things worse.
#   a0 = the message
# Never returns.
# -----------------------------------------------------------------------------
panic:
    li      t0, SSTATUS_SIE     # No more interrupts: nothing else should run.
    csrc    sstatus, t0
    mv      s0, a0              # (No need to save s0: we never return.)
    la      a0, msg_panic_title
    call    uart_puts
    mv      a0, s0
    call    uart_puts
    la      a0, msg_halted
    call    uart_puts
1:  wfi
    j       1b

# -----------------------------------------------------------------------------
# trap_entry: the address we put in stvec.
#
# An interrupt can arrive between any two instructions, so the interrupted
# code had no chance to save anything. We must save EVERY register it might
# be using, and restore them all before returning, so that it never notices
# it was interrupted.
#
# stvec requires this address to be a multiple of 4 (its low 2 bits are used
# for a mode setting), hence .balign 4.
# -----------------------------------------------------------------------------
.balign 4
trap_entry:
    addi    sp, sp, -256        # Room for 32 registers of 8 bytes.
    sd      x1,   1*8(sp)       # Register xN goes at offset N*8. (x0 is
    sd      x3,   3*8(sp)       # always zero and x2 is sp itself, so we
    sd      x4,   4*8(sp)       # skip those.)
    sd      x5,   5*8(sp)
    sd      x6,   6*8(sp)
    sd      x7,   7*8(sp)
    sd      x8,   8*8(sp)
    sd      x9,   9*8(sp)
    sd      x10, 10*8(sp)
    sd      x11, 11*8(sp)
    sd      x12, 12*8(sp)
    sd      x13, 13*8(sp)
    sd      x14, 14*8(sp)
    sd      x15, 15*8(sp)
    sd      x16, 16*8(sp)
    sd      x17, 17*8(sp)
    sd      x18, 18*8(sp)
    sd      x19, 19*8(sp)
    sd      x20, 20*8(sp)
    sd      x21, 21*8(sp)
    sd      x22, 22*8(sp)
    sd      x23, 23*8(sp)
    sd      x24, 24*8(sp)
    sd      x25, 25*8(sp)
    sd      x26, 26*8(sp)
    sd      x27, 27*8(sp)
    sd      x28, 28*8(sp)
    sd      x29, 29*8(sp)
    sd      x30, 30*8(sp)
    sd      x31, 31*8(sp)

    csrr    a0, scause          # Read the control registers that describe
    csrr    a1, sepc            # the trap, and pass them as arguments.
    csrr    a2, stval
    call    trap_handler

    ld      x1,   1*8(sp)
    ld      x3,   3*8(sp)
    ld      x4,   4*8(sp)
    ld      x5,   5*8(sp)
    ld      x6,   6*8(sp)
    ld      x7,   7*8(sp)
    ld      x8,   8*8(sp)
    ld      x9,   9*8(sp)
    ld      x10, 10*8(sp)
    ld      x11, 11*8(sp)
    ld      x12, 12*8(sp)
    ld      x13, 13*8(sp)
    ld      x14, 14*8(sp)
    ld      x15, 15*8(sp)
    ld      x16, 16*8(sp)
    ld      x17, 17*8(sp)
    ld      x18, 18*8(sp)
    ld      x19, 19*8(sp)
    ld      x20, 20*8(sp)
    ld      x21, 21*8(sp)
    ld      x22, 22*8(sp)
    ld      x23, 23*8(sp)
    ld      x24, 24*8(sp)
    ld      x25, 25*8(sp)
    ld      x26, 26*8(sp)
    ld      x27, 27*8(sp)
    ld      x28, 28*8(sp)
    ld      x29, 29*8(sp)
    ld      x30, 30*8(sp)
    ld      x31, 31*8(sp)
    addi    sp, sp, 256
    sret                        # Return to the interrupted code (at sepc).

# -----------------------------------------------------------------------------
# trap_handler: decide what kind of trap this is and deal with it.
#   a0 = scause, a1 = sepc, a2 = stval
# -----------------------------------------------------------------------------
trap_handler:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0              # s0 = scause
    mv      s1, a1              # s1 = sepc
    mv      s2, a2              # s2 = stval

    # Top bit of scause set means interrupt. As a signed number, a value with
    # its top bit set is negative, so "branch if less than zero" tests it.
    bltz    s0, .Linterrupt

    # --- Exceptions ---
    li      t0, CAUSE_BREAKPOINT
    beq     s0, t0, .Lbreakpoint
    j       .Lpanic             # Any other exception is a bug: stop.

.Linterrupt:
    slli    t0, s0, 1           # Shift left then right by 1 to clear the
    srli    t0, t0, 1           # top bit: t0 = the interrupt number.
    li      t1, IRQ_S_TIMER
    beq     t0, t1, .Ltimer
    li      t1, IRQ_S_EXTERNAL
    beq     t0, t1, .Lexternal
    j       .Lpanic

.Ltimer:
    call    timer_handle_interrupt
    j       .Ldone

.Lexternal:
    call    plic_handle_interrupt
    j       .Ldone

.Lbreakpoint:
    la      a0, msg_breakpoint
    call    uart_puts
    mv      a0, s1
    call    print_hex
    la      a0, msg_resume
    call    uart_puts

    # sepc points AT the ebreak. If we returned there, it would run again and
    # trap again, forever. So we move sepc past it. Instructions are 4 bytes,
    # or 2 bytes for compressed ones: the low 2 bits of an instruction are
    # 0b11 for 4-byte instructions and something else for 2-byte ones.
    lhu     t0, 0(s1)           # Read the first 16 bits of the instruction.
    andi    t0, t0, 3
    li      t1, 3
    li      t2, 4               # Assume 4 bytes...
    beq     t0, t1, 1f
    li      t2, 2               # ...or 2 if compressed.
1:  add     t0, s1, t2
    csrw    sepc, t0            # sret will now continue after the ebreak.
    j       .Ldone

.Lpanic:
    # Something we don't know how to handle. Print everything we know, so the
    # bug can be found, then stop the machine.
    la      a0, msg_panic
    call    uart_puts
    mv      a0, s0
    call    print_hex

    bltz    s0, 2f              # Interrupts have no name in our table.
    li      t0, 16
    bgeu    s0, t0, 2f          # Neither do exception numbers >= 16.
    la      a0, msg_open_paren
    call    uart_puts
    la      t0, exception_names # Look up the name: exception_names is an
    slli    t1, s0, 3           # array of 8-byte addresses, so entry N is
    add     t0, t0, t1          # at exception_names + N*8.
    ld      a0, 0(t0)
    call    uart_puts
    la      a0, msg_close_paren
    call    uart_puts

2:  la      a0, msg_sepc
    call    uart_puts
    mv      a0, s1
    call    print_hex
    la      a0, msg_stval
    call    uart_puts
    mv      a0, s2
    call    print_hex
    la      a0, msg_halted
    call    uart_puts
3:  wfi                         # Interrupts are off inside a trap, so this
    j       3b                  # sleeps forever.

.Ldone:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# --- Messages ----------------------------------------------------------------
.section .rodata
msg_breakpoint:  .asciz "  -> Trap! Breakpoint (ebreak) at "
msg_resume:      .asciz "\r\n  -> Moving sepc past it and returning with sret.\r\n"
msg_panic_title: .asciz "\r\n*** KERNEL PANIC: "
msg_panic:       .asciz "\r\n*** KERNEL PANIC: unexpected trap ***\r\n  scause = "
msg_open_paren:  .asciz " ("
msg_close_paren: .asciz ")"
msg_sepc:        .asciz "\r\n  sepc   = "
msg_stval:       .asciz "\r\n  stval  = "
msg_halted:      .asciz "\r\nSystem halted.\r\n"

# Names of the exceptions, from the RISC-V privileged specification.
exc0:  .asciz "instruction address misaligned"
exc1:  .asciz "instruction access fault"
exc2:  .asciz "illegal instruction"
exc3:  .asciz "breakpoint"
exc4:  .asciz "load address misaligned"
exc5:  .asciz "load access fault"
exc6:  .asciz "store address misaligned"
exc7:  .asciz "store access fault"
exc8:  .asciz "ecall from user mode"
exc9:  .asciz "ecall from supervisor mode"
exc10: .asciz "reserved"
exc11: .asciz "ecall from machine mode"
exc12: .asciz "instruction page fault"
exc13: .asciz "load page fault"
exc14: .asciz "reserved"
exc15: .asciz "store page fault"

.balign 8
exception_names:                # A table of addresses of the strings above.
    .dword exc0, exc1, exc2, exc3, exc4, exc5, exc6, exc7
    .dword exc8, exc9, exc10, exc11, exc12, exc13, exc14, exc15
