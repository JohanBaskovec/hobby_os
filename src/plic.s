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
# "contexts". On the virt board, context 2 * N + 1 is core N in supervisor
# mode. Until step 47 we assumed we were core 0. With several cores, the
# firmware may start the kernel on any of them: we take the context of the
# hart we run on (its id is in its record, at tp: see hart.inc).
# =============================================================================

.include "riscv.inc"
.include "hart.inc"

.equ PLIC_BASE,         0x0c000000
.equ PLIC_PRIORITY,     PLIC_BASE               # One 32-bit priority per device
.equ PLIC_ENABLE,       PLIC_BASE + 0x2000      # Context 0: which devices may interrupt
.equ ENABLE_STEP,       0x80                    #   (and 0x80 further for each context)
.equ PLIC_THRESHOLD,    PLIC_BASE + 0x200000    # Context 0: ignore priorities <= this
.equ PLIC_CLAIM,        PLIC_BASE + 0x200004    # Context 0: claim / complete register
.equ CONTEXT_STEP,      0x1000                  #   (and 0x1000 further for each context)

.equ UART_IRQ,          10      # The UART's interrupt number on the virt board
.equ DISK_IRQ,          1       # The first virtio slot (our disk)
                                # The keyboard's: its slot + 1, in
                                # keyboard_irq (0 if none; step 32)

.section .text
.global plic_init
.global plic_handle_interrupt

# -----------------------------------------------------------------------------
# plic_init: route UART, disk, keyboard, network and mouse interrupts to
# us, enable external interrupts.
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
5:  la      t0, mouse_irq       # The mouse's (step 91).
    ld      t0, 0(t0)
    beqz    t0, 6f
    slli    t3, t0, 2
    li      t4, PLIC_PRIORITY
    add     t3, t3, t4
    sw      t1, 0(t3)
    sll     t3, t1, t0
    or      t2, t2, t3
6:  ld      t5, H_ID(tp)        # t5 = our context: 2 * id + 1
    slli    t5, t5, 1
    addi    t5, t5, 1
    li      t0, ENABLE_STEP
    mul     t0, t5, t0
    li      t1, PLIC_ENABLE
    add     t0, t0, t1
    sw      t2, 0(t0)

    li      t0, CONTEXT_STEP
    mul     t0, t5, t0
    li      t1, PLIC_THRESHOLD
    add     t0, t0, t1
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

    call    plic_claim_address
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
    bne     s0, t1, 6f
    call    net_card_interrupt
    j       3f
6:  la      t1, mouse_irq
    ld      t1, 0(t1)
    bne     s0, t1, 3f
    call    mouse_irq_handler

3:  call    plic_claim_address
    sw      s0, 0(t0)           # "Complete": we're done with this device.

2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# plic_claim_address: t0 = the address of the claim register of the hart
# we run on (context 2 * id + 1).
plic_claim_address:
    ld      t0, H_ID(tp)
    slli    t0, t0, 1
    addi    t0, t0, 1
    li      t1, CONTEXT_STEP
    mul     t0, t0, t1
    li      t1, PLIC_CLAIM
    add     t0, t0, t1
    ret
