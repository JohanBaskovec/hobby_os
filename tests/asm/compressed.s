# compressed.s - each instruction that has a 2-byte form (-march=rv64imac),
# at the edges of what the form takes, and branches of every length.
# (tests/asm.py runs it twice: without compressed instructions, and with.)

.equ SMALL, 31

start:
    # addi: c.addi, c.addi16sp, c.addi4spn, c.li, c.mv, c.nop
    addi    a0, a0, 1
    addi    a0, a0, -32
    addi    a0, a0, 32          # too big for c.addi
    addi    a0, a0, 0           # c.mv a0, a0
    addi    a0, a1, 1           # two registers: no short form
    addi    sp, sp, 16          # c.addi (before c.addi16sp)
    addi    sp, sp, 32          # c.addi16sp
    addi    sp, sp, -512
    addi    sp, sp, 496
    addi    sp, sp, 512         # too big
    addi    sp, sp, 40          # not a multiple of 16
    addi    a0, sp, 4           # c.addi4spn
    addi    s1, sp, 1020
    addi    s1, sp, 1024        # too big
    addi    t0, sp, 8           # t0 isn't one of x8-x15
    addi    a0, zero, 0         # c.li
    addi    a0, zero, -32
    addi    a0, zero, SMALL
    addi    zero, zero, 0       # c.nop
    addi    zero, zero, 5
    addi    zero, a0, 1
    nop
    li      zero, 0             # not c.nop
    li      a0, 0
    li      ra, -32
    li      a0, 0x80200000      # addiw, then c.slli
    li      a5, 0x12345         # c.lui, then addiw
    mv      a0, a1              # c.mv
    mv      sp, a0
    mv      a0, zero            # mv is c.mv or nothing (not c.li)
    mv      zero, a0

    # addiw, lui, the shifts, andi
    addiw   a0, a0, 0           # c.addiw
    sext.w  s0, s0
    sext.w  s0, s1
    addiw   a0, a0, 31
    addiw   a0, a0, 32
    addiw   a0, zero, 1
    lui     a0, 1               # c.lui
    lui     a0, 31
    lui     a0, 32
    lui     a0, 0xfffe0
    lui     a0, 0xfffdf
    lui     a0, 0
    lui     sp, 1
    lui     zero, 1
    slli    a0, a0, 1           # c.slli
    slli    t6, t6, 63
    slli    a0, a0, 0
    slli    a0, a1, 1
    srli    a0, a0, 32          # c.srli
    srai    s1, s1, 63          # c.srai
    srli    t0, t0, 1
    andi    a5, a5, -32         # c.andi
    andi    a5, a5, 31
    andi    a5, a5, 32
    andi    t0, t0, 1

    # Two registers
    add     a0, a0, a1          # c.add
    add     a0, a1, a0          # c.add, the other way round
    add     a0, zero, a1        # c.mv
    add     a0, a0, zero
    add     t3, t3, t4
    sub     s0, s0, a5          # c.sub
    sub     s0, a5, s0          # not the other way: a - b isn't b - a
    and     a1, a2, a1          # c.and
    or      a1, a1, a2          # c.or
    xor     a1, a1, a2          # c.xor
    addw    a1, a2, a1          # c.addw
    subw    a1, a1, a2          # c.subw
    and     t0, t0, t1
    mul     a0, a0, a1

    # Loads and stores
    lw      a0, 0(sp)           # c.lwsp
    lw      a0, 252(sp)
    lw      a0, 256(sp)
    lw      a0, 2(sp)
    lw      zero, 4(sp)
    ld      ra, 504(sp)         # c.ldsp
    ld      ra, 512(sp)
    ld      ra, 4(sp)
    lw      a0, 124(a1)         # c.lw
    lw      a0, 128(a1)
    ld      s0, 248(a5)         # c.ld
    ld      s0, 256(a5)
    ld      t0, 0(a5)
    lwu     a0, 0(a1)
    sw      a0, 252(sp)         # c.swsp
    sw      zero, 0(sp)
    sd      zero, 8(sp)         # c.sdsp
    sd      ra, 504(sp)
    sd      ra, 508(sp)
    sw      a0, 124(a1)         # c.sw
    sw      zero, 0(a1)
    sd      a5, 248(s0)         # c.sd
    sd      a5, -8(s0)

    # Jumps to a register
    ret                         # c.jr ra
    jr      t0                  # c.jr
    jalr    t0                  # c.jalr
    jalr    ra, t0              # these stay 4 bytes
    jalr    ra, 0(t0)
    jalr    ra, t0, 0
    jalr    zero, 0(ra)
    jr      zero
    ebreak                      # c.ebreak
    ecall
    la      a0, near            # auipc and addi: never compressed
    call    near
    tail    near

    # Branches: c.beqz/c.bnez to -256..254, beq... to -4096..4094; further,
    # the opposite branch over a jal.
near:
    beqz    s0, near            # c.beqz
    bnez    a5, near            # c.bnez
    beq     s1, zero, near      # c.beqz too
    beq     s1, x0, near
    beq     zero, s1, near      # not this way round
    beqz    t0, near            # t0: beq
    bltz    a0, near
    j       near                # c.j
    jal     zero, near          # jal: never c.j
    jal     near
    beqz    a0, 1f              # 252 bytes after it: as c.beqz, 254 away
    .space  252                 # (it reaches); as beq, 256 (that too).
1:  beqz    a0, 2f              # Both are right: GNU's first guess decides.
    .space  254
2:  beqz    a0, 3f
    .space  256
3:  .space  256
    beqz    a0, 3b              # 256 back: c.beqz still reaches
4:  .space  2048
    j       4b                  # 2048 back: c.j still reaches
    beqz    a0, far             # more than 4 KiB: the long form
    bnez    s0, far
    blt     a0, a1, far
    j       far                 # c.j only to 2 KiB
    .option norvc
    beqz    a0, near            # .option norvc: no compressed instructions
    addi    a0, a0, 1
    .option rvc
    addi    a0, a0, 1           # .option rvc: compressed (even without "c")
    beqz    a0, near
    .option norvc
    .space  4090
far:
    beqz    s0, near            # more than 4 KiB back
    beqz    a0, other           # in another section: the long form
    j       other
    ret


.section .text.entry
other:
    beqz    a0, far
    j       near
    ret
