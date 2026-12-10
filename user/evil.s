# evil - a badly behaved program, to see the kernel protect itself.
#
#   evil 1   ask the kernel to print kernel memory: the kernel refuses
#   evil 2   read kernel memory directly: the CPU stops it, the kernel kills it
#   evil 3   run a privileged instruction: same
#   evil 4   jump into the kernel's code: same
#
# In every case the shell carries on afterwards. Before this step, any of
# these would have been a kernel panic (or worse: no error at all).

.equ KERNEL, 0x80200000         # The kernel's first instruction

.section .text
.global main
main:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    lbu     t0, 0(a0)           # The first character of the arguments.
    li      t1, '1'
    beq     t0, t1, .Lsyscall
    li      t1, '2'
    beq     t0, t1, .Lread
    li      t1, '3'
    beq     t0, t1, .Lprivileged
    li      t1, '4'
    beq     t0, t1, .Ljump
    la      a0, msg_usage
    call    print
    li      a0, 1
    j       .Ldone

.Lsyscall:
    la      a0, msg_syscall
    call    print
    li      a0, KERNEL          # write(kernel memory, 16 bytes)
    li      a1, 16
    call    write
    bgez    a0, 1f
    la      a0, msg_refused
    call    print
    li      a0, 0
    j       .Ldone
1:  la      a0, msg_oops
    call    print
    li      a0, 0
    j       .Ldone

.Lread:
    la      a0, msg_read
    call    print
    li      t0, KERNEL
    ld      t1, 0(t0)           # Page fault: the page has no U bit.
    la      a0, msg_oops
    call    print
    li      a0, 0
    j       .Ldone

.Lprivileged:
    la      a0, msg_privileged
    call    print
    csrr    t0, sstatus         # Illegal instruction in user mode.
    la      a0, msg_oops
    call    print
    li      a0, 0
    j       .Ldone

.Ljump:
    la      a0, msg_jump
    call    print
    li      t0, KERNEL
    jalr    t0                  # Instruction page fault.
    la      a0, msg_oops
    call    print
    li      a0, 0

.Ldone:
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

.section .rodata
msg_usage:      .asciz "Usage: evil <1|2|3|4>\n  1 = ask the kernel to print its memory\n  2 = read kernel memory\n  3 = run a privileged instruction\n  4 = jump into the kernel\n"
msg_syscall:    .asciz "Asking the kernel to print 16 bytes at 0x80200000...\n"
msg_refused:    .asciz "The kernel refused: that memory isn't mine.\n"
msg_read:       .asciz "Reading the kernel's memory at 0x80200000...\n"
msg_privileged: .asciz "Running a supervisor-only instruction (csrr sstatus)...\n"
msg_jump:       .asciz "Jumping into the kernel's code at 0x80200000...\n"
msg_oops:       .asciz "It worked?! That should never happen.\n"
