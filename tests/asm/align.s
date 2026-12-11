# align.s - padding in code, as GNU as does it: a 0 if the gap is odd, a
# c.nop (2 bytes) if needed, then nops. But .balign 4 (2 with compressed
# instructions) only aligns the end of the section: instructions are.

    .byte   1
    .balign 8                   # 0, c.nop, nop
    nop
    .half   1
    .balign 16                  # c.nop, nops
    .byte   1, 2, 3
    .balign 4                   # nothing here: at the end of .text
    .word   0x11223344
    .balign 2
    .byte   1
    .balign 4, 0xff             # with a value to fill with: here
    .p2align 3
    .balign 1
    ret
    .byte   5                   # .text's end: padded to 16

.data
    .byte   1
    .balign 4                   # data: here, with zeros
    .word   2
