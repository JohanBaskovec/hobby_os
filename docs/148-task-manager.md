# Step 148: a task manager

**Goal:** Processes, the window desk opens when it starts (step 102),
becomes a task manager. Next to each process's memory, a CPU column:
how much of a hart it had in the last second. A click (or the arrows)
chooses a row; End Process, or Delete, ends it. Under the table, the
totals: "5 processes, CPU 26%".

```
PID  Name        State     CPU   Memory
0    shell       sleeping  0%    0 KiB
1    desk        running   2%    240 KiB
2    processes   running   1%    104 KiB
3    hang        running   97%   112 KiB
```

Three parts: the kernel counts each process's time; std's `Process`
carries it to the program; desk ends a process for Processes, which
can't end it itself.

## The kernel counts

Since step 49, each hart counts the time it ran processes, `H_BUSY`:
when a process gives the hart back, `hart_scheduler` adds the length of
its turn, from `H_START` (set when the turn began) to now.

That same subtraction is the process's time. So each process gets a
counter of its own, `P_CPU`, added to at the same place:

```
rdtime  t0                  # Count the time it had us.
ld      t1, H_START(tp)
sub     t0, t0, t1
ld      t1, P_CPU(s0)       # (Step 148: the process's time too.)
add     t1, t1, t0
sd      t1, P_CPU(s0)
ld      t1, H_BUSY(tp)
add     t1, t1, t0
sd      t1, H_BUSY(tp)
```

It's in the process's record, after the others: `P_CPU` is 976 and
`PROC_SIZE` 984 now. `spawn` and `fork` set it to 0: a slot used again
starts from nothing.

A turn counts once it's over. A process that never gives its hart back
(one spinning, as `hang` does: only the timer takes the hart from it,
and the timer's interrupt ends the turn too) is counted every 10 ms or
so. But to be exact, `proc_entries` adds the turn going on: if a hart
runs the process now (`P_HART` isn't 0), the time since that hart's
`H_START`. That's always true of the caller itself.

## What a program sees

`processes(table)` (system call 28) copies one entry per
process: std's `Process`. It has a new field at the end:

```
struct Process {
    ...
    memory: i64,                        // (step 73) its pages, in KiB
    cpu: i64,                           // (step 148) its time on the
}                                       // harts, in all: microseconds
```

`PS_SIZE` goes from 64 to 72 bytes, in `proc.s` and in `syscall.s`
(which checks the room the program gave). The time counter ticks at 10
MHz: the kernel divides by 10, and the program gets microseconds.

Every program that asks for processes (`ps`, the Terminal's jobs,
`bench`, the tests' programs) is compiled again with the new std: their
tables have entries of the new size. That's the price of a structure
shared between the kernel and programs: both sides change together.

## The CPU column

A total since the process started says little; what matters is now.
So Processes measures each second: the table, and the time. Each
process's CPU is what its counter grew since the last measure, over
the time between them:

```
busy[i] = clamp((table[i].cpu - was_cpu[j]) * 100 / elapsed, 0, 100);
```

`was_cpu[j]` is the same process's counter, last time: found by its
PID (a process that started since has none yet, and shows no number).
100% is one hart, all the time. The status line's total is divided by
the harts: with four, a process spinning on one is 25% of the
computer.

## Ending one

The kernel's `kill` (step 105) only ends a process's descendants. desk
starts the programs in windows, so they're its children, and
Processes' siblings: Processes can't end them.

So it asks desk, with a new request, `REQUEST_END` and a PID
(`window_end_process`). desk kills it; if it's a client of its own, it
first marks it ended by us, so no "it stopped answering" notice
follows (step 109). desk does nothing more: whether the process is
gone, Processes sees on its next measures. Gone: "Ended hang". Still
there after three: "hang can't be ended from here" (the shell, say,
desk's parent).

## The test

`tests/screen.py`'s `test_task_manager` starts `desk hang`. `hang`'s
row is the fourth. A click in its window makes it spin: its CPU,
between 50 and 100%. A click on its row chooses it (white on blue);
End Process: "Ended hang" in the status, and the row is gone. desk
leaves as usual, with no notice.

## What's next

That's the last step of the plan: the desktop works by the keyboard
and by right clicks, has a picture behind it, and shows what each
process costs. Ideas from here: Processes ending a whole tree at once,
sorting its table by a column, a graph of the CPU over the last minute,
or a priority, set from its menu, that the scheduler respects.
