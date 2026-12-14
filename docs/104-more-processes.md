# Step 104: room for more: 32 processes, 32 descriptors

**Goal:** the desktop was about to run out of room. The process table
had 8 slots since step 8. With the shell, desk and Processes in three of
them, there was room for 5 programs in windows, and desk itself kept
only 6. Now:

| | before | now |
|---|---|---|
| processes (`MAX_PROCS`, proc.s) | 8 | 32 |
| descriptors a process has (`FD_COUNT`, file.hob) | 16 | 32 |
| `poll`, descriptors at once | 16 | 32 |
| open files in the kernel (`FILE_COUNT`, file.hob) | 64 | 128 |
| desk's programs (`CLIENTS`) | 6 | 12 |
| desk's windows (`MAX_WINDOWS`) | 8 | 16 |

```
hobby> desk greeter greeter greeter greeter greeter greeter greeter greeter calculator editor &
hobby> ps
  PID  STATE      MEMORY  NAME
    0  hart 0         0K  shell (kernel)
    1  ready        120K  desk  (background)
    2  sleeping      68K  processes
    3  sleeping      46K  greeter
  ...
   10  sleeping      46K  greeter
   11  sleeping      52K  calculator
   12  sleeping     132K  editor
```

That's 13 processes, and 12 buttons on the taskbar: each gets narrower
(`task_button` divides the room by the number of windows).

## Why the limits were small

Every limit here is a fixed-size table, and that was deliberate. The
kernel has no `malloc`. Its tables are reserved at build time
(`proc_table: .space PROC_SIZE * MAX_PROCS`), so the kernel can never
fail to find room for its own bookkeeping, and the first lessons stayed
simple: a process is an index in an array.

The price is a limit you can hit. Linux allocates its `task_struct`s
as it needs them; its limit (`pid_max`, `ulimit -u`) is a policy, not
the size of an array.

## What it costs

- **The process table**: a slot is 968 bytes now (840 with 16
  descriptors, plus 16 more of 8 bytes). 32 of them is 31 KiB, against
  6.7 KiB before.
- **Each process's kernel stack** is a page taken when it starts, not
  before. A slot that's never used costs only its 968 bytes.
- **The Files**: 656 bytes each, mostly a pipe's or a line's buffer
  addresses. 128 is 82 KiB.
- **Shared memory** (step 98): each region keeps where each slot has it
  mapped (`at: [MAX_PROCS]i64`), so a region grows from 96 to 288
  bytes, and the 32 regions to 9 KiB.
- **The scheduler** looks at every slot for the next ready process: 32
  instead of 8 loads, at each tick, on each hart. That's still nothing
  next to a context switch.

Memory isn't the limit, either. Each resizable window shares
1016 x 711 x 4 bytes (2.8 MiB) with desk, so desk's 11 regions above
take 7766 pages, 30 MiB of the machine's 128. `mem` shows them:

```
Pages        23063 free of 31358  (90 MiB free)
Shared       11 regions, 7766 pages
```

## Five copies of a number

`MAX_PROCS` is written in proc.s, and again in three Hob files of the
kernel: check.hob, share.hob and fault.hob. hobc -k writes the Hob
files' structures as a .inc for the assembly (step 69), but not their
constants, so each file still says how big the table is. All four
changed together, and the tests that fill the table caught a missed
one at once: `spawning` starts programs until there's no slot left
(29 now: 32, less the shell, itself and one that naps), and `fork`
forks until it can't.

The same goes for `poll`'s limit, in syscall.s (`li t1, 32`) and as a
`[FD_COUNT]` array in file.hob.

## desk's descriptors

desk needs two pipes for each program: it reads the program's requests
and writes its events. That's 2 descriptors a program, plus 0, 1 and 2,
so 16 descriptors had room for 6 programs. With 32, 12 programs take 24
of them, and `poll` waits on all 12 request pipes at once (its limit is
32 too).

## Tests

- `programs/spawning`: 29 programs started before "too many programs
  running".
- `programs/fork`: room for 32 forks.
- `programs/many_fds`: 14 pipes and a file fill 32 descriptors; `poll`
  on 32, and 33 refused. One write wakes bits 4 and 18 (the fifth pipe
  is in the list twice); the third pipe's end wakes bits 2, 16 and 30.
- `programs/files`, `programs/folders`: 28 files, then 14 pipes, before
  the descriptors run out.
- `tests/screen.py`: desk with 8 greeters, the Calculator and the
  Editor, from the serial port in the background: `ps` shows them all,
  `mem` 11 shared regions; `kill` desk, and all 10 end (they read the
  end of their events, step 103).

## Exercises

- **One number**: make hobc -k write a Hob file's constants to its
  .inc too, and have proc.s take `MAX_PROCS` from there.
- **Grow on demand**: keep the File table in pages taken as needed: a
  page holds 6 Files. What does `file_get` become?
- **Per-user limits**: a program that forks in a loop takes every slot
  (try it: the shell can still `kill`, because it is slot 0). Limit the
  programs one group can have.

## Next

A terminal: the shell, in a window.
