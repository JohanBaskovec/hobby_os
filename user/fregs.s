# fregs - are a program's floating-point registers its own? (step 72)
#
# It puts a pattern in f0-f31 and in fcsr's flags, then 100 times sleeps
# 1 ms (other programs run meanwhile, maybe on this hart, and it may wake
# up on another) and checks them. The pattern comes from the time it
# started: copies running at once ("bench fregs") each have their own.
#
# asm knows fld and fsd (step 72), not the float unit's other
# instructions: the registers are loaded from memory, and stored back to
# be compared.

.equ ROUNDS, 100

.section .text
.global main
main:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    rdtime  t0                  # The pattern: (the time << 8) + i, for fi.
    slli    t0, t0, 8
    la      t1, pattern
    li      t2, 0
    li      t3, 32
1:  add     t4, t0, t2
    sd      t4, 0(t1)
    addi    t1, t1, 8
    addi    t2, t2, 1
    blt     t2, t3, 1b
    srli    t0, t0, 8           # And fcsr's 5 flags (its rounding mode
    andi    t0, t0, 31          # stays: to the nearest).
    sd      t0, 0(t1)
    csrw    fcsr, t0
    la      a0, pattern
    call    fregs_load
    li      s0, ROUNDS
2:  li      a0, 1               # Sleep: someone else's turn.
    call    sleep
    la      a0, seen            # What do the registers hold now?
    call    fregs_store
    csrr    t0, fcsr
    sd      t0, 32*8(a0)
    la      t1, pattern
    li      t2, 33
3:  ld      t3, 0(a0)
    ld      t4, 0(t1)
    bne     t3, t4, .Llost
    addi    a0, a0, 8
    addi    t1, t1, 8
    addi    t2, t2, -1
    bnez    t2, 3b
    addi    s0, s0, -1
    bnez    s0, 2b
    la      a0, msg_kept
    call    print
    li      a0, 0
    j       .Ldone
.Llost:
    la      a0, msg_lost
    call    print
    li      a0, 1
.Ldone:
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# fregs_load: f0-f31 = the 32 values at a0. fregs_store: the other way.
fregs_load:
    fld     f0, 0(a0)
    fld     f1, 8(a0)
    fld     f2, 16(a0)
    fld     f3, 24(a0)
    fld     f4, 32(a0)
    fld     f5, 40(a0)
    fld     f6, 48(a0)
    fld     f7, 56(a0)
    fld     f8, 64(a0)
    fld     f9, 72(a0)
    fld     f10, 80(a0)
    fld     f11, 88(a0)
    fld     f12, 96(a0)
    fld     f13, 104(a0)
    fld     f14, 112(a0)
    fld     f15, 120(a0)
    fld     f16, 128(a0)
    fld     f17, 136(a0)
    fld     f18, 144(a0)
    fld     f19, 152(a0)
    fld     f20, 160(a0)
    fld     f21, 168(a0)
    fld     f22, 176(a0)
    fld     f23, 184(a0)
    fld     f24, 192(a0)
    fld     f25, 200(a0)
    fld     f26, 208(a0)
    fld     f27, 216(a0)
    fld     f28, 224(a0)
    fld     f29, 232(a0)
    fld     f30, 240(a0)
    fld     f31, 248(a0)
    ret

fregs_store:
    fsd     f0, 0(a0)
    fsd     f1, 8(a0)
    fsd     f2, 16(a0)
    fsd     f3, 24(a0)
    fsd     f4, 32(a0)
    fsd     f5, 40(a0)
    fsd     f6, 48(a0)
    fsd     f7, 56(a0)
    fsd     f8, 64(a0)
    fsd     f9, 72(a0)
    fsd     f10, 80(a0)
    fsd     f11, 88(a0)
    fsd     f12, 96(a0)
    fsd     f13, 104(a0)
    fsd     f14, 112(a0)
    fsd     f15, 120(a0)
    fsd     f16, 128(a0)
    fsd     f17, 136(a0)
    fsd     f18, 144(a0)
    fsd     f19, 152(a0)
    fsd     f20, 160(a0)
    fsd     f21, 168(a0)
    fsd     f22, 176(a0)
    fsd     f23, 184(a0)
    fsd     f24, 192(a0)
    fsd     f25, 200(a0)
    fsd     f26, 208(a0)
    fsd     f27, 216(a0)
    fsd     f28, 224(a0)
    fsd     f29, 232(a0)
    fsd     f30, 240(a0)
    fsd     f31, 248(a0)
    ret

.section .rodata
msg_kept:   .asciz "fregs: f0-f31 and fcsr kept, 100 naps\n"
msg_lost:   .asciz "fregs: my floating-point registers changed while I slept!\n"

.section .data
pattern:    .space  33*8
seen:       .space  33*8
