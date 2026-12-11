# data.s - directives, expressions, sections, alignment.

    .equ    A, 3
    .set    B, A * 2 + 1        # 7
    .equ    C, A + B | 8        # GNU as: | before +, so A + (B | 8) = 18
    .equ    D, 1 << A + 1       # (1 << 3) + 1 = 9
    .equ    E, -A * ~1          # 6
    .equ    F, (A + B) * 2      # 20
    .equ    G, 100 / 7 % 4      # 2
    .equ    H, 0x10 ^ 0x11 & 0x3    # 0x10 ^ (0x11 & 3) = 0x11
    .equ    I, 64 >> 2 - 1      # 16 - 1 = 15

    .section .text
    addi    a0, a0, A
    addi    a0, a0, B
    addi    a0, a0, C
    addi    a0, a0, D
    addi    a0, a0, E
    addi    a0, a0, F
    addi    a0, a0, G
    addi    a0, a0, H
    addi    a0, a0, I
    .balign 16
    ret
    .align  3
    ret

    .section .rodata
msg:
    .ascii  "tab\there, quote \", back\\slash, \x41\101\0end\n"
msg_end:
    .string "a#b", "c"          # a # in a string isn't a comment
    .byte   '#', ';'
    .byte   1, 2, 3, -1, 255, 'z' - 'a', msg_end - msg
    .balign 4
    .half   0x1234, -2
    .short  1
    .2byte  2
    .word   0x12345678, msg
    .long   3
    .4byte  4
    .p2align 3
    .dword  0x123456789abcdef0, msg_end, -1
    .quad   5
    .8byte  6
    .balign 8, 0xee
    .byte   7
    .balign 8, 0xee
    .zero   3
    .skip   2, 0x55
    .space  5, 'x'

    .data
counter:
    .dword  42
    .byte   1
    .balign 16
table:
    .dword  counter, table, msg, end_of_bss

    .bss
    .space  10
    .balign 32
big:
    .space  100
end_of_bss:
