/*
 * user.ld - how to lay out a hobby_os program.
 *
 * A program file is a "flat binary": the exact bytes to put in memory at
 * 0x40000000, nothing else (no ELF header). The kernel copies the file there
 * and jumps to its first byte, so _start must come first.
 *
 * Since step 24, programs in assembly are assembled by hobby_os's own
 * assembler, asm (user/asm.hob), which lays them out as this file says. GNU's
 * linker uses it in tests/asm.py, to check that asm writes the same bytes.
 */
OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS
{
    . = 0x40000000;
    .text : {
        *(.text.entry)          /* _start, from lib.s: the first byte */
        *(.text .text.*)
    }
    .rodata : { *(.rodata .rodata.*) }
    /* .bss (variables that start at zero) goes INSIDE .data, so that its
       zeros are written into the file: the kernel loads the file as it is
       and doesn't know about .bss. */
    .data : {
        *(.data .data.*)
        *(.bss .bss.* COMMON)
    }
}
