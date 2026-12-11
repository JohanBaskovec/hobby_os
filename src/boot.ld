/*
 * boot.ld - where the boot loader's parts go (asm -T boot.ld; see boot.s).
 *
 * QEMU loads the loader where it loaded the kernel before, at 0x80200000,
 * and OpenSBI jumps there. All of it is code and constant strings, in one
 * section: boot.s copies the whole loader, from _start to loader_end, out
 * of the kernel's way.
 */

OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS
{
    . = 0x80200000;
    .text : {
        *(.text.entry)      /* _start first */
        *(.text .text.*)
    }
}
