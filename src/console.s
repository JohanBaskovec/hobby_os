# =============================================================================
# console.s - the keyboard buffer between the UART interrupt and the shell
# =============================================================================
#
# Characters arrive at unpredictable moments, in the UART interrupt. The
# shell wants to read them one at a time, when it's ready. In between sits a
# RING BUFFER: a fixed array used in a circle.
#
#   input_buf:  [ . . . h e l l o . . . . . . ]
#                       ^tail     ^head
#
#   - The interrupt handler (the "producer") writes at head, then moves head.
#   - The shell (the "consumer") reads at tail, then moves tail.
#   - head == tail means the buffer is empty.
#   - When an index reaches the end, it wraps around to 0. With a size that
#     is a power of two, wrapping is just "AND (size - 1)".
#
# Each index is written by only one side, so they never fight over it.
#
# Ctrl-C (character 3) is special while a program runs in the foreground:
# instead of going into the buffer, it stops that program (see proc_kill).
# In the shell, it's an ordinary key.
#
# Whoever waits for a key SLEEPS (see sleep in proc.s), so the processor can
# run other programs meanwhile. The interrupt handler wakes them up.
# =============================================================================

.include "riscv.inc"

.equ BUF_SIZE, 256              # Must be a power of two.
.equ KEY_CTRL_C, 3

.section .text
.global console_input
.global console_getc
.global console_getc_timeout
.global console_pending
.global console_write

# -----------------------------------------------------------------------------
# console_write: print text on the terminal (and the screen). What writing
# to the console does (file.hob, step 35).
#   a0 = text, a1 = its length
# "\n" becomes "\r\n", as the terminal wants it.
# -----------------------------------------------------------------------------
console_write:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0              # s0 = next character
    mv      s1, a1              # s1 = characters left
1:  beqz    s1, 2f
    lbu     a0, 0(s0)
    li      t0, '\n'
    bne     a0, t0, 3f
    li      a0, '\r'
    call    uart_putc
    li      a0, '\n'
3:  call    uart_putc
    addi    s0, s0, 1
    addi    s1, s1, -1
    j       1b
2:  call    display_flush_soon  # Step 31: show it on the screen too.
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# console_input: store one received character in the buffer.
#   a0 = the character
# Called from the UART interrupt. If the buffer is full, the character is
# dropped (it would take someone typing 255 keys while the shell is busy).
# -----------------------------------------------------------------------------
console_input:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0

    li      t0, KEY_CTRL_C
    bne     s0, t0, 1f
    call    proc_kill_foreground    # Ctrl-C: stop the foreground program,
    beqz    a0, 1f                  # if there is one...
    la      a0, msg_ctrl_c
    call    uart_puts
    j       2f                      # ...and don't store the key.

1:  la      t0, input_head
    ld      t1, 0(t0)           # t1 = head
    la      t2, input_tail
    ld      t2, 0(t2)           # t2 = tail
    addi    t3, t1, 1
    andi    t3, t3, BUF_SIZE - 1    # t3 = next head, wrapped around
    beq     t3, t2, 2f          # Next head would hit tail: full, drop it.
    la      t4, input_buf
    add     t4, t4, t1
    sb      s0, 0(t4)           # input_buf[head] = character
    sd      t3, 0(t0)           # head = next head
    la      a0, input_buf       # Wake up whoever waits for a key.
    call    wakeup

2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# console_getc: wait for a typed character and return it.
#   returns a0 = the character, or -1 if the running process was killed
#   (so that a program waiting for a key doesn't wait forever)
# console_getc_timeout: the same, but give up after a while.
#   a0 = how long to wait, in milliseconds (0 = don't wait, just look;
#        -1 = forever)
#   returns a0 = the character, -1 if killed, or -2 if the time ran out
#
# Beware of the "lost wakeup":
#
#   1. we see the buffer is empty
#   2. a key interrupt arrives right now, fills the buffer, calls wakeup...
#      but we're not sleeping yet, so nobody is woken
#   3. we go to sleep... although a character is waiting!
#
# The fix: turn interrupts off BEFORE checking, and sleep with them off.
# Then nothing can sneak in between the check and the sleep. (While nobody
# can run, the scheduler turns them on for a moment to let interrupts in.)
# -----------------------------------------------------------------------------
# console_pending: -> a0 = 1 if a key is waiting in the buffer, else 0
# (for poll, step 85: with interrupts off, before it sleeps).
console_pending:
    la      t0, input_tail
    ld      t0, 0(t0)
    la      t1, input_head
    ld      t1, 0(t1)
    sub     a0, t0, t1
    snez    a0, a0
    ret

console_getc:
    li      a0, -1              # Wait forever.
console_getc_timeout:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    call    display_flush       # Step 31: the screen shows the output so
                                # far, before we wait. (It keeps a0.)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    li      s1, 0               # s1 = deadline, 0 for none
    li      t0, -1
    beq     a0, t0, 1f
    li      t0, 10000           # 10000 time counts = 1 millisecond.
    mul     a0, a0, t0
    rdtime  t0
    add     s1, a0, t0
1:  li      s0, SSTATUS_SIE
2:  csrc    sstatus, s0         # Interrupts off while we look at the buffer.

    call    proc_killed
    bnez    a0, .Lgetc_killed

    la      t0, input_tail
    ld      t1, 0(t0)           # t1 = tail
    la      t2, input_head
    ld      t2, 0(t2)           # t2 = head
    bne     t1, t2, .Lgetc_take # Not empty: go take a character.

    beqz    s1, 3f              # Empty. Is the time up?
    rdtime  t0
    bgeu    t0, s1, .Lgetc_timeout
3:  la      a0, input_buf       # Sleep until console_input wakes us (or
    mv      a1, s1              # until the deadline), then look again.
    call    sleep_until
    j       2b

.Lgetc_take:
    la      t3, input_buf
    add     t3, t3, t1
    lbu     a0, 0(t3)           # a0 = input_buf[tail]
    addi    t1, t1, 1
    andi    t1, t1, BUF_SIZE - 1
    sd      t1, 0(t0)           # tail = tail + 1, wrapped around
    j       4f
.Lgetc_timeout:
    li      a0, -2
    j       4f
.Lgetc_killed:
    li      a0, -1              # Killed: give up waiting.
4:  csrs    sstatus, s0         # Interrupts back on.
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

.section .rodata
msg_ctrl_c: .asciz "^C\r\n"

.section .bss
.balign 8
input_head: .dword 0            # Next free slot (written by the interrupt)
input_tail: .dword 0            # Next character to read (written by the shell)
input_buf:  .space BUF_SIZE
