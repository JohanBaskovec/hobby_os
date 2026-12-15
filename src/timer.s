# =============================================================================
# timer.s - a timer interrupt 100 times per second
# =============================================================================
#
# RISC-V has a clock counter called "time" that counts up at a fixed rate
# (10 MHz on QEMU's virt board), and a comparator: when time reaches the
# value we set, a timer interrupt fires. Setting the comparator is a
# machine-mode job, so we ask OpenSBI to do it (see sbi.s).
#
# Each tick adds 1 to `ticks`, so ticks = hundredths of a second since boot.
# Since step 8, each tick is also a chance to switch to another program (see
# the trap handler): 100 times per second is fast enough that programs seem
# to run at the same time, and slow enough that switching costs little.
#
# Since step 48, each hart has its own timer, for the turns of its own
# programs: each sets its own comparator, and keeps its own deadline (in its
# record, hart.inc). Only the boot hart counts the ticks.
#
# Since step 126, every tenth tick, the network's timer too (net_timer):
# TCP sends again a SYN ACK or a FIN that wasn't acknowledged.
# =============================================================================

.include "riscv.inc"
.include "hart.inc"

.equ TIMER_HZ,      10000000    # The time counter ticks 10 million times a second.
.equ INTERVAL,      TIMER_HZ / TICK_HZ
.equ NET_TICKS,     10          # net_timer: every 10 ticks, 100 ms

.section .text
.global timer_init
.global timer_handle_interrupt
.global ticks

# -----------------------------------------------------------------------------
# timer_init: schedule the first tick and enable timer
# interrupts, for the hart running it.
# -----------------------------------------------------------------------------
timer_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)

    rdtime  t0                  # t0 = the current value of the time counter
    li      t1, INTERVAL
    add     a0, t0, t1          # a0 = now + one tick
    sd      a0, H_DEADLINE(tp)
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

    # Schedule the next tick exactly one interval after the previous deadline
    # (not one interval after "now", which would slowly drift). Setting a new
    # deadline also clears the pending interrupt.
    ld      a0, H_DEADLINE(tp)
    li      t1, INTERVAL
    add     a0, a0, t1
    sd      a0, H_DEADLINE(tp)
    call    sbi_set_timer

    # ticks = ticks + 1, on the boot hart: one count for the machine.
    ld      t0, H_STATE(tp)
    li      t1, HART_BOOT
    bne     t0, t1, 1f
    la      t0, ticks
    ld      t1, 0(t0)
    addi    t1, t1, 1
    sd      t1, 0(t0)
    sd      t1, 0(sp)
    call    sound_timer         # Every tick: the sound card's (step 141).
    ld      t1, 0(sp)
    li      t2, NET_TICKS       # Every tenth: the network's (step 126).
    remu    t2, t1, t2
    bnez    t2, 1f
    call    net_timer

1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

.section .bss
.balign 8
ticks:          .dword 0        # Number of ticks (1/100 s) since timer_init
