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
#   3. start the timer and the UART interrupts
#   4. turn interrupts on and start the shell
# =============================================================================

.include "riscv.inc"

.section .text.entry            # The linker script puts this section first,
.global _start                  # so _start is exactly at 0x80200000.
_start:
    # --- 1. Stack and .bss ---------------------------------------------------
    la      sp, stack_top
    mv      s0, a0              # Keep the hart id and the device tree
    mv      s1, a1              # address; a0 and a1 are about to be reused.

    # .bss holds variables that must start at zero. It takes no room in the
    # kernel file, so nobody has written those zeros into memory: we do it.
    # The linker script gives us the start and end addresses.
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
    la      a0, msg_dtb
    call    uart_puts
    mv      a0, s1
    call    print_hex
    la      a0, msg_newline
    call    uart_puts

    # --- 2. Install the trap handler ------------------------------------------
    # stvec ("supervisor trap vector") holds the address the CPU jumps to on
    # a trap (see trap.s).
    la      t0, trap_entry
    csrw    stvec, t0

    # --- 3. Start the timer and device interrupts ------------------------------
    call    timer_init          # Timer: one tick per second
    call    uart_init           # UART: interrupt when a key is typed
    call    plic_init           # PLIC: forward UART interrupts to us

    # --- 4. Interrupts on, then hand over to the shell -------------------------
    li      t0, SSTATUS_SIE     # The master switch: from the next instruction
    csrs    sstatus, t0         # on, interrupts can arrive at any moment.
    call    shell_run           # Never returns.

# --- Messages ----------------------------------------------------------------
.section .rodata
msg_banner:   .asciz "\r\nhobby_os 0.3 - booted on hart "
msg_dtb:      .asciz ", device tree at "
msg_newline:  .asciz "\r\n"

# --- The stack ---------------------------------------------------------------
# 16 KiB. RISC-V wants sp aligned to 16 bytes.
.section .bss
.balign 16
stack_bottom:
    .space  16384
stack_top:
