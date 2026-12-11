/* no_data.ld: no place for .data */
SECTIONS
{
    . = 0x40000000;
    .text : { *(.text) }
    .bss : { *(.bss) }
}
