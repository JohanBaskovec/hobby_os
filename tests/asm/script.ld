/* script.ld - the layout of script.s: a linker script that uses more of
 * the language than user.ld does. */
OUTPUT_ARCH(riscv)
ENTRY(start)

SECTIONS
{
    . = 0x10000;
    first = .;
    .rodata : { *(.rodata) }            /* the read-only data first */
    . = ALIGN(0x100);
    code_start = .;
    .text : {
        *(.text.entry)
        . = ALIGN(16);
        middle = .;
        *(.text*)                       /* .text, and .text.anything */
    }
    gap = . + 0x20;
    . = gap;
    .data : {
        *(.data)
        *(.rodata)                      /* placed already: nothing more */
    }
    .nothing : { *(.nothing) }          /* empty: left out */
    .bss : {
        . = ALIGN(8);
        bss_start = .;
        *(.bss)
        bss_end = .;
    }
    end = ALIGN(4096) + (2 - 1) * 16;
}
