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
#   2. install the trap handler (first, so any later mistake gets reported)
#   3. find the RAM in the device tree and set up the page allocator
#   4. build the page tables and turn on virtual memory
#   5. start the timer and the UART interrupts, set up the process table
#   6. turn interrupts on
#   7. find the disk and load the file system (the disk driver waits for
#      the disk's interrupts, so interrupts must be on)
#   8. start the other harts (step 47), then the shell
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
    la      a0, msg_newline
    call    uart_puts

    # --- 2. Install the trap handler ------------------------------------------
    # stvec ("supervisor trap vector") holds the address the CPU jumps to on
    # a trap (see trap.s).
    la      t0, trap_entry
    csrw    stvec, t0
    csrw    sscratch, zero      # 0 = "the kernel is running" (see trap.s).
    mv      a0, s0              # tp = this hart's record (step 47, harts.s).
    call    harts_boot

    # Let the kernel read and write pages marked U (user), which the CPU
    # otherwise forbids, to stop a buggy kernel from following a pointer a
    # program gave it by mistake. We check those pointers ourselves (see
    # check_user_range in proc.s), and we need to copy data in and out.
    li      t0, SSTATUS_SUM
    csrs    sstatus, t0
    li      t0, SSTATUS_FS_INITIAL  # The floating-point unit on (step 72):
    csrs    sstatus, t0             # for the programs (the kernel has none).

    # --- 3. Memory ---------------------------------------------------------------
    # Ask the device tree where the RAM is and how big it is.
    mv      a0, s1
    call    dtb_find_memory     # a0 = base, a1 = size
    bnez    a1, 3f
    la      a0, msg_no_memory
    call    panic
3:  la      t0, ram_start
    sd      a0, 0(t0)
    add     t1, a0, a1
    la      t0, ram_end
    sd      t1, 0(t0)

    # The device tree itself sits in RAM: remember where, so that we don't
    # hand its pages out.
    la      t0, dtb_start
    sd      s1, 0(t0)
    mv      a0, s1
    call    dtb_total_size
    add     t1, s1, a0
    la      t0, dtb_end
    sd      t1, 0(t0)

    # Everything from the end of the kernel to the end of RAM is free, except
    # the device tree.
    la      a0, __kernel_end
    la      t0, ram_end
    ld      a1, 0(t0)
    la      t0, dtb_start
    ld      a2, 0(t0)
    la      t0, dtb_end
    ld      a3, 0(t0)
    call    page_init

    la      a0, msg_ram         # "RAM: 128 MiB at 0x..., 32245 pages free"
    call    uart_puts
    la      t0, ram_start
    ld      t1, 0(t0)
    la      t0, ram_end
    ld      a0, 0(t0)
    sub     a0, a0, t1
    srli    a0, a0, 20          # Bytes -> MiB: divide by 2^20.
    call    print_dec
    la      a0, msg_mib_at
    call    uart_puts
    la      t0, ram_start
    ld      a0, 0(t0)
    call    print_hex
    la      a0, msg_comma
    call    uart_puts
    la      t0, pages_free
    ld      a0, 0(t0)
    call    print_dec
    la      a0, msg_pages_free
    call    uart_puts

    # --- 4. Virtual memory -------------------------------------------------------
    la      t0, pages_free      # Remember the free pages, to show how much
    ld      s2, 0(t0)           # the page tables cost.
    call    vm_init
    la      a0, msg_paging
    call    uart_puts
    la      t0, pages_free
    ld      t0, 0(t0)
    sub     a0, s2, t0          # Pages used by page tables
    call    print_dec
    la      a0, msg_tables
    call    uart_puts

    # --- 4b. The screen (step 31), the keyboard (step 32), the mouse (step 91) ---
    call    display_init        # A GPU? Then everything printed shows on it.
    call    keyboard_init       # A keyboard? plic_init routes its interrupt.
    call    mouse_start         # A mouse? The same (step 91).
    call    net_init            # A network card? The same (step 39).
    call    sound_start         # A sound card? Its stream out starts (141).

    # --- 5. Start the timer and device interrupts ------------------------------
    call    timer_init          # Timer: 100 ticks per second
    call    uart_init           # UART: interrupt when a key is typed
    call    plic_init           # PLIC: forward UART interrupts to us
    call    proc_init           # This code becomes process 0 (the shell).

    # --- 6. Interrupts on -------------------------------------------------------
    li      t0, SSTATUS_SIE     # The master switch: from the next instruction
    csrs    sstatus, t0         # on, interrupts can arrive at any moment.

    # --- 7. Disk and file system ---------------------------------------------
    call    disk_init
    call    fs_init
    call    files_init          # Open files (step 35): none yet.

    # --- 7b. The other harts (step 47) -------------------------------------------
    call    harts_start         # They start, and wait for work.
    li      t0, 1               # Every hart has a scheduler now: a process
    la      t1, disk_sleeps     # waiting for the disk can sleep (step 51).
    sd      t0, 0(t1)

    # --- 8. Hand over to the shell ---------------------------------------------
    call    shell_run           # Never returns.

# --- Messages ----------------------------------------------------------------
.section .rodata
msg_banner:     .asciz "\r\nhobby_os 0.11 - booted on hart "
msg_no_memory:  .asciz "no memory found in the device tree"
msg_ram:        .asciz "RAM: "
msg_mib_at:     .asciz " MiB at "
msg_comma:      .asciz ", "
msg_pages_free: .asciz " pages of 4 KiB free\r\n"
msg_paging:     .asciz "Virtual memory on (Sv39), page tables use "
msg_tables:     .asciz " pages\r\n"
msg_newline:    .asciz "\r\n"

# --- The memory map, filled in at start-up (used by the shell's "mem") -------
.section .bss
.balign 8
.global ram_start, ram_end, dtb_start, dtb_end
ram_start:  .dword 0
ram_end:    .dword 0
dtb_start:  .dword 0
dtb_end:    .dword 0

# --- The stack ---------------------------------------------------------------
# 16 KiB. RISC-V wants sp aligned to 16 bytes.
.balign 16
stack_bottom:
    .space  16384
stack_top:
