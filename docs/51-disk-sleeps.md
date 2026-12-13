# Step 51: a disk that sleeps

**Goal:** let a process that waits for the disk give up its hart, and the
kernel lock, to the others. Until now it waited with both: on one hart,
nothing else ran meanwhile; on several, every hart that needed the kernel
waited too (step 49 measured it: the lock column of `bench`).

Now it **sleeps**, as a process waiting for a key does, and the disk's
interrupt wakes it up. On one hart, `cmp` of two files bigger than the
block cache together (1.25 MiB, read from the disk every time):

```
hobby> bench cmp big1 big2
the same (655360 bytes)
copies  time       speed-up  busy  lock
     1  0.299 s      1.00    28%    0%
```

The hart is busy 28% of the time (step 50: 99%). The other 70%, it waited
for the disk, with nothing to do. Give it something: with `burn` computing
in the background, and `cmp` reading the disk again and again meanwhile,

| One hart, `cmp big1 big2` without a break | Step 50 | Step 51 |
|---|---|---|
| `cmp big1 big2`, each time | 0.26 s | 0.27 s |
| `burn 3000000`, alone | 1.51 s | 1.69 s |
| `burn 3000000`, beside `cmp` | 8.30 s | 2.58 s |

`burn` gets the time `cmp` spent waiting, and `cmp` loses nothing. On
three harts (`bench`, 3 copies at once, the median of 5 runs):

| 3 copies on 3 harts | Step 50 | Step 51 |
|---|---|---|
| `bench hobc primes.hob`: time | 0.246 s | 0.227 s |
| ...waiting for the kernel lock | 45% | 28% |
| `bench cmp big1 big2`: time | 1.07 s | 0.58 s |
| ...waiting for the kernel lock | 65% | 13% |

(Timings on QEMU with 3 harts on a computer with 4 cores vary from one run
to the next by 20% or more: these are medians, of 5 runs and 3.)

That's the easy part: a few lines in `disk.s`. The hard part is what the
kernel lock was quietly doing.

## What the kernel lock protected

Since step 48, kernel code runs with the big kernel lock, and gives it up
only where it sleeps: for a key, a pipe, a child, a moment in time. Each
of those places was chosen. Between two of them, the code had the kernel
to itself, and a lot of it counts on that without saying so.

The file system, for instance. Writing a file (`fs_write`) takes free
blocks in the FAT (in memory), writes the data, the folder's entry, then
the FAT: a dozen disk writes, and between them, the file system is half
changed. Block 612 is taken, but no file says so yet. `fs_dirbuf` holds
a block of the folder, about to be changed and written back. If the
process sleeps at each disk write, and another one runs `fs_write`
meanwhile, it finds the same free block, or reads another folder into the
same `fs_dirbuf`. Two files share block 612, or a folder gets another's
entries.

So the disk can sleep only if the file system gets a lock of its own.

## A sleep lock

The kernel lock is a **spinlock**: who wants it while it's taken goes
round in a loop, on its hart, until it's free (step 48). That's right for
a lock held a few microseconds. Not for one held while the disk works, or
for a whole `cp`: the harts would spin instead of running programs. And a
spinlock can't be held while sleeping: the hart that holds it gives
itself to another process, which may want it too, and spins forever.

The file system's lock is a **sleep lock**: who wants it while another
process holds it **sleeps** until it's free. Its holder may sleep too,
with it. In `fs.s`:

```
fs_owner   the process that holds it, or 0
fs_depth   how many times it took it
```

```
fs_lock:
    ...
    ld      s0, H_PROC(tp)      # s0 = us
1:  la      t0, fs_owner
    ld      t1, 0(t0)
    beq     t1, s0, 3f          # Ours already: one level deeper.
    beqz    t1, 2f              # Free: ours.
    la      a0, fs_owner        # Someone else's: wait for fs_unlock, then
    call    sleep               # look again.
    j       1b
2:  sd      s0, 0(t0)
3:  (fs_depth + 1)
```

```
fs_unlock:
    (fs_depth - 1)
    if it's 0: fs_owner = 0, and wakeup(fs_owner)
```

The two variables need no protection of their own: only kernel code
touches them, with the kernel lock, and nobody sleeps between looking at
them and changing them. A sleep lock is built on the spinlock below it.

### Taken twice

`fs_depth` makes the lock **recursive**: a process that holds it can take
it again, and only the last `fs_unlock` lets it go. Why? Because the file
system calls itself: `fs_open_entry` calls `fs_write` to create the file.
And worse, through the back door: `ls > list.txt` runs `fs_list`, which
prints, and since step 36 what the shell prints goes into `list.txt`:
`fs_list` calls `file_put` calls `disk_write`. A lock that can't be taken
twice would wait for itself.

### Who takes it

Every way into the file system. Each public function of `fs.s` takes it,
the same way:

```
fs_read:
    la      t6, locked_read     # the function, which runs with the lock
    j       fs_locked           # take it, call t6, let it go

fs_locked:
    (save a0-a4)
    call    fs_lock
    (a0-a4 back)
    jalr    s0                  # (t6)
    (save a0-a4: what it returns)
    call    fs_unlock
    (a0-a4 back)
    ret
```

`locked_read` is the old `fs_read`, unchanged. Nine functions get two
lines each. The others:

- `file.hob`, the open files: reading and writing a file on the disk,
  opening one, closing one (the last block, the folder's entry). Not a
  pipe, a socket or the console. Holding the lock while waiting for a
  pipe would stop `cat notes.txt | wc` for good: `wc` waits for `cat`,
  with the lock, and `cat` waits for the lock.
- `proc_spawn`, which reads the program's file. All of it, not just the
  reading: it picks a free slot in the process table first, and the slot
  stays free until the end. If it slept between the two, another
  `proc_spawn` would pick the same slot.
- the shell's `sector`, which reads the disk itself.

And to make sure nothing was forgotten, `disk_read` and `disk_write` check
it:

```
disk_read:
    ...
    la      t0, fs_owner        # Do we hold the lock?
    ld      t0, 0(t0)
    ld      t1, H_PROC(tp)
    bne     t0, t1, .Lno_lock_panic
```

A way in that forgot the lock stops the kernel the first time it's used,
with "disk: used without the file system's lock": every test that touches
a file tests it. Without this check, it would corrupt the disk now and
then, when two processes happen to meet, on some other day.

## The disk sleeps

Now `disk_request` can sleep. It sends its request, then:

```
2:  (interrupts off)
    (has the device finished? used idx != last_used: 3f)
    la      a0, last_used       # The channel: what the interrupt changes.
    call    sleep
    j       2b
```

and the disk's interrupt wakes it up:

```
disk_handle_interrupt:
    (acknowledge it)
    la      a0, last_used
    j       wakeup
```

The interrupts are off between the check and the sleep, as for a key
(step 8): else the interrupt could come in between, and the wakeup would
be lost. With several harts, the check is safe for another reason too:
the interrupt is handled by the boot hart, which needs the kernel lock to
do it, and we hold it until `sleep` gives it up.

Until the scheduler starts, there's nothing to switch to: `disk_init` and
`fs_init` read the superblock and the FAT before `harts_start`. A flag,
`disk_sleeps`, set by `kernel.s` once every hart has a scheduler, says
which way to wait. Until then, the old way.

One request at a time still: every user of the disk holds the file
system's lock, so nobody sends a second request while the first sleeps.

## Waking up fast

The first version of this step slept, and woke, and on one hart with
`burn` running beside it, `cmp big1 big2` took 21 seconds instead of
0.26. Why?

The disk's interrupt arrives while `burn` runs, in user mode. The handler
calls `wakeup`: `cmp` is READY. Then it goes back to `burn`, which keeps
the hart until its time is up, at the next timer tick: up to 10 ms. `cmp`
gets its turn, asks for the next sector, sleeps, and waits for the next
tick again. 10 ms a sector, where the disk takes 0.1 ms.

So when a device's interrupt wakes a process up while a program runs, and
no hart is idle to take it, the program gives up the hart at once
(`trap.s`):

```
.Lexternal:
    sd      zero, H_WOKE(tp)    # (wakeup sets it: someone got ready,
    call    plic_handle_interrupt   # and no hart is idle)
    ld      t0, H_WOKE(tp)
    beqz    t0, .Ldone
    (from kernel code? .Ldone: it's never switched away from)
    call    yield
```

"No hart is idle" matters: the first try yielded whenever someone woke
up, and `harts.py` caught it. On two harts, `spin &` runs on hart 0 and
the shell sleeps, waiting for a key. A key comes: the shell is woken, hart
1 is nudged to take it, and hart 0 yields too. Hart 0, still holding the
kernel lock, picks the shell before hart 1 gets there: now `spin` waits in
line, and hart 1, which came for the shell, finds nothing and goes back
to sleep. An idle hart is better than taking one from a program.

`yield` is what the timer tick does: `burn` goes back in line, and
`cmp`, next in line, runs. A key typed while a program computes gets the
same treatment. Real kernels go further: their scheduler knows that a
process that sleeps a lot (it waits for the disk, for keys) wants the
processor briefly and often, and gives it priority.

## Two places that shared too much

The new test, three `cp` at once on four harts, found what the lock
didn't cover: two things shared by every process, used across a sleep.

**The file's name.** A system call copies the name from the program's
memory into the kernel (`copy_name`, step 7): into `name_buf`, one buffer
for everybody. Process A copies `copy1`, waits for the file system's
lock, sleeps; process B copies `copy2` into the same buffer; A wakes up
and writes into `copy2`. In the test, a file went missing and another
held the wrong copy. Now each system call keeps the name on its own stack,
the process's kernel stack: 128 bytes more in its frame.

**What a new process gets.** Before `proc_spawn`, the shell and
`spawn_program` set aside the new process's descriptors (`file_spawn`), its
group (`proc_set_group`), its name in the root (`root_path`). If the next
`proc_spawn` sleeps, another spawn could replace them. So the file
system's lock is taken before setting them aside, until they're set back:
`proc_spawn` takes it anyway, and the second spawn waits for it before it
touches anything.

And a third, found by reading: the shell's `ls > list.txt` captures what
the kernel prints into `list.txt`. While `ls` sleeps for the disk, another
process may print: "[cp (pid 3) exited with code 0]", or a program writing
to the terminal. Into `list.txt`. Now the capture takes only what the
process that set it prints (`capture_proc`, `files.s`).

That's the price of finer locks, and why kernels started with a big one:
every sleep is a place where the world may change, and every global
variable has to be looked at again.

## The address space, after a sleep

`proc_spawn` loads the program with the program's page table (step 8):
it switches `satp` to the new table, copies the file to 0x40000000, and
switches back. Now the copy can sleep, in the middle. When the process
gets its turn again, its hart's scheduler gives it its own page table
(`P_SATP`), not the one it was using. So `schedule` keeps `satp` and puts
it back when it returns:

```
    csrr    t0, satp            # The page table we use now.
    sd      t0, 0(sp)
    ...
    call    context_switch
    ld      t0, 0(sp)           # Back to it.
```

## What's left

The kernel lock is still everyone's: `bench hobc primes.hob` waits for it
28% of the time. Every system call takes it, whatever it does: a `write`
to a pipe, an `sbrk`, an `uptime`. Step 52: system calls that don't need
it.

## Testing

`tests/sleeps.py` boots a disk with `big1` and `big2`, the same 640 KiB,
and `mid1` to `mid3`, 160 KiB each, `mid3` with one byte changed:

- on one hart, `bench cmp big1 big2`: the hart busy less than 70% of the
  time (step 50: 99%);
- `time cmp big1 big2` alone, then with `burn` in the background: less
  than 3 times longer (without the `yield`: 70 times);
- on four harts, `cp mid1 copy1 &`, `cp mid2 copy2 &`, `cp mid3 copy3 &`
  and `cmp big1 big2` at once; then each copy compared with its original,
  `copy1` with `copy3` (they differ at byte 150000), and `copy2` and
  `copy3` read on your computer from `disk.img`;
- `cp big1 killed &`, killed at once: the lock is given back, a file is
  written and read afterwards;
- `cat big1 | wc`: a pipe from a file, no deadlock.

With the kernel of step 50, the first check fails; without the `yield`,
the second. And all the other tests run with the check in `disk_read`.

## The cost

| | |
|---|---|
| `fs.s` | `fs_lock`, `fs_unlock`, `fs_locked`; the public functions through it |
| `disk.s` | the sleep, the wakeup, the lock checked |
| `file.hob`, `spawn.hob`, `cmdline.hob` | the lock around disk files and spawns |
| `proc.s` | `proc_spawn` with the lock; `schedule` keeps `satp`; `H_WOKE` |
| `trap.s` | `yield` after an interrupt that woke someone |
| `syscall.s` | names on the stack |
| `uart.s`, `files.s` | the capture: the shell's output only |

## Try it

```
make run
hobby> bench hobc primes.hob
hobby> cache
```

Then the same with step 50's kernel (`git checkout`, the README's table):
the lock column. And on one hart (`make run SMP=1`), `burn 3000000 &`,
then `time hobc primes.hob` while it runs.

### Exercises

- **Who waits**: show in `ps` the processes sleeping for the disk ("disk")
  and for the file system's lock ("fs lock"). Catch one with `ps` while
  three `cp` run.
- **Finer still**: one lock for the FAT, one per open file. Which
  functions need which? (Linux has a lock per file, per folder, and for
  the block allocator.)
- **Priority**: give a process woken by the disk or a key a turn before
  the others in line, and measure `burn` and `cmp` again.
- **No yield**: take the `yield` out of `.Lexternal`. Run `burn 3000000 &`
  then `time cmp big1 big2` on one hart. How many seconds per sector?

## Next

Step 52: system calls without the big lock.
