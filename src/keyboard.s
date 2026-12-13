# =============================================================================
# keyboard.s - the keyboard and the mouse: between the kernel's assembly and
# their Hob drivers
# =============================================================================
#
# The keyboard's driver is Hob (virtio.hob, step 32). Here: its state, in
# the .bss, and the two moments the kernel calls it: at boot, and when the
# PLIC says the keyboard interrupted. Its keys go to console_input, like the
# UART's: the shell can't tell where a character was typed.
# (docs/32-keyboard.md) The mouse (step 91) is the same kind of device: its
# state, its boot and its interrupt are here too. (docs/91-mouse.md)
# =============================================================================

.include "virtio.inc"           # Keyboard.SIZE: hobc -k writes it (step 69)

.section .text
.global keyboard_init
.global keyboard_interrupt
.global keyboard_irq
.global keyboard_raw
.global keyboard_event
.global mouse_start
.global mouse_irq_handler
.global mouse_irq
.global mouse_where

# -----------------------------------------------------------------------------
# keyboard_init: look for a keyboard. If there's one, keyboard_irq is its
# interrupt number, for the PLIC (plic_init).
# -----------------------------------------------------------------------------
keyboard_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, kbd_state
    call    kbd_init            # -> its interrupt, or 0
    la      t0, keyboard_irq
    sd      a0, 0(t0)
    beqz    a0, 1f
    la      a0, msg_keyboard    # "Keyboard: QEMU Virtio Keyboard"
    call    uart_puts
    la      a0, kbd_state
    call    kbd_name
    call    uart_puts
    la      a0, msg_newline
    call    uart_puts
    j       2f
1:  la      a0, msg_no_keyboard
    call    uart_puts
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# keyboard_interrupt: called by plic_handle_interrupt.
keyboard_interrupt:
    la      a0, kbd_state
    j       kbd_interrupt

# keyboard_raw: a0 = 1: the keys go to the program that has the screen, as
# events (step 33); 0: back to the console. Called with interrupts off.
keyboard_raw:
    mv      a1, a0
    la      a0, kbd_state
    j       kbd_raw

# keyboard_event: -> a0 = the next event for that program: +code (a key
# went down), -code (up), 0 (none).
keyboard_event:
    la      a0, kbd_state
    j       kbd_next_event

# -----------------------------------------------------------------------------
# mouse_start: look for a mouse (a tablet). If there's one, mouse_irq is its
# interrupt number, for the PLIC.
# -----------------------------------------------------------------------------
mouse_start:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, mouse_state
    call    mouse_init          # -> its interrupt, or 0
    la      t0, mouse_irq
    sd      a0, 0(t0)
    beqz    a0, 1f
    la      a0, msg_mouse       # "Mouse: QEMU Virtio Tablet"
    call    uart_puts
    la      a0, mouse_state
    call    mouse_name
    call    uart_puts
    la      a0, msg_newline
    call    uart_puts
    j       2f
1:  la      a0, msg_no_mouse
    call    uart_puts
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# mouse_irq_handler: called by plic_handle_interrupt. Its buttons go to the
# keyboard's ring.
mouse_irq_handler:
    la      a0, mouse_state
    la      a1, kbd_state
    j       mouse_interrupt

# mouse_where: -> a0 = x | y << 16 | buttons << 32 (display_mouse).
mouse_where:
    la      a0, mouse_state
    j       mouse_state_of

.section .rodata
msg_mouse:       .asciz "Mouse: "
msg_no_mouse:    .asciz "Mouse: none (make screen adds one)\r\n"
msg_keyboard:    .asciz "Keyboard: "
msg_no_keyboard: .asciz "Keyboard: none (make screen adds one)\r\n"
msg_newline:     .asciz "\r\n"

.section .bss
.balign 8
keyboard_irq:   .dword 0        # Its interrupt number (0: no keyboard)
kbd_state:      .space Keyboard.SIZE
mouse_irq:      .dword 0        # The mouse's (0: no mouse)
mouse_state:    .space Mouse.SIZE
