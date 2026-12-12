# =============================================================================
# harts.s - the other processor cores ("harts"), and spinlocks (step 47)
# =============================================================================
#
# QEMU's board can have several harts (-smp 4: four). OpenSBI starts the
# kernel on ONE of them, the boot hart, and keeps the others stopped. Each
# of them waits until the kernel asks the firmware to start it (SBI's HSM
# extension, "hart state management"), at an address of its choice.
#
# A hart that starts has nothing but its registers: no stack, virtual memory
# off, no trap handler. hart_entry gives it all that: its own stack (two
# harts can't share one: each pushes and pops at its own pace), the
# kernel's page table, stvec. And tp, the address of its record (hart.inc):
# how the code knows which hart runs it.
#
# Then it PARKS: it waits, with wfi, for a job. Another hart gives it one by
# writing it in its record and sending it a software interrupt (an IPI,
# "inter-processor interrupt"), through the firmware too. For now, that's
# all the other harts do: run a job now and then. Programs and the kernel
# still run on the boot hart alone (steps 48-49 change that).
#
# SPINLOCKS. When two harts change the same variable at the same time, the
# result can be wrong. "counter = counter + 1" is three instructions, ld,
# addi, sd: two harts can both load 5, both add 1, both store 6. One of the
# two additions is lost. The shell's "race" command shows it.
#
# A lock lets only one hart at a time into the code that changes the
# variable (a "critical section"). Its heart is an ATOMIC instruction, from
# RISC-V's A extension: amoswap.d t1, t0, (a0) writes t0 into memory and
# gives back what was there, in ONE step that no other hart can cut in two.
# If what was there was 0, the lock was free and it's ours (we wrote 1). If
# it was 1, someone holds it: try again ("spin"). The single-hart kernel
# could do without: turning interrupts off was enough to be alone. Not any
# more: interrupts are per hart, the other harts keep running.
# =============================================================================

.include "riscv.inc"
.include "hart.inc"

.equ SATP_SV39,     8 << 60     # (As in vm.s.)
.equ PAGE_SIZE,     4096
.equ HSM_STOPPED,   1           # sbi_hart_status: a stopped hart
.equ START_WAIT,    10000000    # Wait at most 1 s for the harts to start.
.equ RACE_COUNT,    100000      # race: additions per hart, by default

.section .text
.global harts_boot
.global harts_start
.global harts_run
.global harts_list
.global spin_lock
.global spin_unlock
.global cmd_race
.global harts

# -----------------------------------------------------------------------------
# harts_boot: make the running hart the boot hart: its record, in tp.
#   a0 = its id
# -----------------------------------------------------------------------------
harts_boot:
    li      t0, HART_SIZE
    mul     t0, a0, t0
    la      tp, harts
    add     tp, tp, t0
    sd      a0, H_ID(tp)
    li      t0, HART_BOOT
    sd      t0, H_STATE(tp)
    ret

# -----------------------------------------------------------------------------
# harts_start: start every other hart the board has, and wait until they are
# parked. Prints how many harts there are.
# -----------------------------------------------------------------------------
harts_start:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)

    li      s0, 0               # s0 = the hart id
    la      s1, harts           # s1 = its record
1:  ld      t0, H_ID(tp)
    beq     s0, t0, 2f          # Ourselves: already running.
    mv      a0, s0
    call    sbi_hart_status
    bnez    a0, 2f              # No such hart.
    li      t0, HSM_STOPPED
    bne     a1, t0, 2f
    call    page_alloc          # Its stack.
    beqz    a0, 2f
    li      t0, PAGE_SIZE
    add     a0, a0, t0
    sd      a0, H_STACK(s1)
    sd      s0, H_ID(s1)
    li      t0, HART_STARTING
    sd      t0, H_STATE(s1)
    fence   rw, rw              # All that written before it starts.
    mv      a0, s0
    la      a1, hart_entry
    mv      a2, s1              # opaque: its record, for tp.
    call    sbi_hart_start
    beqz    a0, 2f
    sd      zero, H_STATE(s1)   # Refused: forget it.
    ld      a0, H_STACK(s1)
    li      t0, PAGE_SIZE
    sub     a0, a0, t0
    call    page_free
