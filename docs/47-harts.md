# Step 47: waking the other harts

**Goal:** use more than one processor core. QEMU's board can have up to 8
(`-smp 4`: four, which `make run` now asks for). RISC-V calls them
**harts**, for "hardware threads". Until now, the firmware started the
kernel on one of them and kept the others stopped. Now the kernel wakes
them up, gives each a stack and an identity, and gives them work.

```
hobby_os 0.11 - booted on hart 2
...
Harts: 4 (3 parked, waiting for work)

hobby> harts
hart 0: parked, 0 jobs done
hart 1: parked, 0 jobs done
hart 2: booted, runs the kernel (this one)
hart 3: parked, 0 jobs done
hobby> race
4 harts, each adds 1 to a counter 100000 times: it should reach 400000.
  without a lock:   309934 (90066 lost), 3 ms
  with a spinlock:  400000, 239 ms
  with amoadd.d:    400000, 23 ms
```

The work, for now, is a test: `race` makes all four harts add 1 to the
same counter, at the same time. Done plainly, a quarter of the additions
are lost. That's the problem every step of this arc is about. Two harts
that change the same memory at the same time need rules, and this step
builds the first one, the **spinlock**, from a new kind of instruction,
the **atomic** ones.

Programs and the kernel still run on the boot hart alone. Step 48 lets
every hart run them.

## One kernel, several harts

Each hart has its own registers, its own `pc`, its own CSRs (`satp`,
`stvec`, `sscratch`, `sie`...), and its own timer. They share the memory,
and so the kernel: the same code, the same variables. Two harts can run
the same function at the same moment, each with its own registers.

So everything the kernel keeps "for the processor" must now be kept for
each hart:

- **a stack.** Two harts can't push and pop on the same one.
- **the CSRs.** A hart that starts has none of the kernel's settings:
  virtual memory off, no trap handler.
- **who it is.** Code that wants "my stack", "my job", "my process" (step
  48) must know which hart runs it.

## Waking a hart

On QEMU, the firmware, OpenSBI, starts every hart. The first to get
there wins a "lottery" and runs the kernel. The others wait inside the
firmware, in the state the SBI calls **stopped**. Which one wins depends on
timing: it isn't always hart 0. (8 boots with `-smp 8` here: hart 0 four
times, then harts 1, 3, 4 and 6.)

The SBI's **HSM** extension ("hart state management", `0x48534D`) lets
the kernel start them (`sbi.s`):

| Function | What it does |
|---|---|
| 0, `hart_start(id, address, opaque)` | start a stopped hart at a physical address, in supervisor mode, with `a0` = its id and `a1` = opaque |
| 2, `hart_get_status(id)` | 0 started, 1 stopped... or error -3: no such hart |

`harts_start` (`harts.s`), at the end of the kernel's start-up, tries
every id from 0 to 7. For each stopped hart, it takes a page for its
stack, fills in its record, and starts it at `hart_entry`, with the
record's address as the opaque value. Then it waits until they have all
said they're there (1 s at most), and prints how many.

## The hart record, and tp

Each hart has a record in the table `harts` (`hart.inc`):

| Field | |
|---|---|
| `H_ID` | its id |
| `H_STATE` | absent, starting, parked, or boot (it runs the kernel) |
| `H_STACK` | the top of its stack |
| `H_JOB`, `H_ARG` | a function to run, and its argument |
| `H_JOBS` | how many it has run |

