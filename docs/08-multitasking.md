# Step 8: Multitasking

**Goal:** run several programs "at the same time", and keep the shell
usable while they run. Programs take turns on the processor, switched by
the timer interrupt 100 times per second.

**Code:**
[`src/proc.s`](../src/proc.s) (the process table, the scheduler, sleep and
wakeup),
[`src/trap.s`](../src/trap.s) (switching at each timer tick),
[`src/console.s`](../src/console.s) (waiting for a key by sleeping),
[`src/timer.s`](../src/timer.s) (100 ticks per second),
[`src/shell.s`](../src/shell.s) (`&`, `ps`, `kill`),
[`user/ticker.hob`](../user/ticker.hob) (a program that sleeps),
[`user/spin.hob`](../user/spin.hob) (a program that never stops computing)

> **Since step 16**, `ticker` and `spin` are written in Hob, and built by
> hobc inside hobby_os: see [lesson 16](16-programs-in-hob.md). This lesson
> describes the assembly versions: they're in the commit of this step (see
> the README), and until step 15: `git show c8abca3:user/spin.s`.

## What you'll see

```
hobby> spin &
[started in the background: pid 1]
hobby> ticker A &
[started in the background: pid 2]
hobby> A 1
.A 2
.A 3
ps
  PID  STATE     NAME
    0  running   shell (kernel)
    1  ready     spin  (background)
    2  sleeping  ticker  (background)
hobby> .A 4
kill 1
hobby>
[spin (pid 1) exited with code 255]
A 5
```

`spin` prints a dot per second, `ticker` counts to 10, and the shell still
answers. Their output mixes with what you type: they all share one terminal.

## One processor, taking turns

The processor runs one instruction stream at a time. Multitasking is an
illusion: each program runs for a short while (a **time slice**, here
1/100 s), then the kernel puts it aside and lets the next one run. Each one
advances a little, 100 times per second, and to a human they all seem to
run at once.

Computers with several cores really do run several programs at once, one per
core, but they also juggle many more programs than they have cores, the same
way. hobby_os uses one core.

## Processes

A **process** is a running program, with everything needed to put it aside
and resume it later:

- its memory: its page table (from step 7),
- its registers, saved while it's not running,
- its own **kernel stack** (see below),
- its **state**, its **PID** (process ID, a number never reused), its name.

The **process table** in [`proc.s`](../src/proc.s) has 8 slots of 256 bytes,
one per process. Each slot is in one of four states:

```
                       spawn
                         │
                         v
        ┌──────────── READY <──────────┐
        │             ^  │             │
        │  its turn   │  │ wakeup,     │
        │  is over    │  │ or its time │
        │  (timer)    │  │ has come    │
        v             │  │             │
     running ─────────┘  └──────── SLEEPING
        │       sleep (wait for a key,
        │       for a time, for a program)
        │
        │ exit, crash, kill
        v
      ZOMBIE ──> UNUSED (slot freed)
```

- **READY**: it could run; it's waiting for its turn. (The running process
  is READY too: being "running" just means being the current one.)
- **SLEEPING**: it's waiting for something: a key, a moment, another
  program to finish. It doesn't get turns until that happens.
- **ZOMBIE**: it has finished, but its slot still holds its exit code (see
  below).

### The shell is a process too

Slot 0 is the shell. It isn't a user program: it's kernel code, running on
the boot stack with the kernel's page table. But it takes turns like the
others. That's called a **kernel thread**. When you type `ps`, the shell
sees itself in the list, as PID 0.

Until now, the shell waited for a key with `wfi`, sleeping the whole
processor. Now it **sleeps** as a process: it says "wake me when a key
arrives", and the processor goes to the programs meanwhile.

## Switching between processes

### Every process has its own kernel stack

A process isn't always interrupted in user mode, where all its state is in
its trap frame. It may be in the middle of a system call, waiting for a key
deep inside `console_getc`, called by `sys_getc`, called by
`syscall_handle`, called by `trap_handler`. That chain of calls lives on a
stack, and it must stay intact until the process resumes. So each process
gets its own kernel stack (one page), and its trap frame sits at the top of
it.

That's also why `sscratch` keeps working with no changes: when
`trap_return` returns to a program, it stores the top of **that process's**
kernel stack in `sscratch`.

### context_switch

Switching from process A to process B is done by
[`context_switch`](../src/proc.s): save A's registers in A's slot, load B's
registers from B's slot, `ret`. Only `ra`, `sp` and `s0`-`s11` are saved:
the calling convention lets any function destroy the other registers, so
whoever calls `context_switch` doesn't expect them to survive anyway.

