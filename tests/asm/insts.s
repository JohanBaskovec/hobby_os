# insts.s - every instruction asm knows, with registers in all positions.
# The test: asm's bytes must be GNU's (tests/asm.py).

    add     a0, a1, a2
    sub     zero, ra, sp
    sll     gp, tp, t0
    slt     t1, t2, s0
    sltu    s1, a3, a4
    xor     a5, a6, a7
    srl     s2, s3, s4
    sra     s5, s6, s7
    or      s8, s9, s10
    and     s11, t3, t4
    addw    t5, t6, x0
    subw    x1, x2, x3
    sllw    x31, x30, x29
    srlw    fp, x8, x9
    sraw    a0, a0, a0
    mul     a0, a1, a2
    mulh    a3, a4, a5
    mulhsu  a6, a7, t0
    mulhu   t1, t2, t3
    div     t4, t5, t6
    divu    s0, s1, s2
    rem     s3, s4, s5
    remu    s6, s7, s8
    mulw    s9, s10, s11
    divw    a0, a1, a2
    divuw   a0, a1, a2
    remw    a0, a1, a2
    remuw   a0, a1, a2

    addi    a0, a1, -2048
    addi    a0, a1, 2047
    slti    t0, t1, -1
    sltiu   t0, t1, 1
    xori    a0, a0, -1
    ori     a0, a0, 0x7ff
    andi    a0, a0, 255
    addiw   a0, a0, -5
    slli    a0, a1, 63
    srli    a0, a1, 1
    srai    a0, a1, 32
    slliw   a0, a1, 31
    srliw   a0, a1, 0
    sraiw   a0, a1, 17

    lb      a0, 0(a1)
    lh      a0, -2(sp)
    lw      a0, 2047(sp)
    ld      ra, -2048(s0)
    lbu     t0, (t1)
    lhu     t0, 8 * 3(t1)
    lwu     t0, (4)(t1)
    sb      a0, 1(a1)
    sh      a0, -1(a1)
    sw      zero, 100(sp)
    sd      ra, 2040(sp)

    lui     a0, 0xfffff
    lui     t0, 0
    auipc   t1, 0x12345

    csrrw   a0, sstatus, a1
    csrrs   zero, sie, t0
    csrrc   t1, satp, zero
    csrrwi  a0, sscratch, 31
    csrrsi  a0, stvec, 0
    csrrci  a0, 0x123, 5
    csrr    a0, sepc
    csrr    a1, scause
    csrr    a2, stval
    csrr    a3, sip
    csrr    a4, mstatus
    csrr    a5, mhartid
    csrr    a6, mepc
    csrr    a7, mcause
    csrr    t0, mtvec
    csrr    t0, misa
    csrr    t0, medeleg
    csrr    t0, mideleg
    csrr    t0, mie
    csrr    t0, mscratch
    csrr    t0, mtval
    csrr    t0, mip
    csrr    t0, scounteren
    csrr    t0, stimecmp
    csrr    t0, menvcfg
    csrr    t0, cycle
    csrr    t0, time
    csrr    t0, instret
    csrw    stvec, a0
    csrs    sstatus, t0
    csrc    sstatus, t1
    csrwi   sie, 0
    csrsi   sstatus, 2
    csrci   sstatus, 31
    rdtime  a0
    rdcycle a1
    rdinstret a2

    ecall
    ebreak
    sret
    mret
    wfi
    fence
    fence   rw, rw
    fence   iorw, o
    fence   r, w
    fence.i
    sfence.vma
    sfence.vma a0
    sfence.vma a0, a1
    sfence.vma zero, zero

    lr.w    a0, (a1)
    lr.d    t0, (s1)
    lr.d.aq a0, (a1)
    sc.w    a0, a2, (a1)
    sc.d    t1, t2, (sp)
    sc.d.rl a0, a2, 0(a1)
    amoswap.w a0, a1, (a2)
    amoswap.d a0, a1, (a2)
    amoswap.d.aq t0, t1, (s0)
    amoswap.d.rl zero, zero, (a0)
    amoswap.d.aqrl a5, a4, (a3)
    amoadd.w a0, a1, (a2)
    amoadd.d zero, a1, (a2)
    amoxor.w a0, a1, (a2)
    amoxor.d a0, a1, (a2)
    amoand.w a0, a1, (a2)
    amoand.d a0, a1, (a2)
    amoor.w a0, a1, (a2)
    amoor.d s10, s11, (t6)
    amomin.w a0, a1, (a2)
    amomin.d a0, a1, (a2)
    amomax.w a0, a1, (a2)
    amomax.d a0, a1, (a2)
    amominu.w a0, a1, (a2)
    amominu.d a0, a1, (a2)
    amomaxu.w a0, a1, (a2)
    amomaxu.d.aqrl a0, a1, (a2)
    nop
    ret
