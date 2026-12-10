# =============================================================================
# kernel.s - kernel entry point and start-up sequence
# =============================================================================
#
# OpenSBI jumps here (address 0x80200000) in supervisor mode, with:
#   a0 = the id of the CPU core ("hart") running this code
#   a1 = the address of the device tree (a description of the hardware)
#
# Start-up sequence:
#   1. set up a stack and clear the .bss section
#   2. install the trap handler
#   3. test it with a deliberate exception (ebreak)
#   4. start the timer and the UART interrupts
#   5. turn interrupts on and sleep; from then on, the kernel only runs when
#      an interrupt wakes it up
# =============================================================================

.include "riscv.inc"

.section .text.entry            # The linker script puts this section first,
.global _start                  # so _start is exactly at 0x80200000.
_start:
    # --- 1. Stack and .bss ---------------------------------------------------
    la      sp, stack_top
    mv      s0, a0              # Keep the hart id; a0 is about to be reused.

    # .bss holds variables that must start at zero (like the timer's tick
    # counter). It takes no room in the kernel file, so nobody has written
    # those zeros into memory: we do it ourselves. The linker script gives us
    # the start and end addresses.
    la      t0, __bss_start
    la      t1, __bss_end
1:  bgeu    t0, t1, 2f          # Stop when t0 reaches the end.
    sd      zero, 0(t0)         # Write 8 zero bytes.
    addi    t0, t0, 8
    j       1b
2:
    la      a0, msg_banner
    call    uart_puts
    mv      a0, s0
    call    print_dec
    la      a0, msg_newline
    call    uart_puts

    # --- 2. Install the trap handler ------------------------------------------
    # stvec ("supervisor trap vector") holds the address the CPU jumps to on
    # a trap. csrw writes a control register.
    la      t0, trap_entry
    csrw    stvec, t0
    la      a0, msg_stvec
    call    uart_puts
    la      a0, trap_entry
    call    print_hex
    la      a0, msg_newline
    call    uart_puts

    # --- 3. Test it: cause an exception on purpose ----------------------------
    # ebreak is the "breakpoint" instruction debuggers use. It always traps.
    la      a0, msg_test
    call    uart_puts
    ebreak
    la      a0, msg_survived
    call    uart_puts

    # --- 4. Start the timer and device interrupts ------------------------------
    call    timer_init          # Timer: one tick per second
    call    uart_init           # UART: interrupt when a key is typed
    call    plic_init           # PLIC: forward UART interrupts to us

    # --- 5. Interrupts on, then sleep forever ----------------------------------
    la      a0, msg_ready
    call    uart_puts
    li      t0, SSTATUS_SIE     # The master switch: from the next instruction
    csrs    sstatus, t0         # on, interrupts can arrive at any moment.
idle:
    wfi                         # Sleep until an interrupt. The trap handler
    j       idle                # runs, returns here, and we sleep again.

# -----------------------------------------------------------------------------
# console_input: called (from the UART interrupt) for each character typed.
#   a0 = the character
# For now we just echo it back, so you can see what you type.
# -----------------------------------------------------------------------------
.section .text
.global console_input
console_input:
    addi    sp, sp, -16
    sd      ra, 8(sp)

    li      t0, '\r'            # Enter sends a carriage return:
    beq     a0, t0, .Lenter     # move to the start of a new line.
    li      t0, 127             # Backspace sends 127 (DEL) on most terminals,
    beq     a0, t0, .Lbackspace
    li      t0, 8               # or 8 (BS) on some.
    beq     a0, t0, .Lbackspace
    call    uart_putc           # Anything else: print it as is.
    j       .Lout

.Lenter:
    la      a0, msg_newline
    call    uart_puts
    j       .Lout

.Lbackspace:
    la      a0, msg_erase       # Back one column, overwrite with a space,
    call    uart_puts           # then back again.

.Lout:
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- Messages ----------------------------------------------------------------
.section .rodata
msg_banner:   .asciz "\r\nhobby_os - step 2: traps\r\nRunning on hart "
msg_stvec:    .asciz "Trap handler installed at "
msg_test:     .asciz "Testing the trap handler with an ebreak instruction...\r\n"
msg_survived: .asciz "Back in the kernel: the exception was handled.\r\n"
msg_ready:    .asciz "Timer and keyboard interrupts on. Type something!\r\n(Quit QEMU with Ctrl-A, then X.)\r\n\r\n"
msg_newline:  .asciz "\r\n"
msg_erase:    .asciz "\b \b"

# --- The stack ---------------------------------------------------------------
# 16 KiB. RISC-V wants sp aligned to 16 bytes.
.section .bss
.balign 16
stack_bottom:
    .space  16384
stack_top:
