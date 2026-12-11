# cp - copy a file.
#
#   cp <from> <to>
#
# Shows read_file, sbrk and write_file. The arguments arrive as ONE string,
# "from to": we find the space between the two names. The kernel takes a
# name as an address and a length, so we don't even need to cut the string:
# "from" is just the first 4 bytes of it.

.section .text
.global main
main:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s0, a0              # s0 = source name

    mv      t0, s0              # Find the space...
1:  lbu     t1, 0(t0)
    beqz    t1, .Lusage         # (No space: only one name.)
    li      t2, ' '
    beq     t1, t2, 2f
    addi    t0, t0, 1
    j       1b
2:  sub     s4, t0, s0          # s4 = the source name's length
3:  addi    t0, t0, 1           # Skip spaces to the second name.
    lbu     t1, 0(t0)
    beq     t1, t2, 3b
    beqz    t1, .Lusage
    mv      s1, t0              # s1 = destination name

    mv      a0, s0              # Size of the source?
    mv      a1, s4
    li      a2, 0
    li      a3, 0
    call    read_file
    bltz    a0, .Lno_file
    mv      s2, a0              # s2 = size
    call    sbrk
    li      t0, -1
    beq     a0, t0, .Lno_memory
    mv      s3, a0              # s3 = buffer
    mv      a0, s0
    mv      a1, s4
    mv      a2, s3
    mv      a3, s2
    call    read_file
    bltz    a0, .Lno_file
    mv      a0, s1              # The destination name runs to the end of
    call    strlen              # the arguments.
    mv      a1, a0
    mv      a0, s1
    mv      a2, s3
    mv      a3, s2
    call    write_file
    bltz    a0, .Lwrite_failed
    mv      a0, s2
    call    print_dec
    la      a0, msg_copied
    call    print
    li      a0, 0
    j       .Ldone

.Lusage:
    la      a0, msg_usage
    j       .Lerror
.Lno_file:
    la      a0, msg_no_file
    j       .Lerror
.Lno_memory:
    la      a0, msg_no_memory
    j       .Lerror
.Lwrite_failed:
    la      a0, msg_write_failed
.Lerror:
    call    print
    li      a0, 1
.Ldone:
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

.section .rodata
msg_usage:        .asciz "Usage: cp <from> <to>\n"
msg_no_file:      .asciz "cp: can't read the source file\n"
msg_no_memory:    .asciz "cp: not enough memory\n"
msg_write_failed: .asciz "cp: can't write the copy (bad name, or disk full?)\n"
msg_copied:       .asciz " bytes copied.\n"
