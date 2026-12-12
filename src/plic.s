# =============================================================================
# plic.s - the PLIC, the interrupt controller for devices
# =============================================================================
#
# Many devices can raise interrupts, but the CPU has a single "external
# interrupt" input. The PLIC (Platform-Level Interrupt Controller) sits in
# between: each device is wired to it with a number (the UART is number 10
# on QEMU's virt board), and it forwards interrupts to the CPU cores.
#
# When the CPU gets an external interrupt, the kernel asks the PLIC "who was
# it?" by reading the claim register, handles that device, then writes the
# same number back to say "done".
#
# The PLIC has separate settings for each core and privilege level, called
# "contexts". On the virt board, context 1 is core 0 in supervisor mode,
# which is us. (We assume we run on core 0, which is the case with QEMU's
# default of one core.)
# =============================================================================

.include "riscv.inc"

.equ PLIC_BASE,         0x0c000000
.equ PLIC_PRIORITY,     PLIC_BASE               # One 32-bit priority per device
.equ PLIC_ENABLE,       PLIC_BASE + 0x2080      # Context 1: which devices may interrupt us
.equ PLIC_THRESHOLD,    PLIC_BASE + 0x201000    # Context 1: ignore priorities <= this
.equ PLIC_CLAIM,        PLIC_BASE + 0x201004    # Context 1: claim / complete register

.equ UART_IRQ,          10      # The UART's interrupt number on the virt board
.equ DISK_IRQ,          1       # The first virtio slot (our disk)
                                # The keyboard's: its slot + 1, in
                                # keyboard_irq (0 if none; step 32)

.section .text
.global plic_init
.global plic_handle_interrupt

# -----------------------------------------------------------------------------
# plic_init: route UART, disk and keyboard interrupts to us, enable external
# interrupts.
# -----------------------------------------------------------------------------
plic_init:
    li      t1, 1
    li      t0, PLIC_PRIORITY + UART_IRQ * 4
    sw      t1, 0(t0)           # UART priority = 1 (0 would mean "never")
    li      t0, PLIC_PRIORITY + DISK_IRQ * 4
    sw      t1, 0(t0)           # Disk priority = 1

    li      t2, (1 << UART_IRQ) | (1 << DISK_IRQ)   # One bit per device:
    la      t0, keyboard_irq    # enable 10 and 1, the keyboard's, and the
    ld      t0, 0(t0)           # network card's (step 39).
    beqz    t0, 1f
    slli    t3, t0, 2           # Its priority: 1 too.
    li      t4, PLIC_PRIORITY
    add     t3, t3, t4
    sw      t1, 0(t3)
    sll     t3, t1, t0          # Its bit.
    or      t2, t2, t3
1:  la      t0, net_irq
    ld      t0, 0(t0)
    beqz    t0, 5f
    slli    t3, t0, 2
    li      t4, PLIC_PRIORITY
    add     t3, t3, t4
    sw      t1, 0(t3)
    sll     t3, t1, t0
    or      t2, t2, t3
5:  li      t0, PLIC_ENABLE
    sw      t2, 0(t0)

    li      t0, PLIC_THRESHOLD
    sw      zero, 0(t0)         # Accept any priority above 0

    li      t0, SIE_SEIE        # Allow external interrupts on the CPU side.
    csrs    sie, t0
    ret

# -----------------------------------------------------------------------------
# plic_handle_interrupt: called by the trap handler on an external interrupt.
# -----------------------------------------------------------------------------
plic_handle_interrupt:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)

    li      t0, PLIC_CLAIM
    lw      s0, 0(t0)           # s0 = number of the device that interrupted
    beqz    s0, 2f              # 0 means nobody (someone else claimed it).

    li      t1, UART_IRQ        # Call the driver of the device that interrupted.
    bne     s0, t1, 1f
    call    uart_handle_interrupt
    j       3f
1:  li      t1, DISK_IRQ
    bne     s0, t1, 4f
    call    disk_handle_interrupt
    j       3f
4:  la      t1, keyboard_irq
    ld      t1, 0(t1)
    bne     s0, t1, 5f
    call    keyboard_interrupt
    j       3f
5:  la      t1, net_irq
    ld      t1, 0(t1)
    bne     s0, t1, 3f
    call    net_card_interrupt

3:  li      t0, PLIC_CLAIM
    sw      s0, 0(t0)           # "Complete": we're done with this device.

2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
