# li.s - li makes 1 to 8 instructions, depending on the value, exactly as
# GNU as chooses them.

    .equ    KB, 1024
    .equ    BASE, 0x80200000

    li      a0, 0
    li      a0, 1
    li      a0, -1
    li      a0, 2047
    li      a0, -2048
    li      a0, 2048
    li      a0, -2049
    li      a0, 4095
    li      a0, 4096
    li      a0, 0x800
    li      a0, 0x7ff00
    li      a0, 0x12345678
    li      a0, 0x7fffffff
    li      a0, 0x7ffff800
    li      a0, 0x7ffff7ff
    li      a0, -0x80000000
    li      a0, -0x7fffffff
    li      a0, 0x80000000
    li      a0, 0x80000001
    li      a0, 0xffffffff
    li      a0, 0x100000000
    li      a0, 0x123456789
    li      a0, 0x123456789abcdef0
    li      a0, 0x7fffffffffffffff
    li      a0, 0x8000000000000000
    li      a0, 0xffffffff00000000
    li      a0, 0xfedcba9876543210
    li      a0, -0x123456789
    li      a0, 0x0000800000000800
    li      a0, 0x00000fff00000fff
    li      a0, 0x5555555555555555
    li      t6, BASE
    li      t6, BASE + 64 * KB
    li      sp, BASE + 128 * KB - 16
    li      a7, 'A'
    li      a7, '\n'
    li      a7, -'0'
    li      s0, 0b1011
    li      s0, 0777
    li      s0, 1 << 40
    li      s0, ~0
    li      s0, -(1 << 31)
