# =============================================================================
# keyboard.s - the keyboard: between the kernel's assembly and its Hob driver
# =============================================================================
#
# The keyboard's driver is Hob (virtio.hob, step 32). Here: its state, in
# the .bss, and the two moments the kernel calls it: at boot, and when the
# PLIC says the keyboard interrupted. Its keys go to console_input, like the
# UART's: the shell can't tell where a character was typed.
# (docs/32-keyboard.md)
# =============================================================================

.equ KBD_ROOM,      1024        # Room for virtio.hob's Keyboard structure

.section .text
.global keyboard_init
.global keyboard_interrupt
.global keyboard_irq
.global keyboard_raw
.global keyboard_event

# -----------------------------------------------------------------------------
# keyboard_init: look for a keyboard. If there's one, keyboard_irq is its
# interrupt number, for the PLIC (plic_init).
# -----------------------------------------------------------------------------
keyboard_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, kbd_state
    li      a1, KBD_ROOM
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

.section .rodata
msg_keyboard:    .asciz "Keyboard: "
msg_no_keyboard: .asciz "Keyboard: none (make screen adds one)\r\n"
msg_newline:     .asciz "\r\n"

.section .bss
.balign 8
keyboard_irq:   .dword 0        # Its interrupt number (0: no keyboard)
kbd_state:      .space KBD_ROOM
