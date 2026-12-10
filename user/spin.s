# spin - print a character every second, forever. Stop it with Ctrl-C (or
# with kill, if it runs in the background).
#
#   spin       prints dots
#   spin x     prints x's
#
# Between characters it spins in a loop asking for the time: it never
# sleeps, so it would keep the processor 100% busy. Yet other programs still
# run: at each timer tick, the kernel takes the processor away from it.
# Compare with ticker, which sleeps.

.section .text
.global main
main:                           # (Never returns, but let's be tidy.)
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    lbu     s1, 0(a0)           # s1 = the character to print
    bnez    s1, 1f
    li      s1, '.'
1:  call    uptime
    mv      s0, a0              # s0 = when the next character is due
2:  li      t0, 1000
    add     s0, s0, t0
3:  call    uptime
    bltu    a0, s0, 3b          # Not yet: ask again (and again...).
    mv      a0, s1
    call    putc
    j       2b