The trick is in the last two: loading B's `sp` switches to B's kernel stack,
and loading B's `ra` makes `ret` return **into B**, right after the moment
when B itself called `context_switch`, earlier. Each process just sees a
function call that took a while to return.

Here is a complete switch, from A (a program interrupted by the timer) to B:

```
A runs in user mode
  timer interrupt ─> trap_entry      (A's registers -> trap frame on A's
                                      kernel stack)
                     trap_handler
                       yield
                         schedule    picks B, sets satp = B's page table
                           context_switch(A, B)
                           ─────────────────────── now on B's kernel stack
                           (returns where B called it, some time ago)
                         schedule returns
                       yield returns
                     trap_handler returns
                   trap_return       (B's registers <- B's trap frame)
B runs in user mode, where it was interrupted
```

### Starting a new process

A new process has never called `context_switch`, so
[`proc_spawn`](../src/proc.s) prepares its slot as if it had. Its saved
`ra` points to `proc_first_run`, and its saved `sp` points to a trap frame
built at the top of its kernel stack (the same frame as in step 7). The
first switch to it "returns" into `proc_first_run`, which jumps to
`trap_return`, which starts the program.

### The scheduler

[`schedule`](../src/proc.s) looks at the slots after the current one, in
order, wrapping around, and picks the first READY process. The current
process comes last, so everybody gets a turn: this is **round robin**, the
simplest fair policy. Real schedulers also weigh priorities, and favour
interactive programs over long computations.

If nobody is READY (the shell waits for a key, `ticker` sleeps), the
scheduler waits with `wfi` until an interrupt arrives, lets the trap handler
deal with it (maybe a key, which wakes the shell up), and looks again.

## Preemption: the timer takes the processor back

`spin` never sleeps: between dots it asks for the time, again and again. If
the kernel waited for it to give the processor back, it would wait forever.

So at each timer tick, if the interrupted code was a program (in user
mode), the trap handler calls `yield`: back in line. This is **preemptive**
multitasking: the kernel takes the processor back by force. (Windows 3.1
and classic Mac OS were **cooperative**: a program had to give it back by
itself, and one stuck program froze the whole computer.)

The timer now ticks 100 times per second instead of once
([`timer.s`](../src/timer.s), `TICK_HZ` in
[`riscv.inc`](../src/riscv.inc)). That's a compromise. More switches mean
quicker reactions, but each switch costs time (saving and loading
registers, and emptying the TLB with `sfence.vma`, because each process has
its own page table).

You can measure the difference. With `spin &` running, the shell echoes a
key about 3 ms after you type it at 100 ticks per second. At 2 ticks per
second it takes up to half a second: the key wakes the shell up at once, but
the shell has to wait for `spin`'s turn to end.

### The kernel is never preempted

The timer only takes the processor from **user mode**. Kernel code (the
shell, a system call in progress) runs until it chooses to sleep.

Why? Imagine process A in the middle of `fs_write`, halfway through
updating the in-memory FAT, and the timer switches to process B, which calls
`fs_write` too. B finds a half-updated FAT and corrupts the disk. The disk
driver has the same problem: only one request at a time. Since the kernel is
never preempted, two pieces of kernel code never interleave, and none of
that can happen.

The price: while the kernel works (say, the shell reads a file from the
disk), programs don't get their turns. Our kernel is fast enough that you
won't notice. Linux worked this way until 2003. Modern kernels can be
preempted almost anywhere, and protect every shared structure with
**locks**, which is the only option anyway with several cores.

## Sleeping and waking up

A process waiting for something calls [`sleep(channel)`](../src/proc.s): it
becomes SLEEPING, and `schedule` runs someone else. The **channel** is any
address that names what it waits for. Whoever makes it happen calls
`wakeup(channel)`, which makes every process sleeping on that channel READY.

| Who sleeps | Channel | Who wakes it up |
|------------|---------|-----------------|
| `console_getc` (the shell, or a program in `getc`) | the keyboard buffer | the UART interrupt (`console_input`), when a key arrives |
| the shell, waiting for a foreground program | the program's slot | `proc_exit`, when the program ends |
| a program in `sleep(ms)` | `CHAN_TIMER` | the scheduler, when the time has come |

After waking up, the sleeper **checks again** whether what it waits for has
happened, and goes back to sleep if not. `wakeup` wakes every sleeper on the
channel, and another one may have been faster; or the process was woken for
another reason (`kill` wakes processes up, too).

### The lost wakeup, again

Step 2's trap is back, in a new form:

1. the shell sees the keyboard buffer is empty,
2. a key arrives right now: the interrupt stores it and calls `wakeup`...
   but the shell isn't sleeping yet, so nobody is woken,
3. the shell goes to sleep, with a key waiting. It may sleep forever.

The fix is the same: turn interrupts off **before** checking, and stay that
way into `sleep`. `schedule` is always called with interrupts off. When
nobody can run, it turns them on for a moment, after `wfi`, to let them in.

### Sleeping vs. busy waiting

`spin` and `ticker` both wait a second between outputs, in opposite ways:

- `spin` **busy-waits**: it keeps asking "is it time yet?". It's always
  READY, and uses its whole share of the processor doing nothing useful.
- `ticker` calls the new `sleep` system call: it's SLEEPING, and uses no
  processor time at all until the scheduler wakes it up.

Run `ticker` alone and the processor is idle most of the time, stopped in
`wfi`. On a real machine that's what saves the battery.

## Foreground and background

A program started normally runs in the **foreground**. The shell sleeps
until it's finished (`proc_wait`), and meanwhile:

- the program gets the keyboard: `getc` works,
- Ctrl-C stops it.

With `&` at the end of the line, it runs in the **background**. The shell
prints its PID and carries on. A background program gets no keys: `getc`
returns -1 at once. Otherwise you would never know which program your next
key goes to. Try `upper &`: it starts, gets -1, and exits with code 1. Ctrl-C
doesn't touch background programs: stop them with `kill <pid>`.

## Ending a process: zombies

When a process ends (exit, crash, kill), [`proc_exit`](../src/proc.s) frees
its memory and page table right away. But it can't free its **kernel
stack**: it's running on it! The stack can only be freed later, by another
process. So the process becomes a **ZOMBIE**: dead, but its slot is still
there, holding its exit code. Then it calls `schedule` for the last time; a
zombie is never picked again.

- A foreground program: the shell is waiting for it. `proc_exit` wakes the
  shell up, which reads the exit code, then frees the kernel stack and the
  slot.
- A background program: nobody waits. `proc_exit` prints its exit code
  itself, and the scheduler frees the zombie's stack and slot the next time
  it runs (never the current process's, since we may still be on its stack).

The name comes from Unix, where a zombie stays in the process table until
its parent collects its exit code with the `wait` system call. You can
sometimes see them in Linux's `ps`, marked `Z`.

### kill

`kill <pid>` (and Ctrl-C) can't stop a process on the spot. It could be in
the middle of a system call, or even running at that instant, on its own
stack. [`proc_kill`](../src/proc.s) sets the process's **killed** flag, and
wakes it up if it's sleeping. The trap handler checks the flag each time it
is about to return to user mode, which is a safe moment, and calls
`proc_exit` instead. A process that's running reaches that point at the next
timer tick at the latest.

## Try it

```bash
make run
```

- `spin &`, then `ps`, `ls`, `cat hello.txt`: the shell still works. Then
  `kill 1`.
- `ticker A &` then `ticker B &`: two counters, interleaved.
- `spin a &`, `spin b &`, `spin c &`: three programs competing for the
  processor, each still prints once per second.
- Start 7 background programs, then an 8th: "Too many programs running".
- `upper &`: a background program gets no keys.
- With `spin &` running, run `upper` in the foreground: the keyboard goes
  to `upper`, and Ctrl-C stops `upper`, not `spin`.
- **Check for leaks:** `mem`, start and kill a few programs, `mem`.
- **Change the time slice:** set `TICK_HZ` to 2 in
  [`riscv.inc`](../src/riscv.inc), `make run`, `spin &`, then type. Every
  key appears up to half a second late. Put it back to 100.

### Exercises

- **CPU time in `ps`.** Add a slot field that the timer interrupt increments
  for the running process, and show it in `ps`. Compare `spin` and `ticker`.
- **React at once.** When a key wakes the shell up while a program runs, the
  shell still waits for the end of the program's time slice. In the trap
  handler, after an interrupt from user mode, call `yield` if the shell has
  just become READY. Then measure with `TICK_HZ` = 2.
- **Priorities.** Give each process a priority, and make `schedule` prefer
  higher ones. What happens to a low-priority program while a high-priority
  `spin` runs? (This is called **starvation**.)
- **A `wait <pid>` command** that waits for a background program to end.
- **`fg <pid>`**: bring a background program to the foreground.

## Next

Step 9: **a text editor** that runs inside the OS, as a program. With it
you'll write and change files in hobby_os itself, including, later, the
source code that the C compiler will compile.
