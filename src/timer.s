# =============================================================================
# timer.s - a timer interrupt once per second
# =============================================================================
#
# RISC-V has a clock counter called "time" that counts up at a fixed rate
# (10 MHz on QEMU's virt board), and a comparator: when time reaches the
# value we set, a timer interrupt fires.
#
# Setting the comparator is a machine-mode job, so we ask the firmware
# (OpenSBI) to do it through the SBI interface: put the arguments in
# registers and execute `ecall`, the instruction to call the level above.
# It's like a system call, from the kernel to the firmware.
# =============================================================================

.include "riscv.inc"

.equ TIMER_HZ,      10000000    # The time counter ticks 10 million times a second.
.equ SBI_EXT_TIME,  0x54494D45  # SBI "Timer" extension (the letters "TIME" in ASCII)
.equ SBI_SET_TIMER, 0           # Its function 0: set the next timer deadline
.equ REPORT_EVERY,  10          # Print the uptime every 10 ticks

.section .text
.global timer_init
.global timer_handle_interrupt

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

    # Every REPORT_EVERY ticks, print the uptime.
    li      t2, REPORT_EVERY
    remu    t2, t1, t2
    bnez    t2, 1f
    la      a0, msg_uptime_start
    call    uart_puts
    la      t0, ticks
    ld      a0, 0(t0)
    call    print_dec
    la      a0, msg_uptime_end
    call    uart_puts

1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# sbi_set_timer: ask OpenSBI to fire a timer interrupt when time reaches a0.
#   a0 = the deadline (an absolute value of the time counter)
# SBI calling convention: a7 = extension id, a6 = function id, a0.. = args.
# -----------------------------------------------------------------------------
sbi_set_timer:
    li      a7, SBI_EXT_TIME
    li      a6, SBI_SET_TIMER
    ecall                       # Trap into OpenSBI (machine mode) and back.
    ret

.section .rodata
msg_uptime_start: .asciz "\r\n[timer: "
msg_uptime_end:   .asciz " seconds]\r\n"

.section .bss
.balign 8
next_deadline:  .dword 0        # When the next tick is due
ticks:          .dword 0        # Number of ticks since timer_init
