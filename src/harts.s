# =============================================================================
# harts.s - the other processor cores ("harts"), spinlocks (step 47), and
# the kernel's big lock (step 48)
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
# kernel's page table, stvec, its timer. And tp, the address of its record
# (hart.inc): how the code knows which hart runs it. Then it runs its
# SCHEDULER (proc.s), as the boot hart does: every hart runs programs.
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
#
# THE BIG KERNEL LOCK (step 48). The kernel was written for one hart: its
# process table, its files, its disk driver, its network all assume that
# nobody else touches them meanwhile. Rather than a lock for each, there is
# ONE, for the whole kernel: a hart holds it whenever it runs kernel code.
# It takes it when it comes from user mode (trap.s), and gives it back when
# it returns there, or when it has nothing to run (proc.s). Programs run in
# parallel, on every hart; the kernel, one hart at a time, as before.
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
.global harts_nudge
.global hart_wait
.global kernel_lock
.global kernel_unlock
.global spin_lock
.global spin_unlock
.global cmd_race
.global harts
.global idle_harts
.global nudged_harts

# -----------------------------------------------------------------------------
# harts_boot: make the running hart the boot hart: its record, in tp. From
# now on, it runs kernel code: it holds the kernel lock.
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
    rdtime  t0
    sd      t0, H_START(tp)
    sd      t0, H_UP(tp)
    li      t0, SIE_SSIE        # Another hart's nudge wakes it up (wfi).
    csrs    sie, t0
    la      t0, big_lock
    li      t1, 1
    sd      t1, 0(t0)           # The kernel lock: ours, nobody else runs.
    ret

# -----------------------------------------------------------------------------
# harts_start: give the boot hart a scheduler, start every other hart the
# board has, and wait until they are there. Prints how many harts there are.
# -----------------------------------------------------------------------------
harts_start:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)

    # The boot hart's scheduler: its own stack, and a context to switch to
    # (proc.s, schedule), as if it had called context_switch from the top of
    # hart_scheduler. The code running now is process 0's, on the boot stack.
    call    page_alloc
    beqz    a0, .Lno_memory
    li      t0, PAGE_SIZE
    add     a0, a0, t0
    sd      a0, H_STACK(tp)
    sd      a0, HC_SP(tp)
    la      t0, hart_scheduler
    sd      t0, HC_RA(tp)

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
    li      t0, START_WAIT      # more, 1 s at most. (They wait for the
    add     s2, s2, t0          # kernel lock then: we hold it.)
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

5:  la      a0, msg_harts       # "Harts: 4, each runs programs"
    call    uart_puts
    call    harts_count
    mv      s0, a0
    call    print_dec
    la      a0, msg_harts_one
    li      t0, 1
    beq     s0, t0, 6f
    la      a0, msg_harts_each
6:  call    uart_puts

    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

.Lno_memory:
    la      a0, msg_no_memory
    j       panic

# harts_count: a0 = the harts that run (the boot one and the started ones).
harts_count:
    li      a0, 0
    la      t0, harts
    li      t1, MAX_HARTS * HART_SIZE
    add     t1, t0, t1
1:  ld      t2, H_STATE(t0)
    li      t3, HART_STARTED
    bltu    t2, t3, 2f
    addi    a0, a0, 1
2:  addi    t0, t0, HART_SIZE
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
    la      t0, trap_entry      # the trap handler,
    csrw    stvec, t0
    csrw    sscratch, zero
    li      t0, SSTATUS_SUM
    csrs    sstatus, t0
    li      t0, SSTATUS_FS_INITIAL  # the floating-point unit (step 72),
    csrs    sstatus, t0
    li      t0, SIE_SSIE        # another hart's nudge,
    csrw    sie, t0
    call    timer_init          # and our own timer, for our programs' turns.
    rdtime  t0
    sd      t0, H_START(tp)
    sd      t0, H_UP(tp)
    fence   rw, rw
    li      t0, HART_STARTED    # We're here.
    sd      t0, H_STATE(tp)
    call    kernel_lock         # Then, like any hart that runs the kernel:
    j       hart_scheduler      # the lock, and the scheduler (proc.s).

