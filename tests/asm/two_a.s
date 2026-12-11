# two_a.s - with two_b.s: labels of the same name in two files, .global,
# and how the files' pieces of each section are put together.
# with: two_b.s

    .equ    SIZE, 8             # each file has its own constants

    .section .text.entry
    .global _start
_start:
    call    main
    j       done

    .text
    .global done
helper:                         # two_b.s has a helper too
    li      a0, SIZE
    ret
done:
    la      a0, shared
    la      a1, local
    tail    helper

    .section .rodata
    .global shared
shared:
    .asciz  "A"
local:
    .byte   1

    .data
    .balign 4
    .word   SIZE