2:  addi    s0, s0, 1
    addi    s1, s1, HART_SIZE
    li      t0, MAX_HARTS
    blt     s0, t0, 1b

    rdtime  s2                  # Wait until none of them is STARTING any
    li      t0, START_WAIT      # more, 1 s at most.
    add     s2, s2, t0
3:  rdtime  t0
    bgeu    t0, s2, 5f
    la      t0, harts
    li      t1, MAX_HARTS * HART_SIZE
    add     t1, t0, t1
4:  ld      t2, H_STATE(t0)
    li      t3, HART_STARTING
    beq     t2, t3, 3b
    addi    t0, t0, HART_SIZE
    bltu    t0, t1, 4b

5:  la      a0, msg_harts       # "Harts: 4 (3 parked, waiting for work)"
    call    uart_puts
    call    harts_count
    mv      s0, a1
    call    print_dec
    beqz    s0, 6f
    la      a0, msg_harts_open
    call    uart_puts
    mv      a0, s0
    call    print_dec
    la      a0, msg_harts_parked
    call    uart_puts
6:  la      a0, msg_newline
    call    uart_puts

    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

# harts_count: a0 = the harts that run (booted or parked), a1 = the parked
# ones.
harts_count:
    li      a0, 0
    li      a1, 0
    la      t0, harts
    li      t1, MAX_HARTS * HART_SIZE
    add     t1, t0, t1
1:  ld      t2, H_STATE(t0)
    li      t3, HART_PARKED
    bne     t2, t3, 2f
    addi    a1, a1, 1
    addi    a0, a0, 1
2:  li      t3, HART_BOOT
    bne     t2, t3, 3f
    addi    a0, a0, 1
3:  addi    t0, t0, HART_SIZE
    bltu    t0, t1, 1b
    ret

# -----------------------------------------------------------------------------
# hart_entry: where another hart starts, sent by the firmware.
#   a0 = its id, a1 = its record (the "opaque" of sbi_hart_start)
# Virtual memory is off: we run at a physical address, which is where the
# kernel is mapped too (the kernel's page table maps RAM to itself), so
# turning it on changes nothing for the next instruction.
# -----------------------------------------------------------------------------
.balign 4
hart_entry:
    mv      tp, a1              # Who we are,
    ld      sp, H_STACK(tp)     # our stack,
    la      t0, kernel_pagetable    # the kernel's page table,
    ld      t0, 0(t0)
    srli    t0, t0, 12
    li      t1, SATP_SV39
    or      t0, t0, t1
    csrw    satp, t0
    sfence.vma zero, zero
    la      t0, trap_entry      # the trap handler (a bug in a job: a panic),
    csrw    stvec, t0
    csrw    sscratch, zero
    li      t0, SSTATUS_SUM
    csrs    sstatus, t0
    li      t0, SIE_SSIE        # and only one kind of interrupt: another
    csrw    sie, t0             # hart's nudge. (SIE, the master switch, is
                                # off: it only ends a wfi, see below.)
    fence   rw, rw
    li      t0, HART_PARKED     # We're here.
    sd      t0, H_STATE(tp)

    # Parked: wait for a job. wfi ends when an interrupt is pending, even
    # with the master switch off: then no trap, we just go on. We clear the
    # pending bit BEFORE looking at the job: a nudge that comes after that
    # stays pending, and the next wfi doesn't wait.
park:
    li      t0, SIP_SSIP
    csrc    sip, t0
    ld      t0, H_JOB(tp)
    bnez    t0, 1f
    wfi
    j       park
1:  fence   r, r                # The job, then its argument (see harts_run).
    ld      a0, H_ARG(tp)
    jalr    t0                  # Run it.
    ld      t0, H_JOBS(tp)
    addi    t0, t0, 1
    sd      t0, H_JOBS(tp)
    fence   rw, rw              # Everything it wrote, before saying "done".
    sd      zero, H_JOB(tp)
    j       park

# -----------------------------------------------------------------------------
# harts_run: run a function on every hart at once: the parked ones and this
# one. Returns when they have all finished.
#   a0 = the function (it receives a0 = the argument), a1 = the argument
# -----------------------------------------------------------------------------
harts_run:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1

    li      a0, 0               # a0 = the mask of harts to nudge
    la      t0, harts
    li      t1, 0               # t1 = the hart id
1:  ld      t2, H_STATE(t0)
    li      t3, HART_PARKED
    bne     t2, t3, 2f
    sd      s1, H_ARG(t0)       # Its argument first, then the job: a hart
    fence   w, w                # that sees the job sees the argument too.
    sd      s0, H_JOB(t0)
    li      t2, 1
    sll     t2, t2, t1
    or      a0, a0, t2
2:  addi    t0, t0, HART_SIZE
    addi    t1, t1, 1
    li      t2, MAX_HARTS
    blt     t1, t2, 1b
    fence   rw, rw
    li      a1, 0               # Mask bit 0 = hart 0.
    beqz    a0, 3f
    call    sbi_send_ipi

3:  mv      a0, s1              # Our share.
    jalr    s0

    la      t0, harts           # Wait for the others.
    li      t1, MAX_HARTS * HART_SIZE
    add     t1, t0, t1
4:  ld      t2, H_JOB(t0)
    bnez    t2, 4b
    addi    t0, t0, HART_SIZE
    bltu    t0, t1, 4b
    fence   rw, rw              # (And see what they wrote.)

    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# spin_lock: take a lock, waiting as long as another hart holds it.
#   a0 = the lock: a dword, 0 = free, 1 = taken
# spin_unlock: give it back.
#
# .aq ("acquire") on the swap: nothing we do inside can be seen by the
# other harts as happening before we have the lock. .rl ("release") on the
# unlock: everything we did inside is seen before the lock is free.
# Without them, the processor and the memory may reorder loads and stores
# (RISC-V allows it, for speed) and the next holder could see old values.
#
# While it waits, it only READS the lock, until it looks free: a read can
# be shared by the harts' caches, a swap always needs the memory to itself.
# -----------------------------------------------------------------------------
spin_lock:
    li      t0, 1
1:  amoswap.d.aq t1, t0, (a0)   # Take it, and see if it was free.
    beqz    t1, 3f
2:  ld      t1, 0(a0)           # It wasn't: wait until it looks free, then
    bnez    t1, 2b              # try again.
    j       1b
3:  ret

spin_unlock:
    amoswap.d.rl zero, zero, (a0)
    ret

# -----------------------------------------------------------------------------
# harts_list: the shell's "harts": every hart, and what it does.
# -----------------------------------------------------------------------------
harts_list:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      s0, harts
    li      t0, MAX_HARTS * HART_SIZE
    add     s1, s0, t0
1:  ld      t0, H_STATE(s0)
    beqz    t0, 4f
    la      a0, msg_hart
    call    uart_puts
    ld      a0, H_ID(s0)
    call    print_dec
    ld      t0, H_STATE(s0)
    la      a0, msg_state_boot
    li      t1, HART_BOOT
    beq     t0, t1, 2f
    la      a0, msg_state_starting
    li      t1, HART_STARTING
    beq     t0, t1, 2f
    la      a0, msg_state_parked
2:  call    uart_puts
    ld      t0, H_STATE(s0)
    li      t1, HART_PARKED
    bne     t0, t1, 3f
    ld      a0, H_JOBS(s0)
    call    print_dec
    la      a0, msg_jobs
    call    uart_puts
3:  ld      t0, H_ID(s0)        # The one running this.
    ld      t1, H_ID(tp)
    bne     t0, t1, 5f
    la      a0, msg_here
    call    uart_puts
5:  la      a0, msg_newline
    call    uart_puts
4:  addi    s0, s0, HART_SIZE
    bltu    s0, s1, 1b
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# cmd_race: the shell's "race [count]". Every hart adds 1 to the same
# counter, count times (100000 if not given), in three ways:
#   - plainly: ld, addi, sd. Additions get lost;
#   - inside a spinlock: none are lost;
#   - with amoadd.d, which adds in one atomic step: none either.
# With a single hart, nothing is lost in any way.
#   a0 = the arguments
# -----------------------------------------------------------------------------
cmd_race:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)

    li      s0, RACE_COUNT      # s0 = the additions per hart
    lbu     t0, 0(a0)
    beqz    t0, 1f
    call    parse_dec
    bnez    a1, .Lrace_usage
    beqz    a0, .Lrace_usage
    mv      s0, a0
