# two_b.s - see two_a.s. (Not a test by itself: two_a.s names it.)

    .equ    SIZE, 16

    .global main
main:
    call    helper
    la      a0, shared
    la      a1, local
    j       done
helper:
    li      a0, SIZE
    ret
    .balign 16
    nop

    .section .rodata
    .balign 8
local:
    .dword  helper, main, shared

    .bss
    .balign 8
    .space  24
    .data
    .byte   1, 2, 3
