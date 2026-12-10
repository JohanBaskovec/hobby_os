/*
 * linker.ld - tells the linker where each part of the kernel goes in memory.
 *
 * The assembler turns each .s file into an "object file" whose addresses are
 * not final yet. The linker combines object files and assigns real addresses,
 * following this script.
 */

OUTPUT_ARCH(riscv)
ENTRY(_start)               /* Recorded in the ELF file: where execution starts. */

SECTIONS
{
    /* RAM on QEMU's "virt" board starts at 0x80000000. OpenSBI occupies the
     * beginning, and by convention jumps to 0x80200000 for the kernel. */
    . = 0x80200000;
    __kernel_start = .;     /* Symbols defined here can be used in the code. */

    .text : {
        *(.text.entry)      /* _start first, so it lands exactly at 0x80200000. */
        *(.text .text.*)    /* Then all other code. */
    }

    .rodata : { *(.rodata .rodata.*) }   /* Constants, like our message. */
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

    /* End of the kernel, rounded up to a page (4 KiB) boundary. Memory from
     * here to the end of RAM is free for the page allocator. */
    . = ALIGN(4096);
    __kernel_end = .;
}