# -----------------------------------------------------------------------------
# kernel_lock: take the big kernel lock, waiting as long as another hart
# holds it. Interrupts must be off: an interrupt handler runs kernel code,
# and needs the lock that we don't have yet.
#
# While it waits, a hart still does one thing: a job harts_run gave it.
# The hart that gave it holds the lock and waits for the job to be done.
# kernel_unlock: give it back.
# -----------------------------------------------------------------------------
kernel_lock:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    la      t0, big_lock
    li      t1, 1
    amoswap.d.aq t1, t1, (t0)   # Free? Then it's ours at once.
    beqz    t1, 3f
    rdtime  s0                  # Taken: we wait. From when?
1:  call    hart_job            # A job from the holder?
    la      t0, big_lock
    ld      t1, 0(t0)           # Wait until it looks free...
    bnez    t1, 1b
    li      t1, 1
    amoswap.d.aq t1, t1, (t0)   # ...and try again.
    bnez    t1, 1b
    rdtime  t0                  # Ours. Count the time we waited.
    sub     t0, t0, s0
    ld      t1, H_WAITED(tp)
    add     t1, t1, t0
    sd      t1, H_WAITED(tp)
3:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

kernel_unlock:
    la      t0, big_lock
    amoswap.d.rl zero, zero, (t0)
    ret

# -----------------------------------------------------------------------------
# hart_wait: wait for something to do, with wfi: a hart with no process to
# run, without the kernel lock (proc.s). Returns when an interrupt is
# pending (its timer's tick, another hart's nudge: a process may be ready),
# or after running a job.
#
# wfi ends when an interrupt is pending, even with the master switch off:
# then no trap, we just go on. The caller cleared the old nudges BEFORE it
# said it's idle (proc.s): a nudge that came since then is pending, and wfi
# doesn't wait. (Clearing it here would lose it, and the hart would sleep
# until its next tick: step 49 measured it.)
# -----------------------------------------------------------------------------
hart_wait:
    ld      t0, H_JOB(tp)
    bnez    t0, hart_job
    wfi
    ret

# hart_job: run this hart's job, if it has one.
hart_job:
    ld      t0, H_JOB(tp)
    beqz    t0, 1f
    addi    sp, sp, -16
    sd      ra, 8(sp)
    fence   r, r                # The job, then its argument (harts_run).
    ld      a0, H_ARG(tp)
    jalr    t0                  # Run it.
    ld      t0, H_JOBS(tp)
    addi    t0, t0, 1
    sd      t0, H_JOBS(tp)
    fence   rw, rw              # Everything it wrote, before saying "done".
    sd      zero, H_JOB(tp)
    ld      ra, 8(sp)
    addi    sp, sp, 16
1:  ret

# -----------------------------------------------------------------------------
# harts_nudge: wake an idle hart up (an IPI: a software interrupt), so
# that it looks for a process to run. Called with the kernel lock, when a
# process gets ready (proc.s). Changes no register but t0 and t1: wakeup's
# callers don't expect more.
#
# ONE hart: a process needs only one. Until step 49, every idle hart woke
# up; they all ran for the lock, one found the process, the others spun,
# then went back to sleep: a "thundering herd". We wake an idle hart that
# wasn't nudged yet: if another process gets ready before it has the
# lock, the next nudge wakes another hart. (It stays in idle_harts: until
# it has the lock, it can still do a job, see harts_run.)
# -----------------------------------------------------------------------------
harts_nudge:
    la      t1, idle_harts
    ld      t0, 0(t1)
    beqz    t0, 1f              # Nobody idle: nobody to wake.
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      a0, 32(sp)
    sd      a1, 24(sp)
    sd      a6, 16(sp)
    sd      a7, 8(sp)
    la      t1, nudged_harts
    ld      a1, 0(t1)
    not     a0, a1
    and     t0, t0, a0          # The idle harts not nudged yet.
    beqz    t0, 2f              # (All of them are: they'll look.)
    neg     a0, t0              # x & -x: its lowest bit set. (-x = ~x + 1:
    and     a0, a0, t0          # the bits below the lowest 1 stay 0, it
    or      a1, a1, a0          # stays 1, those above flip.) Nudged.
    sd      a1, 0(t1)
    li      a1, 0               # a0 = the mask: bit N = hart N.
    call    sbi_send_ipi