How does code find its own hart's record? There's no CSR for it in
supervisor mode (`mhartid` is machine mode's). RISC-V's calling
convention keeps a register for this kind of job: `tp`, the "thread
pointer", which no function uses for anything else. In the kernel, **tp
always holds the address of the running hart's record**. The boot hart
sets it first thing (`harts_boot`). The others get it from the firmware,
in `a1`.

`hart_entry` is where a new hart starts. It runs at a physical address,
with virtual memory off. That's fine: the kernel's page table maps the
kernel to its physical addresses, so turning virtual memory on doesn't
move the next instruction.

```
hart_entry:
    mv      tp, a1              # Who we are,
    ld      sp, H_STACK(tp)     # our stack,
    ...                         # the kernel's page table (satp),
    csrw    stvec, t0           # the trap handler,
    csrw    sscratch, zero
    li      t0, SIE_SSIE        # and only one kind of interrupt: another
    csrw    sie, t0             # hart's nudge.
    ...
    li      t0, HART_PARKED     # We're here.
    sd      t0, H_STATE(tp)
```

### A program can change tp

`tp` belongs to whoever runs, and a program is free to use it. A trap
from user mode then brings the program's `tp` into the kernel. The kernel
must put its own back, and give the program its own when it returns.

`sscratch` already solves this problem for `sp` (step 7). For `tp`, the
trap frame had a free slot, at offset 264. `trap_return`, going back to
user mode, writes the kernel's `tp` there, then loads the program's.
The next trap from user mode builds its frame at the very same place:
`sscratch` points just above it. So `trap_entry` finds the kernel's `tp`
there:

```
trap_return:                    # ...back to user mode:
    sd      tp, F_KERNEL_TP(sp) # keep the kernel's tp,
    ld      x4, 4*8(sp)         # and give the program its own.

trap_entry:                     # ...from user mode:
    ld      tp, F_KERNEL_TP(sp) # the kernel's, where we left it.
```

Back to the kernel, `trap_return` leaves `tp` alone: the kernel never
changes it. (In step 48, a process that sleeps on one hart may wake up on
another. Its old frames hold the old hart's `tp`.)

`evil 5` checks it: it puts `0x80200000` in `tp`, sleeps, computes long
enough to be interrupted, and checks it still has its value. After it,
the kernel still knows which hart it's on. Without the two lines, the
kernel can't even rebuild itself: a new program starts with `tp` = 0, and
the next device interrupt looks for its hart's record at address 0.

## The PLIC, for the boot hart

The kernel takes device interrupts on the boot hart. The PLIC (step 2)
has a "context" per hart and privilege level: on QEMU's board, **context
2 × id + 1 is hart id in supervisor mode**. `plic.s` used context 1, hart
0's, because the kernel always ran on hart 0. With one hart, it did.

With four, the firmware may start the kernel on hart 2. With context 1,
the disk's interrupts would go to hart 0, which is parked with interrupts
off, and the kernel would wait for its first disk block forever. Now
`plic_init` and the claim register use the context of the hart at `tp`.

## Parking: wfi, and a nudge

A hart with nothing to do waits with `wfi`, as the scheduler does (step
8). `wfi` ends when an interrupt is **pending** and enabled in `sie`,
even if `sstatus.SIE`, the master switch, is off. Then there's no trap:
the next instruction just runs. That's what a parked hart wants: no trap
handler involved, just "wake up and look".

The interrupt that wakes it comes from another hart: an **IPI**,
"inter-processor interrupt". Supervisor mode can't send one itself. It
asks the firmware: SBI's IPI extension, `send_ipi(mask, base)`, sets the
**software interrupt** pending bit, `sip.SSIP`, of every hart in the mask.
The parked hart enables only that one (`SIE_SSIE`):

```
park:
    li      t0, SIP_SSIP        # Clear the nudge...
    csrc    sip, t0
    ld      t0, H_JOB(tp)       # ...then look for a job.
    bnez    t0, 1f
    wfi
    j       park
```

The order matters. If the nudge came after the `ld`, it's still pending,
and `wfi` returns at once. Clear it after the `ld` instead, and you could
erase a nudge whose job you haven't seen: the hart would sleep with a job
waiting.

`harts_run(function, argument)` gives a job to every parked hart and runs
it on itself too. Then it waits for the others: each one sets its
`H_JOB` back to 0 when its job returns.

## The race

`race` runs three functions on every hart. The first:

```
race_plain:
    la      t0, race_counter
1:  ld      t1, 0(t0)
    addi    t1, t1, 1
    sd      t1, 0(t0)
    addi    a0, a0, -1
    bnez    a0, 1b
    ret
```

With one hart, `race` finds exactly the total. With four, much less, and
a different number every time. Two harts load 5, both add 1, both store
6: two additions, one result. The three instructions are a
**read-modify-write**, and nothing stops another hart from coming
between the read and the write. That's a **race condition**: the result
depends on who's faster.

Until now the kernel avoided this in two ways. Kernel code is never
preempted (step 8), and interrupt handlers run with interrupts off. With
one hart, turning interrupts off meant being alone. With several, it means
nothing to the others: `sstatus.SIE` is per hart.

## Atomic instructions

RISC-V's **A** extension ("atomic") has instructions that read, change
and write memory in one step that no other hart can split. The kernel is
assembled with `-march=rv64imac`: the A was always in the name, but `asm`
didn't know these instructions. Now it does (`asm.hob`, 22 of them, plus
the suffixes below):

| Instruction | Does, in one step |
|---|---|
| `amoswap.d rd, rs2, (rs1)` | `rd` = memory; memory = `rs2` |
| `amoadd.d rd, rs2, (rs1)` | `rd` = memory; memory = memory + `rs2` |
| `amoand`, `amoor`, `amoxor`, `amomin`, `amomax`, `amominu`, `amomaxu` | the same, with another operation |
| `lr.d rd, (rs1)` | load, and "reserve" the address |
| `sc.d rd, rs2, (rs1)` | store, only if nobody wrote there since the `lr`; `rd` = 0 if it did |

Each in `.w` (32 bits) and `.d` (64 bits). The address has no offset:
`(a0)`, not `8(a0)`. `asm` says so if you try.

The third way of `race` is one instruction: `amoadd.d zero, t1, (t0)`. It
loses nothing, and it's fast. But it only works for a single addition.
Most of what the kernel changes is bigger than one word: a process slot,
a list, a block cache.

## Spinlocks

A **lock** lets one hart at a time into a piece of code, a **critical
section**. Built from `amoswap`:

```
spin_lock:                      # a0 = the lock: 0 free, 1 taken
    li      t0, 1
1:  amoswap.d.aq t1, t0, (a0)   # Write 1, see what was there.
    beqz    t1, 3f              # 0: it was free, and now it's ours.
2:  ld      t1, 0(a0)           # 1: someone has it. Wait until it looks
    bnez    t1, 2b              # free, and try again.
    j       1b
3:  ret

spin_unlock:
    amoswap.d.rl zero, zero, (a0)
    ret
```

If two harts swap at the same time, one of them gets the 0 and the other
the first one's 1: never both 0. That's the whole trick. A hart that
doesn't get it **spins**: it loops until the lock looks free. The inner
loop only reads (`ld`), because reads can be served by each hart's
cache, while a swap needs the memory to itself, and a crowd of harts
swapping in a loop slows the holder down too.

The second way of `race` takes the lock around its three instructions,
and loses nothing. It's also 10 times slower than `amoadd.d`, and 80 times
slower than the plain way: four harts that want the same lock take
turns, and the lock itself goes back and forth between them. A lock makes
code correct, not fast. The less code inside, the better.

### .aq and .rl: the order of memory accesses

A RISC-V processor may reorder its loads and stores, as long as the hart
itself can't tell (RISC-V's memory model, "RVWMO"). Other harts can tell.
If the store of the counter got ahead of the swap that takes the lock, a
hart could change the counter before it has the lock.

