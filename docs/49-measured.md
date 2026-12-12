# Step 49: programs in parallel, measured

**Goal:** find out what the harts bring. Step 48 runs programs on every
hart, with one lock for the whole kernel. How much faster does work get
done? And what does the lock cost? Two new programs answer, `burn` and
`bench`:

```
hobby> bench burn
burn: 148933 primes below 2000000, in 0.622 s
copies  time       speed-up  busy  lock
     1  0.629 s      1.00    24%    0%
     2  0.641 s      1.96    49%    0%
     3  0.652 s      2.89    73%    1%
     4  0.658 s      3.82    96%    2%
hobby> bench burn -k
burn: 1000000 system calls, in 0.735 s
copies  time       speed-up  busy  lock
     1  0.740 s      1.00    24%    0%
     2  1.165 s      1.27    49%    5%
     3  2.218 s      1.00    74%   33%
     4  3.230 s      0.91    98%   58%
```

Four copies of a program that computes get done almost four times as fast
as one: each hart runs one, and they never meet. Four copies of a program
that makes system calls get done no faster than one (slower, even), and
the harts spend more than half their time waiting for the kernel lock.

On the way, the measures found three problems in step 48's idle harts:
the harts were idle, but not quiet. They're fixed, below.

## What each hart counts

Since step 48, each hart's record (`hart.inc`) counts what it does, with
the time counter (10 million counts a second, `rdtime`):

| Field | What |
|---|---|
| `H_UP` | when the hart started (new) |
| `H_BUSY` | the time it ran processes: their code, and the kernel's for them |
| `H_WAITED` | the time it spent spinning in `kernel_lock` |
| `H_TURNS` | how many turns it gave to processes |

The scheduler adds to `H_BUSY` when a process gives the hart back
(`hart_scheduler`), and `kernel_lock` adds to `H_WAITED` once it has the
lock. Busy includes the kernel's work for the process, and the time it
waited for the lock to do it: a system call is the program's time too.
`H_WAITED` counts every wait, an idle hart's too, when it takes the lock
back to look for work. (So the two overlap: a program waiting for the
lock in a system call counts in both.)

## harts, the system call

System call 29 copies them out for a program, as `processes` (step 45)
copies the process table. In `std.hob`:

```
struct Hart {
    id: i64,
    pid: i64,                           // the process it runs, or -1
    up: i64,                            // microseconds since it started
    busy: i64,                          // ...running processes
    waited: i64,                        // ...waiting for the kernel lock
    turns: i64,
}

fn harts(table: []Hart) -> i64
```

`hart_entries` (`proc.s`) fills the table: one entry per hart that
started, the counts divided by 10, for microseconds. A busy hart is in the
middle of a turn, whose time `H_BUSY` doesn't have yet: `hart_entries`
adds it (now - `H_START`). The caller's own hart is always busy.

Everything is read with the kernel lock held, and every hart writes its
counts with the lock held: they don't change while we copy. No other
lock needed. That's the big lock being useful.

The counts only grow. To know what happened during some work, ask
before and after, and subtract: that's what `bench` does.

## burn

`burn` keeps a hart busy, two ways:

- `burn [n]` counts the primes below n (2000000 if not given), trying every
  divisor up to the square root: slow on purpose, and all the program's
  own work. It doesn't ask the kernel anything until it prints.
- `burn -k [n]` calls `uptime()` n times (1000000): nothing but system
  calls. Each one traps, takes the kernel lock, reads the time counter,
  gives the lock back, returns.

It prints what it did, and how long it took: on QEMU, under a second
either way, so that `bench` has something to measure, but not for long.

## bench

`bench <command>` runs the command once, then 2 copies at once, then 3,
up to one per hart (or as many as the process table has room for: 8
processes in all). For each round it prints:

