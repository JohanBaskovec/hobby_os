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
.include "trap.inc"
.include "hart.inc"

.section .text
.global trap_entry
.global trap_return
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
    la      t0, shell_capture   # On the terminal, even in the middle of
    sd      zero, 0(t0)         # "ls > list.txt" (step 36).
    mv      s0, a0              # (No need to save s0: we never return.)
    la      a0, msg_panic_title
    call    uart_puts
    mv      a0, s0
    call    uart_puts
    la      a0, msg_halted
    call    uart_puts
    call    display_flush       # (On the screen too, if there's one.)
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
# Since step 7, traps also come from USER MODE (a program). Then we can't
# trust sp: the program may have set it to anything, even to an address of
# the kernel. So we switch to the kernel's own stack first, using sscratch, a
# register that the CPU doesn't use itself and that only the kernel can see:
#
#   - while a program runs, sscratch holds the top of the kernel stack;
#   - while the kernel runs, sscratch holds 0.
#
# `csrrw sp, sscratch, sp` swaps the two in a single instruction, without
# needing a free register. If sp is 0 afterwards, the trap came from the
# kernel: we swap back and keep using the kernel stack we were on.
#
# stvec requires this address to be a multiple of 4 (its low 2 bits are used
# for a mode setting), hence .balign 4.
# -----------------------------------------------------------------------------
.balign 4
trap_entry:
    csrrw   sp, sscratch, sp    # Swap sp and sscratch.
    bnez    sp, 1f              # Non-zero: from user mode, sp = kernel stack.
    csrrw   sp, sscratch, sp    # Zero: from the kernel. Swap back: sp is the
                                # kernel's sp again, sscratch is 0 again.
1:  addi    sp, sp, -FRAME_SIZE # Room for the trap frame (see trap.inc).
    sd      x1,   1*8(sp)       # Register xN goes at offset N*8. (x0 is
    sd      x3,   3*8(sp)       # always zero, and x2, sp, is dealt with
    sd      x4,   4*8(sp)       # below.)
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

    # Now that the registers are safe, we can use t0 and t1. Where was sp?
    csrrw   t0, sscratch, zero  # From user: sscratch holds the program's sp.
    csrr    t1, sstatus         # (And sscratch = 0 now: we're in the kernel.)
    andi    t1, t1, SSTATUS_SPP # SPP = 1: the trap came from the kernel, and
    beqz    t1, 2f              # its sp was just above our frame.
    addi    t0, sp, FRAME_SIZE
    j       3f
2:  ld      tp, F_KERNEL_TP(sp) # From user: the program may have changed tp,
                                # which says which hart we are (step 47).
                                # trap_return left the kernel's here.
3:  sd      t0, F_SP(sp)

    csrr    t0, sepc            # Save sepc and sstatus too: another trap
    sd      t0, F_SEPC(sp)      # inside this one (or a switch to another
    csrr    t0, sstatus         # program, later) would overwrite them.
    sd      t0, F_SSTATUS(sp)

    # From user mode, this hart is about to run kernel code: it needs the
    # kernel lock (step 48, harts.s). Interrupts are off: the CPU turned
    # them off for the trap. (From the kernel, the hart holds it already:
    # kernel code always does.) Except a system call that doesn't need it
    # (step 52, syscall.s): it runs at once, and we go back to the program
    # without ever taking the lock.
    andi    t0, t0, SSTATUS_SPP
    bnez    t0, 4f
    csrr    t0, scause
    li      t1, CAUSE_USER_ECALL
    bne     t0, t1, 5f
    mv      a0, sp
    call    syscall_unlocked
    bnez    a0, .Lback_unlocked
5:  call    kernel_lock
4:  csrr    a0, scause          # Read the control registers that describe
    csrr    a1, sepc            # the trap, and pass them as arguments, with
    csrr    a2, stval           # the address of the frame.
    mv      a3, sp
    call    trap_handler

