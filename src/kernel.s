# =============================================================================
# kernel.s - Step 1: the smallest possible RISC-V kernel
# =============================================================================
#
# How we get here: QEMU emulates a RISC-V board called "virt". When it starts,
# the CPU first runs firmware called OpenSBI (it plays the role a BIOS plays
# on a PC). OpenSBI sets up the machine, switches the CPU to "supervisor
# mode" (the privilege level meant for an OS kernel) and jumps to address
# 0x80200000, where QEMU has loaded our kernel.
#
# On arrival, OpenSBI leaves us two values:
#   a0 = the id of the CPU core ("hart") running this code
#   a1 = the address of the "device tree", a description of the hardware
# We don't need either yet.
#
# All we do is print a message on the serial port (UART), then sleep forever.
# =============================================================================

# --- Constants: where the hardware is ----------------------------------------
# On the "virt" board, the UART (a 16550-compatible serial port) appears at
# address 0x10000000. "Memory-mapped I/O": its registers look like bytes of
# memory, so we talk to it with ordinary load and store instructions.
.equ UART_BASE,     0x10000000
.equ UART_THR,      0           # Transmit Holding Register: write a byte here to send it
.equ UART_LSR,      5           # Line Status Register: tells us if the UART is busy
.equ LSR_TX_IDLE,   0x20        # LSR bit 5: set when the UART can accept a new byte

# --- Code --------------------------------------------------------------------
.section .text.entry            # The linker script puts this section first,
.global _start                  # so _start is exactly at 0x80200000.
_start:
    # 1. Set up a stack. "la" (load address) puts the address of a label in a
    #    register. The stack grows downward, so sp starts at the top.
    la      sp, stack_top

    # 2. Print our message. Arguments go in a0, a1, ... by convention.
    la      a0, message
    call    print_string

    # 3. Nothing else to do: sleep forever.
hang:
    wfi                         # "Wait For Interrupt": pause the core.
    j       hang                # If something wakes us, go back to sleep.

# -----------------------------------------------------------------------------
# print_string: send a zero-terminated string to the UART.
#   a0 = address of the string
# Uses t0-t3 ("temporary" registers: a function may change them freely).
# -----------------------------------------------------------------------------
print_string:
    li      t1, UART_BASE       # t1 = address of the UART
.Lnext_char:
    lbu     t0, 0(a0)           # t0 = the byte at address a0 ("load byte unsigned")
    beqz    t0, .Ldone          # A zero byte ends the string.
.Lwait:
    lbu     t2, UART_LSR(t1)    # Read the line status register...
    andi    t2, t2, LSR_TX_IDLE # ...keep only the "ready to send" bit...
    beqz    t2, .Lwait          # ...and loop while the UART is still busy.
    sb      t0, UART_THR(t1)    # Store the byte: the UART sends it.
    addi    a0, a0, 1           # Move to the next character.
    j       .Lnext_char
.Ldone:
    ret                         # Return to the address saved in ra by "call".

# --- Read-only data ----------------------------------------------------------
.section .rodata
message:
    # \r = carriage return (back to column 0), \n = new line.
    # .asciz adds the terminating zero byte for us.
    .asciz "Hello from hobby_os!\r\nI am a RISC-V kernel written in assembly, running in supervisor mode.\r\n"

# --- The stack ---------------------------------------------------------------
# .bss holds memory that needs no initial value, so it takes no space in the
# file. We reserve 4 KiB for the stack. RISC-V wants sp aligned to 16 bytes.
.section .bss
.balign 16
stack_bottom:
    .space  4096
stack_top:
