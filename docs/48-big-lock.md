# Step 48: programs on every hart, one big lock

**Goal:** every hart runs programs. In step 47 the other harts woke up and
waited, doing a job now and then. Now each has a scheduler, and takes
whatever process is ready:

```
hobby> spin a &
[started in the background: pid 1]
hobby> spin b &
[started in the background: pid 2]
hobby> spin c &
[started in the background: pid 3]
hobby> ps
  PID  STATE     NAME
    0  hart 0    shell (kernel)
    1  hart 1    spin  (background)
    2  hart 3    spin  (background)
    3  hart 2    spin  (background)
hobby> harts
hart 0: shell (kernel) (pid 0) (this one)
hart 1: spin (pid 1)
hart 2: spin (pid 3)
hart 3: spin (pid 2)
```

Four processes, four harts, all running at the same moment. Before, they
took turns on one.

The kernel was written for one hart. Its process table, its files, its
disk driver, its network all assume that nobody touches them while kernel
code runs. That was true: kernel code is never preempted (step 8), and
interrupts were the only surprise, which it turned off where it mattered.
With several harts, two system calls can run at the same moment, on two
harts, in the same table. Step 47's `race` showed what happens then.

The quickest way to make the kernel right again is the one Linux took in
1996, when it first ran on several processors: **one lock for the whole
kernel**, the "big kernel lock". A hart holds it whenever it runs kernel
code. Programs run in parallel, but the kernel runs on one hart at a time,
as before. Everything written so far keeps working, untouched.

## What each hart needs

Some kernel state was "the processor's". Now there's one per hart, in its
record (`hart.inc`), found through `tp` (step 47):

| | Before | Now |
|---|---|---|
| The running process | `current_proc`, a variable | `H_PROC(tp)` |
| The timer's next tick | `next_deadline` | `H_DEADLINE(tp)`: each hart has its own timer, for its own programs' turns |
| The scheduler | in the running process | a scheduler per hart, on the hart's stack |

The ticks (`uptime`, the screen's refresh) are counted by the boot hart
alone: one count for the machine.

The 22 places in `proc.s` that read `current_proc` now read `H_PROC(tp)`.
Each hart sees its own process.

## The big kernel lock

`kernel_lock` and `kernel_unlock` (`harts.s`) are a spinlock, built as in
step 47. The rule: **a hart that runs kernel code holds the lock.** It
takes it in three places, and lets go of it in two:

- **Trap from user mode** (`trap_entry`): a system call, a timer tick, a
  device, a crash. The hart is about to run kernel code: it takes the lock.
  If another hart has it, it spins until it's free.
- **Return to user mode** (`trap_return`): the kernel is done, the hart
  lets go.
- **Nothing to run**: the scheduler lets go while it waits (below), and
  takes it back when it wakes up.
- At boot: the boot hart holds it from the start; a new hart takes it
  before its scheduler starts.

A trap from **kernel** mode (an interrupt while kernel code runs) takes
nothing: the hart holds the lock already. That's why interrupts must be
off while a hart **waits** for the lock. An interrupt then would run its
handler, kernel code, without the lock. The CPU turns them off on a trap,
so that's the case in `trap_entry`. `trap_return` turns them off before it
lets go: after the lock is free, the hart must not run any more kernel
code.

What the lock costs: while one hart runs kernel code, the others can still
run their programs, but any of them that makes a system call, or gets a
timer tick, waits. Each hart counts how long, in `H_WAITED` (step 49
shows it).

## A scheduler per hart

Until now `schedule` switched straight from one process to the next, on
the stack of the one leaving. Then it was safe: nobody else ran. With
several harts, picture hart 1, in `schedule`, still on the stack of
process A, which is READY: it just used its turn. Hart 2 picks A, and
returns into it, on the same stack. Two harts on one stack: each
overwrites what the other saves there.

So a process never switches to the next one itself. It switches to its
hart's **scheduler** (`hart_scheduler`, in `proc.s`), which runs on the
hart's own stack:

```
process A, in schedule      context_switch(A, hart)        (on A's stack)
hart's scheduler            A is off its stack: P_HART = 0
                            picks B, P_HART(B) = this hart
                            context_switch(hart, B)         (on its stack)
process B                   returns from its own schedule
```

`P_HART`, a new field in each process slot, says which hart runs it. The
scheduler only picks READY processes with `P_HART` = 0, and clears it only
once it's off the process's stack. Between the two, the lock never leaves
the hart. A takes it, A's `schedule` switches with it held, the scheduler
holds it, B gets it and returns from its `schedule` with it held. No other
hart can look at A in the middle.

The scheduler is the same round robin as before. It keeps the last slot it
gave a turn to in `sched_last`, which every hart shares.

### A process can wake up somewhere else

A process that sleeps on hart 1 may get its next turn on hart 3. Its
`schedule` returns there. Most of the kernel doesn't care, but two things
do:

- **`tp` belongs to the hart, not to the process.** `context_switch`
  saves `ra`, `sp` and `s0`-`s11`, never `tp`. The process resumes with the
  `tp` of the hart it runs on now. For the same reason, `trap_return`
  doesn't restore `tp` when it goes back to kernel code (step 47): the
  frame was saved on another hart, maybe.
- **Page tables.** When a process gives its hart back, its page table
  stays in `satp` until the next process. If the process ends meanwhile, on
  another hart, its page table is freed while this hart still points at
  it. So the scheduler switches to the kernel's page table as soon as it
  gets the hart back.

## Idle harts, and nudges

When no process is ready, the scheduler is idle. It lets go of the lock
(so the others can work), waits with `wfi` (`hart_wait`), takes the lock
back, turns interrupts on for a moment (to handle whatever woke it), and
looks again.

What wakes it? Its own timer, 100 times a second, at least. But a process
that gets ready on another hart, a key typed for the shell, a new
program, shouldn't wait for a tick. Idle harts put their bit in
`idle_harts`. Whenever a process gets ready (`wakeup`, a new process,
`yield`), the kernel sends those harts an IPI (`harts_nudge`): a software
interrupt, as in step 47. The idle hart wakes up, takes the lock, finds
the process.

Busy harts can get a nudge too, sent just before they left the idle state.
The trap handler knows the software interrupt now: it clears it, and
that's all.

## Devices

The devices' interrupts still go to the boot hart alone (the PLIC's
context, step 47). That works: the boot hart handles them with the lock,
like any kernel code, and wakes whoever waits, on any hart.

