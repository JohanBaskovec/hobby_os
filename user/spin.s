# spin - print a dot every second, forever. Stop it with Ctrl-C.
#
# Between dots it spins in a loop asking for the time: it never waits, so it
# keeps the processor 100% busy. Ctrl-C still works: the key press is an
# interrupt, which takes the processor away from the program whatever it's
# doing.

.section .text
.global main
main:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    la      a0, msg_intro
    call    print
    call    uptime
    mv      s0, a0              # s0 = when the next dot is due
1:  li      t0, 1000
    add     s0, s0, t0
2:  call    uptime
    bltu    a0, s0, 2b          # Not yet: ask again (and again...).
    li      a0, '.'
    call    putc
    j       1b

.section .rodata
msg_intro:  .asciz "One dot per second. Press Ctrl-C to stop me.\n"
