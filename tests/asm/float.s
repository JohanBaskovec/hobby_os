# float.s - the floating-point unit's loads and stores, and its control
# register (step 72): what the kernel needs to save a program's f0-f31.
# With compressed instructions: c.fld, c.fsd, c.fldsp, c.fsdsp, as for ld.

    fld     f0, 0(a0)
    fld     ft1, 8(s1)          # c.fld: f8-f15 and x8-x15, offset 0-248
    fld     fs0, 8(s1)
    fld     fa5, 248(a5)
    fld     fa5, 256(a5)        # too far for c.fld
    fld     f31, -8(t0)
    fld     f0, 0(sp)           # c.fldsp: f0 too (c.ldsp can't load x0)
    fld     ft11, 504(sp)
    fld     ft11, 512(sp)
    fsd     f0, 0(a0)
    fsd     fs1, 16(a4)
    fsd     fa0, 248(s0)
    fsd     f31, 2040(t6)
    fsd     ft0, 0(sp)
    fsd     fs11, 504(sp)
    fsd     fs11, 4(sp)         # not a multiple of 8
    flw     fa0, 4(a0)          # (no short form on RV64)
    fsw     fa0, -4(sp)
    csrr    t0, fcsr
    csrw    fcsr, t0
    csrr    t1, frm
    csrr    t2, fflags
    ret