The suffixes forbid that:

- `.aq` (acquire): nothing after the instruction can be seen as happening
  before it;
- `.rl` (release): nothing before it can be seen as happening after it.

Take with `.aq`, release with `.rl`, and the critical section stays
between them. `fence` does the same for ordinary loads and stores:
`harts_run` writes a job's argument, `fence w, w`, then the job, so a
hart that sees the job sees its argument; the parked hart reads the job,
`fence r, r`, then the argument.

## Testing

`tests/harts.py` boots boards of 1, 2, 4 and 8 harts, then 4 through the
boot loader. It checks the boot message, `harts` (who booted, who's
parked, who runs the shell), and `race` twice: the plain way may lose
additions (with one hart, never), the two others never do. After that,
every parked hart has done 6 jobs. Then `evil 5`, a program, a pipe and
the disk. Last, it boots 8 harts until the firmware picks another hart
than 0, and reads the disk from there. `tests/asm/insts.s` has the atomic
instructions, compared with GNU's assembler, and two new error tests for
an offset and an unknown suffix.

## The cost

| | |
|---|---|
| `harts.s` | ~390 lines of assembly, half of them `race` and `harts` |
| `asm` | 22 instructions, `.aq`/`.rl`: ~60 lines |
| the kernel | `tp` in the trap path (4 lines), the PLIC's context, 3 SBI calls |

## Try it

```
make run SMP=8
hobby> harts
hobby> race
hobby> race 1000000
hobby> evil 5
```

`make run SMP=1` for one hart: `race` loses nothing, even without a lock.

### Exercises

- **lr/sc**: write `spin_lock` with `lr.d` and `sc.d` instead of
  `amoswap`. (`sc.d` fails if another hart wrote in between: loop.)
- **A fair lock**: with `spin_lock`, a hart can wait forever while the
  others keep taking it. A **ticket lock** serves them in order: two
  counters, `next` and `serving`. Taking a ticket is an `amoadd.d` on
  `next`; you're in when `serving` reaches your ticket.
- **No sharing at all**: give each hart its own counter (in its record),
  and add them up at the end. Faster than `amoadd.d`? Then put the four
  counters next to each other in memory, in one 64-byte line, and
  measure again ("false sharing").
- **One hart at a time**: `race` with `SMP=1`, 2, 4, 8. How do the three
  times grow?
- **Which lock?** Make `spin_lock` panic if the hart already holds the
  lock it's taking (store `tp` in the lock): it would spin forever.

## Next

Step 48: every hart runs programs. The scheduler, the process table, the
disk, the files: the kernel was written for one hart at a time, and the
simplest way to keep it right is one big lock around all of it.
