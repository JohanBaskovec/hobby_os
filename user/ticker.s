# ticker - count to 10, one number per second, then stop.
#
#   ticker         prints "tick 1", "tick 2"...
#   ticker A       prints "A 1", "A 2"...
#
# Between numbers it SLEEPS: it asks the kernel to wake it up in a second,
# and uses no processor time meanwhile. Try "ticker A &" then "ticker B &".

.section .text
.global main
main:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0              # s0 = the word to print
    lbu     t0, 0(s0)
    bnez    t0, 1f
    la      s0, default_word
1:  li      s1, 1               # s1 = the count
2:  mv      a0, s0
    call    print
    li      a0, ' '
    call    putc
    mv      a0, s1
    call    print_dec
    li      a0, '\n'
    call    putc
    li      t0, 10
    beq     s1, t0, 3f
    li      a0, 1000            # Sleep 1 second.
    call    sleep
    addi    s1, s1, 1
    j       2b
3:  li      a0, 0
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

.section .rodata
default_word: .asciz "tick"
