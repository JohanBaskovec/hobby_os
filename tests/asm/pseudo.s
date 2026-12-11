# pseudo.s - the shorthands, and jumps backwards and forwards.

start:
    mv      a0, a1
    sext.w  a0, a1
    not     t0, t1
    neg     a0, a1
    negw    a0, a1
    seqz    a0, a1
    snez    a0, a1
    sltz    a0, a1
    sgtz    a0, a1
    beqz    a0, start
    bnez    a0, far
    bltz    a0, start
    bgez    a0, far
    blez    a0, start
    bgtz    a0, far
    bgt     a0, a1, start
    ble     a0, a1, far
    bgtu    a0, a1, start
    bleu    a0, a1, far
    beq     a0, a1, 1f
    bne     a0, a1, start
1:  blt     a0, a1, 1b
    bge     a0, a1, 2f
    bltu    a0, a1, 1f
    bgeu    a0, a1, start
1:  j       1b
    j       2f
2:  jal     start
    jal     ra, far
    jal     zero, 2b
    jal     t0, 1b
    jr      t0
    jalr    t0
    jalr    ra, t0
    jalr    ra, t0, 8
    jalr    zero, -4(t1)
    jalr    a0, 0(a1)
    call    far
    call    start
    tail    far
    tail    start
    la      a0, start
    la      a1, far
    la      t0, message
    lla     t1, message + 3
    la      a2, buffer
    la      a3, end
    ret
    .space  3000
far:
    beq     zero, zero, start + 4096 - 4096
    jal     zero, start
    la      sp, buffer + 64
    ret
end:

    .section .rodata
message:
    .asciz  "hi"

    .bss
buffer:
    .space  4096
