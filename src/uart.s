# =============================================================================
# uart.s - driver for the serial port (a 16550-compatible UART)
# =============================================================================
#
# The UART's registers appear as bytes in memory starting at UART_BASE.
# OpenSBI already configured its speed and format, so we only need to send
# bytes, receive bytes, and ask it to interrupt us when a byte arrives.
# =============================================================================

.equ UART_BASE,     0x10000000
.equ UART_RBR,      0           # Receive Buffer Register (read): the byte that arrived
.equ UART_THR,      0           # Transmit Holding Register (write): the byte to send
.equ UART_IER,      1           # Interrupt Enable Register
.equ UART_LSR,      5           # Line Status Register
.equ LSR_RX_READY,  0x01        # LSR bit 0: a received byte is waiting in RBR
.equ LSR_TX_IDLE,   0x20        # LSR bit 5: ready to accept a byte to send
.equ IER_RX,        0x01        # IER bit 0: interrupt when a byte is received

.include "hart.inc"

.section .text
.global uart_init
.global uart_putc
.global uart_puts
.global uart_getc
.global uart_handle_interrupt

# -----------------------------------------------------------------------------
# uart_init: ask the UART to raise an interrupt whenever a byte arrives.
# -----------------------------------------------------------------------------
uart_init:
    li      t0, UART_BASE
    li      t1, IER_RX
    sb      t1, UART_IER(t0)
    ret

# -----------------------------------------------------------------------------
# uart_putc: send one character.
#   a0 = the character
# Changes t0 and t1 only. Since step 31, the character goes to the screen
# too, if there is one (display_putc, which keeps that promise).
# -----------------------------------------------------------------------------
uart_putc:
    la      t0, shell_capture   # Step 36: the shell's command prints into a
    ld      t0, 0(t0)           # file ("ls > list.txt"), not here.
    beqz    t0, 2f
    ld      t0, H_DEVICE(tp)    # Only what the shell prints (step 51:
    bnez    t0, 2f              # another process may print meanwhile,
    la      t0, capture_proc    # while the command sleeps, waiting for
    ld      t0, 0(t0)           # the disk), and not a device's driver
    ld      t1, H_PROC(tp)      # (Ctrl-C's "^C": writing to a file may
    beq     t0, t1, capture_putc    # sleep, not an interrupt handler).
2:  li      t0, UART_BASE
1:  lbu     t1, UART_LSR(t0)    # "1:" is a numeric label. "1b" below means
    andi    t1, t1, LSR_TX_IDLE # "the nearest label 1 going backwards".
    beqz    t1, 1b              # Wait until the UART is ready...
    sb      a0, UART_THR(t0)    # ...then send the byte.
    j       display_putc        # (Which returns to our caller.)

# -----------------------------------------------------------------------------
# uart_puts: send a zero-terminated string.
#   a0 = address of the string
# -----------------------------------------------------------------------------
uart_puts:
    # This function calls another one, which overwrites ra. So we save ra on
    # the stack, plus s0, which we use and must give back unchanged.
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)

    mv      s0, a0              # s0 = current position in the string
1:  lbu     a0, 0(s0)
    beqz    a0, 2f              # "2f" = the nearest label 2 going forwards.
    call    uart_putc
    addi    s0, s0, 1
    j       1b

2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# uart_getc: read one received character, if there is one.
#   returns a0 = the character, or -1 if nothing has arrived
# -----------------------------------------------------------------------------
uart_getc:
    li      t0, UART_BASE
    lbu     t1, UART_LSR(t0)
    andi    t1, t1, LSR_RX_READY
    beqz    t1, 1f              # Nothing waiting: return -1.
    lbu     a0, UART_RBR(t0)    # Reading RBR takes the byte out of the UART.
    ret
1:  li      a0, -1
    ret

# -----------------------------------------------------------------------------
# uart_handle_interrupt: called when the UART has raised an interrupt.
# Reads every waiting character and hands each one to console_input.
# -----------------------------------------------------------------------------
uart_handle_interrupt:
    addi    sp, sp, -16
    sd      ra, 8(sp)

1:  call    uart_getc
    bltz    a0, 2f              # -1: no more characters.
    call    console_input
    j       1b

2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
