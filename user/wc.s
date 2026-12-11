# wc - count the lines, words and bytes of a file.
#
#   wc <file>
#
# Shows read_file and sbrk: it asks for the file's size, asks the kernel
# for that much memory, then reads the file into it.

.section .text
.global main
main:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    sd      s5, 8(sp)
    mv      s0, a0              # s0 = file name

    lbu     t0, 0(s0)
    bnez    t0, 1f
    la      a0, msg_usage
    call    print
    li      a0, 1
    j       .Ldone

1:  mv      a0, s0              # The kernel wants the name's length.
    call    strlen
    mv      s5, a0              # s5 = length of the name
    mv      a0, s0              # How big is it? (Buffer size 0: just ask.)
    mv      a1, s5
    li      a2, 0
    li      a3, 0
    call    read_file
    bltz    a0, .Lno_file
    mv      s1, a0              # s1 = size
    call    sbrk                # That many bytes of memory, please.
    li      t0, -1
    beq     a0, t0, .Lno_memory
    mv      s2, a0              # s2 = buffer
    mv      a0, s0
    mv      a1, s5
    mv      a2, s2
    mv      a3, s1
    call    read_file
    bltz    a0, .Lno_file

    # Count. A word starts where a non-space follows a space (or the start).
    li      s3, 0               # s3 = lines
    li      s4, 0               # s4 = words
    li      t3, 1               # t3 = 1 if the previous byte was a space
    mv      t0, s2
    add     t1, s2, s1
2:  bgeu    t0, t1, 5f
    lbu     t2, 0(t0)
    addi    t0, t0, 1
    li      t4, '\n'
    bne     t2, t4, 3f
    addi    s3, s3, 1
3:  li      t4, ' '             # Space, newline, tab... everything up to ' '
    bleu    t2, t4, 4f          # counts as a space.
    beqz    t3, 2b              # Inside a word: nothing new.
    addi    s4, s4, 1           # A word starts.
    li      t3, 0
    j       2b
4:  li      t3, 1
    j       2b

5:  mv      a0, s3
    call    print_dec
    la      a0, msg_lines
    call    print
    mv      a0, s4
    call    print_dec
    la      a0, msg_words
    call    print
    mv      a0, s1
    call    print_dec
    la      a0, msg_bytes
    call    print
    mv      a0, s0
    call    print
    li      a0, '\n'
    call    putc
    li      a0, 0
    j       .Ldone

.Lno_file:
    la      a0, msg_no_file
    call    print
    li      a0, 2
    j       .Ldone
.Lno_memory:
    la      a0, msg_no_memory
    call    print
    li      a0, 3
.Ldone:
    ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    ld      s5, 8(sp)
    addi    sp, sp, 64
    ret

.section .rodata
msg_usage:      .asciz "Usage: wc <file>\n"
msg_no_file:    .asciz "wc: can't read that file\n"
msg_no_memory:  .asciz "wc: not enough memory\n"
msg_lines:      .asciz " lines, "
msg_words:      .asciz " words, "
msg_bytes:      .asciz " bytes: "