# -----------------------------------------------------------------------------
# trap_return: restore everything from the trap frame at sp, and sret.
# Also used to START a program, from a frame built by proc_spawn.
# -----------------------------------------------------------------------------
trap_return:
    # Back to user mode: give the kernel lock back (step 48). Interrupts
    # off first: an interrupt now would run kernel code without the lock.
    li      t0, SSTATUS_SIE
    csrc    sstatus, t0
    ld      t0, F_SSTATUS(sp)
    andi    t0, t0, SSTATUS_SPP
    bnez    t0, 5f
    call    kernel_unlock       # (Changes t0 only. ra is in the frame.)
5:
.Lback_unlocked:                # (A system call without the lock: step 52.)
    # sstatus: the saved value has SIE = 0 (the CPU cleared it when the
    # trap arrived), so interrupts stay off for the rest of the way.
    ld      t0, F_SSTATUS(sp)
    csrw    sstatus, t0
    ld      t1, F_SEPC(sp)
    csrw    sepc, t1

    # Going back to user mode? Then the next trap will need the kernel stack:
    # put its top (just above this frame) in sscratch.
    andi    t0, t0, SSTATUS_SPP
    bnez    t0, 1f
    addi    t0, sp, FRAME_SIZE
    csrw    sscratch, t0
    sd      tp, F_KERNEL_TP(sp) # Keep the kernel's tp where the next trap
    ld      x4,   4*8(sp)       # will find it: this frame's place is the next
                                # frame's place. Then the program's tp. (Back
                                # to the kernel, we keep tp as it is: the
                                # kernel never changes it.)
1:  ld      x1,   1*8(sp)
    ld      x3,   3*8(sp)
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
    ld      x2,   2*8(sp)       # sp last: we were using it to find the rest.
    sret                        # Return to sepc, in the mode SPP says.

# -----------------------------------------------------------------------------
# trap_handler: decide what kind of trap this is and deal with it.
#   a0 = scause, a1 = sepc, a2 = stval, a3 = the trap frame
# -----------------------------------------------------------------------------
trap_handler:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0              # s0 = scause
    mv      s1, a1              # s1 = sepc
    mv      s2, a2              # s2 = stval
    mv      s3, a3              # s3 = trap frame

    # Top bit of scause set means interrupt. As a signed number, a value with
    # its top bit set is negative, so "branch if less than zero" tests it.
    bltz    s0, .Linterrupt

    # --- Exceptions ---
    ld      t0, F_SSTATUS(s3)   # Who caused it: a program, or the kernel?
    andi    t0, t0, SSTATUS_SPP
    beqz    t0, .Luser_exception
    li      t0, CAUSE_BREAKPOINT
    beq     s0, t0, .Lbreakpoint
    j       .Lpanic             # Any other exception in the kernel is a bug.

.Luser_exception:
    li      t0, CAUSE_USER_ECALL
    bne     s0, t0, .Lcrash
    # A system call. sepc points AT the ecall: resume after it (ecall is
    # always 4 bytes), or the program would make the same call forever.
    addi    t0, s1, 4
    sd      t0, F_SEPC(s3)
    mv      a0, s3
    call    syscall_handle
    j       .Ldone

.Lcrash:
    # A program did something forbidden: touched memory that isn't its own,
    # ran a privileged instruction... The kernel doesn't stop: it explains,
    # and throws the program away.
    la      a0, msg_crash
    call    uart_puts
    call    proc_print_current
    la      a0, msg_crash_killed
    call    uart_puts
    mv      a0, s0
    call    exception_name
    call    uart_puts
    la      a0, msg_crash_at
    call    uart_puts
    mv      a0, s1
    call    print_hex
    la      a0, msg_crash_addr
    call    uart_puts
    mv      a0, s2
    call    print_hex
    la      a0, msg_crash_end
    call    uart_puts
    li      a0, 255
    call    proc_exit           # Never returns.

