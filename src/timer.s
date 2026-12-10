# =============================================================================
# timer.s - a timer interrupt once per second
# =============================================================================
#
# RISC-V has a clock counter called "time" that counts up at a fixed rate
# (10 MHz on QEMU's virt board), and a comparator: when time reaches the
# value we set, a timer interrupt fires. Setting the comparator is a
# machine-mode job, so we ask OpenSBI to do it (see sbi.s).
#
# Each tick adds 1 to `ticks`, so ticks = seconds since boot.
# =============================================================================

.include "riscv.inc"

.equ TIMER_HZ,      10000000    # The time counter ticks 10 million times a second.

.section .text
.global timer_init
.global timer_handle_interrupt
.global ticks

# -----------------------------------------------------------------------------
# timer_init: schedule the first tick one second from now and enable timer
# interrupts.
# -----------------------------------------------------------------------------
timer_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)

    rdtime  t0                  # t0 = the current value of the time counter
    li      t1, TIMER_HZ
    add     a0, t0, t1          # a0 = now + 1 second
    la      t2, next_deadline
    sd      a0, 0(t2)
    call    sbi_set_timer

    li      t0, SIE_STIE        # Allow timer interrupts. (They still need the
    csrs    sie, t0             # master switch in sstatus, turned on later.)

    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# timer_handle_interrupt: called by the trap handler on every timer interrupt.
# -----------------------------------------------------------------------------
timer_handle_interrupt:
    addi    sp, sp, -16
    sd      ra, 8(sp)

    # Schedule the next tick exactly one second after the previous deadline
    # (not one second after "now", which would slowly drift). Setting a new
    # deadline also clears the pending interrupt.
    la      t0, next_deadline
    ld      a0, 0(t0)
    li      t1, TIMER_HZ
    add     a0, a0, t1
    sd      a0, 0(t0)
    call    sbi_set_timer

    # ticks = ticks + 1
    la      t0, ticks
    ld      t1, 0(t0)
    addi    t1, t1, 1
    sd      t1, 0(t0)

    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

.section .bss
.balign 8
next_deadline:  .dword 0        # When the next tick is due
ticks:          .dword 0        # Number of ticks (seconds) since timer_init