1:  call    harts_count
    mv      s1, a0              # s1 = the harts
    call    print_dec
    la      a0, msg_race_1      # "4 harts, each adds 1 to a counter 100000
    call    uart_puts           # times: it should reach 400000."
    mv      a0, s0
    call    print_dec
    la      a0, msg_race_2
    call    uart_puts
    mul     s1, s1, s0          # s1 = the expected total
    mv      a0, s1
    call    print_dec
    la      a0, msg_race_3
    call    uart_puts

    la      a0, msg_race_plain
    la      a1, race_plain
    call    race_one
    la      a0, msg_race_lock
    la      a1, race_locked
    call    race_one
    la      a0, msg_race_amo
    la      a1, race_atomic
    call    race_one
    j       2f

.Lrace_usage:
    la      a0, msg_race_usage
    call    uart_puts
2:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

# race_one: one of the three ways. a0 = its title, a1 = its function.
# (s0 = the additions per hart, s1 = the expected total: cmd_race's.)
race_one:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s2, a1
    call    uart_puts
    la      t0, race_counter
    sd      zero, 0(t0)
    rdtime  s3
    mv      a0, s2
    mv      a1, s0
    call    harts_run
    rdtime  t0
    sub     s3, t0, s3          # s3 = how long it took (time counts)
    la      t0, race_counter
    ld      s2, 0(t0)           # s2 = the counter
    mv      a0, s2
    call    print_dec
    beq     s2, s1, 1f
    la      a0, msg_race_lost   # " (123 lost)"
    call    uart_puts
    sub     a0, s1, s2
    call    print_dec
    la      a0, msg_race_lost_2
    call    uart_puts
1:  la      a0, msg_race_comma
    call    uart_puts
    li      t0, 10000           # 10000 counts = 1 ms
    divu    a0, s3, t0
    call    print_dec
    la      a0, msg_race_ms
    call    uart_puts
    ld      ra, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 32
    ret

# The three ways. a0 = how many additions.
race_plain:
    la      t0, race_counter
1:  ld      t1, 0(t0)           # Another hart can come in between these
    addi    t1, t1, 1           # three...
    sd      t1, 0(t0)
    addi    a0, a0, -1
    bnez    a0, 1b
    ret

race_locked:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
1:  la      a0, race_lock
    call    spin_lock
    la      t0, race_counter    # ...but not here: the others wait.
    ld      t1, 0(t0)
    addi    t1, t1, 1
    sd      t1, 0(t0)
    la      a0, race_lock
    call    spin_unlock
    addi    s0, s0, -1
    bnez    s0, 1b
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

race_atomic:
    la      t0, race_counter
    li      t1, 1
1:  amoadd.d zero, t1, (t0)     # Load, add, store: one step.
    addi    a0, a0, -1
    bnez    a0, 1b
    ret

.section .rodata
msg_harts:          .asciz "Harts: "
msg_harts_open:     .asciz " ("
msg_harts_parked:   .asciz " parked, waiting for work)"
msg_hart:           .asciz "hart "
msg_state_boot:     .asciz ": booted, runs the kernel"
msg_state_starting: .asciz ": didn't start"
msg_state_parked:   .asciz ": parked, "
msg_jobs:           .asciz " jobs done"
msg_here:           .asciz " (this one)"
msg_race_1:         .asciz " harts, each adds 1 to a counter "
msg_race_2:         .asciz " times: it should reach "
msg_race_3:         .asciz ".\r\n"
msg_race_plain:     .asciz "  without a lock:   "
msg_race_lock:      .asciz "  with a spinlock:  "
msg_race_amo:       .asciz "  with amoadd.d:    "
msg_race_lost:      .asciz " ("
msg_race_lost_2:    .asciz " lost)"
msg_race_comma:     .asciz ", "
msg_race_ms:        .asciz " ms\r\n"
msg_race_usage:     .asciz "Usage: race [count]\r\n"
msg_newline:        .asciz "\r\n"

.section .bss
.balign 8
harts:          .space MAX_HARTS * HART_SIZE
race_counter:   .dword 0
race_lock:      .dword 0