.Linterrupt:
    slli    t0, s0, 1           # Shift left then right by 1 to clear the
    srli    t0, t0, 1           # top bit: t0 = the interrupt number.
    li      t1, IRQ_S_TIMER
    beq     t0, t1, .Ltimer
    li      t1, IRQ_S_EXTERNAL
    beq     t0, t1, .Lexternal
    li      t1, IRQ_S_SOFTWARE
    beq     t0, t1, .Lsoftware
    j       .Lpanic

.Lsoftware:
    # Another hart's nudge (step 48): a process got ready. Clear it: the
    # scheduler looks anyway, when this hart gets to it.
    li      t0, SIP_SSIP
    csrc    sip, t0
    j       .Ldone

.Ltimer:
    call    timer_handle_interrupt
    # Was a program running? Its turn is over: let the next one run. (We
    # never switch away from KERNEL code here: see proc.s.) yield returns
    # when this program gets its next turn.
    ld      t0, F_SSTATUS(s3)
    andi    t0, t0, SSTATUS_SPP
    bnez    t0, .Ldone
    call    display_flush_soon  # (Step 31: what it printed, on the screen.)
    call    yield
    j       .Ldone

.Lexternal:
    # A device. If its driver woke a process up (the disk finished its
    # request, a key came) while a program was running, and no hart is
    # idle to take it (wakeup says, in H_WOKE), let that process run now
    # (step 51), instead of at the program's next tick, up to 10 ms later:
    # for a program reading the disk, 10 ms per sector!
    sd      zero, H_WOKE(tp)
    li      t0, 1               # (What a driver prints goes to the
    sd      t0, H_DEVICE(tp)    # terminal: uart.s.)
    call    plic_handle_interrupt
    sd      zero, H_DEVICE(tp)
    ld      t0, H_WOKE(tp)
    beqz    t0, .Ldone
    ld      t0, F_SSTATUS(s3)
    andi    t0, t0, SSTATUS_SPP
    bnez    t0, .Ldone          # Kernel code: never switched away from.
    call    yield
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
    sd      t0, F_SEPC(s3)      # trap_return will now continue after it.
    j       .Ldone

.Lpanic:
    # Something we don't know how to handle. Print everything we know, so the
    # bug can be found, then stop the machine.
    la      t0, shell_capture   # On the terminal (step 36).
    sd      zero, 0(t0)
    la      a0, msg_panic
    call    uart_puts
    mv      a0, s0
    call    print_hex
    bltz    s0, 2f              # Interrupts have no name in our table.
    la      a0, msg_open_paren
    call    uart_puts
    mv      a0, s0
    call    exception_name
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
    call    display_flush
3:  wfi                         # Interrupts are off inside a trap, so this
    j       3b                  # sleeps forever.

.Ldone:
    # About to return to a program? If it was killed meanwhile (Ctrl-C, or
    # the kill command), this is where it gets stopped: a safe moment, when
    # the kernel isn't in the middle of anything for it. A program stuck in
    # a loop that never calls the kernel still gets here at the next timer
    # tick (and at once with Ctrl-C, since the key press is an interrupt).
    ld      t0, F_SSTATUS(s3)
    andi    t0, t0, SSTATUS_SPP
    bnez    t0, 1f              # Returning to the kernel: not now.
    call    proc_killed
    beqz    a0, 1f
    li      a0, 255
    call    proc_exit           # Never returns.

1:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# exception_name: a0 = exception number -> a0 = its name (a string)
exception_name:
    li      t0, 16
    bltu    a0, t0, 1f
    la      a0, exc_unknown     # Numbers >= 16 aren't in our table.
    ret
1:  la      t0, exception_names # exception_names is an array of 8-byte
    slli    t1, a0, 3           # addresses, so entry N is at
    add     t0, t0, t1          # exception_names + N*8.
    ld      a0, 0(t0)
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
msg_crash:       .asciz "\r\n*** "
msg_crash_killed:.asciz " killed: "
msg_crash_at:    .asciz " at "
msg_crash_addr:  .asciz ", address "
msg_crash_end:   .asciz " ***\r\n"
exc_unknown:     .asciz "unknown exception"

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
