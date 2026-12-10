# upper - read what you type and shout it back IN CAPITALS.
# An empty line quits. Shows the getc system call.

.equ KEY_CR, 13
.equ KEY_LF, 10

.section .text
.global main
main:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    la      a0, msg_intro
    call    print
    li      s0, 0               # s0 = characters on the current line

1:  call    getc
    bltz    a0, 4f              # -1: Ctrl-C.
    li      t0, KEY_CR          # Enter sends CR (13).
    beq     a0, t0, 2f
    li      t0, KEY_LF
    beq     a0, t0, 2f
    li      t0, 'a'             # Lower case letter? Make it upper case:
    blt     a0, t0, 3f          # 'a' is 97 and 'A' is 65, so subtract 32.
    li      t0, 'z'
    bgt     a0, t0, 3f
    addi    a0, a0, -32
3:  call    putc
    addi    s0, s0, 1
    j       1b

2:  li      a0, '\n'
    call    putc
    beqz    s0, 5f              # Empty line: done.
    li      s0, 0
    j       1b

4:  li      a0, 1               # Exit code 1: interrupted.
    j       6f
5:  li      a0, 0
6:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

.section .rodata
msg_intro:  .asciz "Type something and I'll shout it back. An empty line quits.\n"
