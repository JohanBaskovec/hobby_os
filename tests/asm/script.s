# script.s - laid out by script.ld, not user.ld: sections in another order,
# names the script defines, .bss after the end of the file.
# script: script.ld

    .include "script.inc"

    .section .text.entry
    .global start
start:
    la      a0, bss_start
    la      a1, bss_end
    call    main
    j       start

    .text
main:
    li      a0, COUNT
    la      t0, table
    ret

    .section .rodata
    .balign 32
message:
    .asciz  "rodata comes first"

    .data
table:
    .dword  first, code_start, middle, gap, bss_start, bss_end, end
    .dword  start, main, message, table, buffer
    .byte   1

    .bss
    .balign 16
buffer:
    .space  COUNT * 8