- **time**: from the first spawn until the last copy ended.
- **speed-up**: copies × (one copy's time) / (this time). It's how much
  more work got done per second than with one copy. With 4 copies on 4
  harts, at best 4.
- **busy**: the share of the harts' time that went to running programs
  (the sum of every hart's busy time, divided by the sum of their time).
- **lock**: the share of the harts' time spent spinning for the kernel
  lock. Time thrown away.

The first copy prints; the others print into a pipe that `bench` empties
and throws away, so the table stays readable.

## Amdahl's law

Why don't system calls scale? While a hart holds the kernel lock, the
others that want it wait. Everything done with the lock is done one hart
at a time: it's *serial*, however many harts there are.

Gene Amdahl put it in numbers in 1967. If a share `s` of the work is
serial, and the rest is spread over `n` processors, the speed-up is

```
            1
S(n) = -----------
       s + (1-s)/n
```

and never more than `1/s`, even with a million processors. For `burn`,
`s` is almost 0: speed-up `n`. For `burn -k`, most of the time goes to
the trap and the kernel, with the lock held: `s` is large, and the
speed-up stays near 1. With more copies it even gets worse. The waiting
harts spin, and each pass of a spinning hart reads the lock's memory,
which the holder's hart then has to get back. On QEMU, each spinning hart
also takes one of your computer's cores.

That's the case for taking a big lock apart. Linux kept its big kernel
lock from 1996 to 2011, and spent those years moving code out from under
it, the busiest paths first.

## What the measures found

The first `bench` runs were disappointing: 4 copies of `burn` got a
speed-up between 2.2 and 3, though 4 copies started by hand (`burn &`
four times) each took as long as one alone. The time was lost starting
them: spawning a copy took 4 ms on a quiet machine, and 25 to 100 ms with
copies already running. Looking for why, with times printed from inside
the kernel, turned up three problems in how idle harts wait. None of
them was the whole answer (that's below: the disk, and QEMU), but each
one made the harts work, or wait, for nothing.

### A lost nudge

An idle hart (`hart_scheduler`, step 48) did this:

```
    set our bit in idle_harts       # harts_nudge will wake us
    kernel_unlock
    hart_wait:                      # (harts.s)
        clear SSIP                  # forget old nudges
        wfi                         # wait for an interrupt
```

Between `kernel_unlock` and the `clear`, another hart can take the lock,
make a process ready, and nudge us. The nudge sets SSIP, and we clear it:
lost. `wfi` then waits for the next timer tick, 10 ms later, while a
process is ready. A **lost wakeup**, the classic bug of sleeping and
waking.

The fix is the order. Forget old nudges *before* saying we're idle, while
we still hold the lock: nobody can nudge us before our bit is set, and a
nudge after that stays pending, so `wfi` returns at once.

```
    clear SSIP
    set our bit in idle_harts
    kernel_unlock
    hart_wait:
        wfi
```

### A thundering herd

`harts_nudge` sent an IPI to every idle hart. All of them woke up, ran
for the lock, and took it one after the other. The first found the
process; the others found nothing and went back to sleep, after spinning
for the lock. One process needs one hart. Now `harts_nudge` wakes one
idle hart, and remembers it in a second mask, `nudged_harts`: if another
process gets ready before that hart has the lock, the next nudge wakes
another hart, not the same one twice. A hart clears both its bits once it
has the lock.

```
    la      t1, nudged_harts
    ld      a1, 0(t1)
    not     a0, a1
    and     t0, t0, a0          # The idle harts not nudged yet.
    beqz    t0, 2f
    neg     a0, t0              # x & -x: its lowest bit set
    and     a0, a0, t0
    or      a1, a1, a0          # Nudged.
    sd      a1, 0(t1)
```

`x & -x`: in two's complement, `-x` is `~x + 1`. The bits below the
lowest 1 of `x` are 0, so in `~x` they're 1, and the `+ 1` carries
through them up to that bit, which ends up 1 again. Every bit above is
flipped. `x & -x` keeps that one bit. (`0b10100 & 0b01100 = 0b00100`.)

Why a second mask? The first try cleared the nudged hart's bit in
`idle_harts` instead: it's busy now, isn't it? `tests/harts.py` said no:
`race` got one hart fewer than the board has. Typing `race` wakes the
shell up, which nudges an idle hart; the shell then runs `race` with the
lock held, and the nudged hart spins for the lock the whole time. A hart
spinning in `kernel_lock` does the jobs of `harts_run` (step 48), but
`harts_run` only gives jobs to the harts in `idle_harts`. Until it has the
lock, a nudged hart is still idle.

### Idle harts that tick

Each idle hart still woke up 100 times a second, at its timer's tick. It
took the lock, looked at the process table, found nothing, and went back
to sleep. That's 800 wakeups a second on 8 harts, each taking the lock,
for nothing. It mattered most when the lock was held a long time, during
a disk read: every hart that ticked then spun until the read was done.

Only the boot hart needs its ticks while idle: they wake up the processes
that sleep until a given time (`sleep`). The other harts only get work
from a nudge. So an idle hart that isn't the boot hart now turns its
timer interrupt off (`sie.STIE`) while it waits, and on again once it has
the lock back. Linux calls this a "tickless" idle (`NO_HZ_IDLE`): an idle
processor isn't woken up just to find out it's still idle.

The effect, on 8 harts (on a computer with 4 cores), `time wc std.hob`,
which reads the disk, four times in a row:

| | |
|---|---|
| Before | 0.080 s, 0.137 s, 0.017 s, 0.061 s |
| After | 0.029 s, 0.016 s, 0.040 s, 0.031 s |

(On 2 harts: 0.006 s. Why 8 harts are still slower: see "Measuring on
QEMU", below.)

### What's left: the disk, with the lock

`spawn` reads the program from the disk. The disk driver waits for the
disk with the kernel lock held, so while a program is loaded, no other
hart can enter the kernel: not for a system call, not for a timer tick.
`bench` shows it with a program that does little but start:

```
hobby> bench hello
Hello from Hob!
copies  time       speed-up  busy  lock
     1  0.004 s      1.00    25%    0%
     2  0.007 s      1.14    39%   22%
     3  0.029 s      0.41    35%   30%
     4  0.032 s      0.50    78%   56%
```

The compiler too: it reads `std.hob` and the program, and writes its
output, through the kernel and the disk. On 3 harts:

```
hobby> bench hobc primes.hob
hobc: wrote primes (10868 bytes)
copies  time       speed-up  busy  lock
     1  0.069 s      1.00    33%    6%
     2  0.110 s      1.25    67%   33%
     3  0.324 s      0.63    80%   49%
```

A disk read should let go of the lock while it waits, as a process
waiting for a key does (it sleeps). But then two harts could use the disk
at once: the driver needs a lock of its own first. That's how a big lock
gets taken apart.

## Measuring on QEMU

QEMU runs each hart in a thread of your computer. As long as there are
fewer harts than cores, each hart gets a core. With as many harts as
cores or more, the harts, QEMU's own threads (which do the disk's work),
and everything else on your computer take turns, and the times jump
around. On a computer with 4 cores, `bench` on 4 harts gave a speed-up
between 2.3 and 3.8 for `burn`, from one run to the next; on 3 harts,
between 2.6 and 2.8. Even the disk gets slower: QEMU's thread that does
its work waits for a core. Reading `std.hob` takes 0.006 s on 1 to 3
harts, 0.010 s on 4, 0.030 s on 8. Measure with fewer harts than you
have cores: `make run SMP=3`.

## Testing

`tests/programs/hart_times.hob` checks the system call, on any board (`make
test` runs it on 4 harts, and on 1 with `TEST_SMP=1`): one entry per hart,
each id different, times that make sense, exactly one hart running the
program itself; 100 ms of work make the harts 100 ms busier; a short
table still gets the count; an address that isn't the program's is
refused.

`tests/harts.py` runs `bench` on 3 harts. Computing: a speed-up of 1.8 at
least with 3 copies, the harts busy, hardly any lock. System calls: the
harts wait for the lock (15% of their time at least), and the speed-up
is lower than computing's. A busy computer can spoil a measure: one that
misses gets a second try.

## The cost

| | |
|---|---|
| `proc.s` | `hart_entries`: ~50 lines; the idle path: forget nudges first, no ticks |
| `harts.s` | `H_UP`; `harts_nudge` wakes one hart (`nudged_harts`) |
| `syscall.s` | system call 29, `harts` |
| `std.hob` | `struct Hart`, `harts()` |
| `burn`, `bench` | ~100 and ~170 lines of Hob |

## Try it

```
make run SMP=3
hobby> bench burn
hobby> bench burn -k
hobby> bench hello
hobby> bench hobc primes.hob
```

Then `make run SMP=1`: `bench` has one hart, one copy. Then as many harts
as your computer has cores, and more: `make run SMP=8`.

### Exercises

- **top**: a program that prints, every second, each hart's busy and lock
  shares over that second, and what it runs. (`harts`, twice, a second
  apart.)
- **A disk that sleeps**: let `disk_request` sleep while it waits, on the
  disk's interrupt, without the kernel lock. Give the disk a lock of its
  own first (a spinlock, step 47). Then `bench hello` again.
- **Ticket lock**: step 48's exercise. With `bench burn -k` on 4 harts,
  does every copy finish at about the same time? (Print each copy's
  time: give each its own pipe.)
- **Staying put**: a process that gets a turn may get it on another hart
  than its last one. Its data is in the other hart's cache: on real
  hardware, that's slower. Make the scheduler prefer, for a hart, the
  process that ran there last. Can you measure it on QEMU?

## Next

That's the end of the harts' arc: they start, they run programs, and we
know what they're worth. The kernel lock is now the slowest part of the
kernel, and the measures say where to begin: the disk.
