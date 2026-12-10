/*
 * linker.ld - tells the linker where each part of the kernel goes in memory.
 *
 * The assembler turns each .s file into an "object file" whose addresses are
 * not final yet. The linker combines object files and assigns real addresses,
 * following this script.
 *
 * Symbols defined here (like __text_end) can be used in the code like labels.
 */

OUTPUT_ARCH(riscv)
ENTRY(_start)               /* Recorded in the ELF file: where execution starts. */

SECTIONS
{
    /* RAM on QEMU's "virt" board starts at 0x80000000. OpenSBI occupies the
     * beginning, and by convention jumps to 0x80200000 for the kernel. */
    . = 0x80200000;
    __kernel_start = .;

    /* Each group below starts on a new page (4 KiB boundary), because
     * virtual memory sets permissions page by page:
     *   code      read + execute
     *   rodata    read only
     *   data/bss  read + write  */

    __text_start = .;
    .text : {
        *(.text.entry)      /* _start first, so it lands exactly at 0x80200000. */
        *(.text .text.*)    /* Then all other code. */
    }
    . = ALIGN(4096);
    __text_end = .;

    __rodata_start = .;
    .rodata : { *(.rodata .rodata.*) }   /* Constants: messages, tables. */
    . = ALIGN(4096);
    __rodata_end = .;

    __data_start = .;
    .data   : { *(.data .data.*) }       /* Variables with an initial value. */
    /* Variables that start at zero, and the stack. The kernel clears this
     * region itself at start-up, using these two symbols to find it. */
    .bss : {
        . = ALIGN(8);
        __bss_start = .;
        *(.bss .bss.*)
        . = ALIGN(8);
        __bss_end = .;
    }

    /* End of the kernel, rounded up to a page boundary. Memory from here to
     * the end of RAM is free for the page allocator. */
    . = ALIGN(4096);
    __kernel_end = .;
}
