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
# Ctrl-C (character 3) is special while a program runs: instead of going
# into the buffer, it sets kill_requested, and the trap handler stops the
# program (see trap.s). In the shell, it's an ordinary key.
# =============================================================================

.include "riscv.inc"

.equ BUF_SIZE, 256              # Must be a power of two.
.equ KEY_CTRL_C, 3

.section .text
.global console_input
.global console_getc

# -----------------------------------------------------------------------------
# console_input: store one received character in the buffer.
#   a0 = the character
# Called from the UART interrupt. If the buffer is full, the character is
# dropped (it would take someone typing 255 keys while the shell is busy).
# -----------------------------------------------------------------------------
console_input:
    li      t0, KEY_CTRL_C
    bne     a0, t0, 2f
    la      t0, proc_running
    ld      t0, 0(t0)
    beqz    t0, 2f
    la      t0, kill_requested  # Ctrl-C while a program runs.
    li      t1, 1
    sd      t1, 0(t0)
    ret

2:  la      t0, input_head
    ld      t1, 0(t0)           # t1 = head
    la      t2, input_tail
    ld      t2, 0(t2)           # t2 = tail
    addi    t3, t1, 1
    andi    t3, t3, BUF_SIZE - 1    # t3 = next head, wrapped around
    beq     t3, t2, 1f          # Next head would hit tail: full, drop it.

    la      t4, input_buf
    add     t4, t4, t1
    sb      a0, 0(t4)           # input_buf[head] = character
    sd      t3, 0(t0)           # head = next head
1:  ret

# -----------------------------------------------------------------------------
# console_getc: wait for a typed character and return it.
#   returns a0 = the character, or -1 if Ctrl-C asked to stop the running
#   program (so that a program waiting for a key doesn't wait forever)
#
# If the buffer is empty, we sleep with wfi until an interrupt arrives. There
# is a trap here, called a "lost wakeup":
#
#   1. we see the buffer is empty
#   2. a key interrupt arrives right now and fills the buffer
#   3. we execute wfi and sleep... although a character is waiting!
#
# The fix: turn interrupts off (master switch) BEFORE checking. Then nothing
# can sneak in between the check and the wfi. And wfi still wakes up when an
# interrupt is pending, even with the master switch off. Once awake we turn
# interrupts back on, the pending interrupt is handled immediately, and we
# check again.
# -----------------------------------------------------------------------------
console_getc:
    li      t5, SSTATUS_SIE
1:  csrc    sstatus, t5         # Interrupts off while we look at the buffer.

    la      t0, kill_requested
    ld      t0, 0(t0)
    bnez    t0, 3f

    la      t0, input_tail
    ld      t1, 0(t0)           # t1 = tail
    la      t2, input_head
    ld      t2, 0(t2)           # t2 = head
    bne     t1, t2, 2f          # Not empty: go take a character.

    wfi                         # Empty: sleep until an interrupt is pending.
    csrs    sstatus, t5         # Interrupts on: the trap handler runs now.
    j       1b                  # Then look again.

2:  la      t3, input_buf
    add     t3, t3, t1
    lbu     a0, 0(t3)           # a0 = input_buf[tail]
    addi    t1, t1, 1
    andi    t1, t1, BUF_SIZE - 1
    sd      t1, 0(t0)           # tail = tail + 1, wrapped around
    csrs    sstatus, t5         # Interrupts back on.
    ret

3:  li      a0, -1              # Ctrl-C: give up waiting.
    csrs    sstatus, t5
    ret

.section .bss
.balign 8
input_head: .dword 0            # Next free slot (written by the interrupt)
input_tail: .dword 0            # Next character to read (written by the shell)
input_buf:  .space BUF_SIZE