2:  ld      ra, 40(sp)
    ld      a0, 32(sp)
    ld      a1, 24(sp)
    ld      a6, 16(sp)
    ld      a7, 8(sp)
    addi    sp, sp, 48
1:  ret

# -----------------------------------------------------------------------------
# harts_run: run a function on this hart and on every idle one, at once.
# Returns when they have all finished. Called with the kernel lock: the
# idle harts wait for it, and do the job meanwhile (kernel_lock, hart_wait).
#   a0 = the function (it receives a0 = the argument), a1 = the argument
# -----------------------------------------------------------------------------
harts_run:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1

    la      t0, idle_harts
    ld      a0, 0(t0)           # a0 = the mask of harts to nudge
    la      t0, harts
    li      t1, 0               # t1 = the hart id
1:  srl     t2, a0, t1
    andi    t2, t2, 1
    beqz    t2, 2f
    sd      s1, H_ARG(t0)       # Its argument first, then the job: a hart
    fence   w, w                # that sees the job sees the argument too.
    sd      s0, H_JOB(t0)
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

# harts_free: a0 = the harts harts_run would use: this one and the idle ones.
harts_free:
    la      t0, idle_harts
    ld      t0, 0(t0)
    li      a0, 1
1:  beqz    t0, 2f
    andi    t1, t0, 1
    add     a0, a0, t1
    srli    t0, t0, 1
    j       1b
2:  ret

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
# harts_list: the shell's "harts": every hart, and what it runs. (With the
# kernel lock: the others can't switch meanwhile.)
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
    li      t1, HART_STARTED
    bltu    t0, t1, 4f          # Absent, or didn't start.
    la      a0, msg_hart
    call    uart_puts
    ld      a0, H_ID(s0)
    call    print_dec
    la      a0, msg_colon
    call    uart_puts
    ld      a0, H_PROC(s0)
    beqz    a0, 2f
    call    proc_print_slot     # "spin (pid 3)"
    j       3f
2:  la      a0, msg_idle
    call    uart_puts
3:  bne     s0, tp, 5f          # The one running this.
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
# With a single hart, nothing is lost in any way. (The harts that run
# programs meanwhile don't take part: only this one and the idle ones.)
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
1:  call    harts_free
    mv      s1, a0              # s1 = the harts
    call    print_dec
    la      a0, msg_race_1      # "4 harts, each adds 1 to a counter 100000
    li      t0, 1               # times: it should reach 400000."
    bne     s1, t0, 3f
    la      a0, msg_race_1_one  # (Or "1 hart adds 1 to...")
3:  call    uart_puts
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
msg_harts_one:      .asciz "\r\n"
msg_harts_each:     .asciz ", each runs programs\r\n"
msg_no_memory:      .asciz "no memory for the boot hart's scheduler"
msg_hart:           .asciz "hart "
msg_colon:          .asciz ": "
msg_idle:           .asciz "idle"
msg_here:           .asciz " (this one)"
msg_race_1:         .asciz " harts, each adds 1 to a counter "
msg_race_1_one:     .asciz " hart adds 1 to a counter "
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
big_lock:       .dword 0        # The kernel lock: 1 = a hart runs the kernel
idle_harts:     .dword 0        # Bit N = hart N has nothing to run (proc.s)
nudged_harts:   .dword 0        # ...and it was nudged already (step 49)