One driver waited for its interrupt with `wfi`: the disk's (step 6). It
checks the device's ring each time it wakes, so the interrupt only cuts
the wait short. On another hart, the interrupt never comes, and `wfi`
would wait for the hart's next tick: 10 ms per disk block. So only the
boot hart uses `wfi` there. The others check the ring again at once.

## race

`race` (step 47) runs on the harts that are free: this one and the idle
ones. Busy harts can't stop their programs for it. An idle hart is either
in `hart_wait` or spinning on the lock, which the hart that runs `race`
holds the whole time. Both do the job meanwhile.

```
hobby> spin &
hobby> race
3 harts, each adds 1 to a counter 100000 times: it should reach 300000.
```

## A bug the harts found

With 4 harts, `tests/screen.py` failed: the editor lost the first key
typed after `edit note.txt`. The test types fast: `first ` comes right
after Enter. On one hart, the editor was always ready before the keys came.
On four, it starts on another hart, and the keys sometimes come first.

The bug was older than the harts. Typed over the serial port, all at once,
it happens on one hart too. `edit` asks `getc_timeout(0)` whether it runs
in the background (then it gets -1). If a key is already there, it gets
the key, and throws it away. And `get_window_size` throws away anything
that isn't the start of the terminal's answer. Now both keep those keys,
and `read_key` gives them first ("type-ahead").

A test had the same kind of assumption. `tests/programs/spawning.hob`
started a child, then printed `spawned: 1`, then waited. On one hart, the
child only ran once the parent waited. On four, it runs at once, and its
line sometimes landed in the middle of the parent's: `spawned:   child,
with 71`. Now the parent prints after its `wait`.

That's typical. Several harts don't create timing bugs, they show them:
what was "always first" is now "usually first".

## Testing

`tests/harts.py` checks the new behaviour on boards of 1, 2, 4 and 8
harts. `harts` shows the shell on one hart (any of them now) and the
others idle. With spins started (one per hart but the shell's, 3 at
most), `ps` shows each on its own hart, `race` only gets the harts left,
and a program still runs. Then `kill` stops them all.

The bigger test is everything else. `HOBBY_SMP=4` (in
`tools/machine.py`) boots every test machine with 4 harts:

```
HOBBY_SMP=4 make test
```

runs the compiler's tests, the assembler's, the file system's, the
shell's and the network's, with their programs spread over 4 harts, the
kernel lock between them. `make test` runs on 4 harts by default now. The
build itself still runs on one hart: the seed kernel (step 26) knows
nothing about the others, so the Makefile's `ON_SEED` clears `HOBBY_SMP`.

## The cost

| | |
|---|---|
| `harts.s` | the kernel lock, idle waits, nudges: ~150 lines of code |
| `proc.s` | the scheduler per hart, `P_HART`, `H_PROC`: ~190 lines changed, half of them comments |
| `trap.s` | ~30 lines: take the lock, give it back, software interrupts |
| `timer.s`, `disk.s` | a deadline per hart, no `wfi` but on the boot hart |
| `edit` | keeps the keys typed before it's ready |

## Try it

```
make run
hobby> spin a &
hobby> spin b &
hobby> ps
hobby> harts
hobby> race
hobby> hobc primes.hob
```

`hobc` compiles while the spins run, each on its own hart. Try `make run
SMP=1` to compare: the same commands, the old way.

### Exercises

- **Kill at once**: `kill` sets a flag, and a program on another hart sees
  it at its next tick. Send that hart a nudge too, and stop the program
  as soon as it traps.
- **Starvation**: on a board with more harts than your computer has
  cores (`SMP=8` on 4 cores), a hart can wait a long time for the lock
  while the others keep taking it. Make `kernel_lock` a ticket lock (step
  47's exercise). Does `ps` still show a READY spin next to an idle hart?
- **Interrupts on every hart**: enable the devices in every hart's PLIC
  context. The first hart to claim an interrupt handles it. Which drivers
  need to change?
- **Smaller locks**: the console (`console.s`) touches only its buffer.
  Give it a lock of its own, so that printing doesn't need the big one.
  What else does a write to the console touch? (That's how Linux took its
  big lock apart, one piece at a time, over 15 years.)

## Next

Step 49: measure it. How much faster do four programs run on four harts?
How long do harts wait for the lock, and which programs make them wait?
