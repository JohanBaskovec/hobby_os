# hello - the first hobby_os program.
#
#   hello              say hello
#   hello some words   also show the arguments

.section .text
.global main
main:                           # a0 = arguments
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0

    la      a0, msg_hello
    call    print
    lbu     t0, 0(s0)           # Any arguments?
    beqz    t0, 1f
    la      a0, msg_args
    call    print
    mv      a0, s0
    call    print
    la      a0, msg_end
    call    print

1:  li      a0, 0               # Exit code 0: success.
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

.section .rodata
msg_hello:  .asciz "Hello from user mode!\n"
msg_args:   .asciz "You said: \""
msg_end:    .asciz "\"\n"
