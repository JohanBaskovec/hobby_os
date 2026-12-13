# Step 52: system calls without the big lock

**Goal:** let the system calls that don't need the big kernel lock run
without it. Since step 48, every trap from a program takes the lock
first: one system call at a time, for all the harts, whatever the call.
Asking the time waits behind a hart that gives another program memory.

Three calls now skip it: `uptime`, `sbrk` and `getcwd`. On three harts,
three copies at once (`bench`, the median of 5 runs):

| 3 copies on 3 harts | Step 51 | Step 52 |
|---|---|---|
| `bench hobc primes.hob`: waiting for the lock | 26% | 2% |
| ...speed-up | 1.11 | 1.42 |
| `bench burn -m` (`sbrk`): waiting for the lock | 33% | 3% |
| ...speed-up | 1.65 | 2.35 |
| `bench burn -k` (`uptime`): waiting for the lock | 38% | 0% |
| ...speed-up | 1.02 | 1.51 |
| ...one copy alone | 0.81 s | 0.62 s |

(Each measure on a fresh boot: see below for why.)

## Where the lock's time went

Step 51 left compiles waiting for the lock a quarter of the time, and the
disk wasn't the reason any more: it sleeps. What, then? A few lines of
instrumentation, for one measure and then thrown away, timed each system
call of `hobc primes.hob` in `syscall_handle`, by number:

```
call         how many   time (µs)
1 write          5        227
3 read_file      4        150
4 write_file     1      36488     (mostly asleep: the disk, 88 requests)
6 sbrk          13      17159
```

(The second compile after booting; the first one's `sbrk` took 0.6 ms in
all, and we didn't find out why.) `write_file` takes long, but it sleeps
for the disk, without the lock (step 51). `sbrk` doesn't sleep: 17 ms, all
of it with the lock held, while the other harts wait. What does it do? For
each page of the program's new memory:

- `page_alloc`: take a page from the free list, and fill it with zeros
  (512 stores), so the program never sees what an earlier one left there;
- `vm_map_page`: put it in the program's page table.

None of that is shared with another hart, except the free list.

## Who needs the lock

A system call can do without the lock if nothing it touches can be
touched by another hart at the same time:

- `uptime` reads the time counter. Nothing else.
- `getcwd` reads the program's current folder, in its own slot. Only
  `chdir` changes it, and only the program itself calls `chdir`: not at
  the same time, it has one hart.
- `sbrk` changes the program's page table and its heap's end, both its
  own, and takes pages from the page allocator: shared, but that needs
  only a small lock of its own.

And all the others can't:

- anything that sleeps (`getc`, `sleep`, `wait`, a pipe) or wakes someone
  up: the scheduler's table (states, channels) is the lock's;
- the open files, the file system, the console (two harts writing to the
  UART at once mix their letters), the network;
- `processes` and `harts` read tables that other harts change.

So the list is short. Taking the big lock apart, Linux went the same way:
first the calls that touch nothing shared, then a lock for each part of
the kernel, one part at a time, over fifteen years.

## The page allocator's lock

`page.s` gets a spinlock, `page_lock`, as step 47's: a word that
`amoswap` sets to 1, while another hart that wants it goes round.

```
page_alloc:
    call    page_lock_take
    (take the first page of the free list, count it)
    call    page_lock_give
    (fill it with zeros)
```

It's held for a few instructions: the zeros come after, without it. The
page is ours as soon as it's off the list.

Interrupts are off while it's held (`page_lock_take` turns them off,
`page_lock_give` puts them back as they were). Otherwise: this hart holds
it, an interrupt comes, and its handler wants a page. It spins, waiting
for the lock, which this hart will give back... once the handler is done.
It never is. A hart deadlocked with itself.

Is the lock needed? Two harts taking a page at once both read `free_list`,
both get the same page, and both write the same next page back. Without
it, `bench burn -m 1000` on 8 harts says:

```
burn: a new page that isn't empty
burn: out of memory
bench: the command failed (exit code 1)
```

and the next one never ends: the list is broken.

## Running without the lock

`trap_entry` takes the lock when a trap comes from a program. Now, before
it, it asks `syscall_unlocked`, in `syscall.s`:

```
    csrr    t0, scause
    li      t1, CAUSE_USER_ECALL
    bne     t0, t1, 5f          # Not a system call: the lock.
    mv      a0, sp
    call    syscall_unlocked
    bnez    a0, .Lback_unlocked # Done, without it: back to the program.
5:  call    kernel_lock
```

```
.equ LOCK_FREE,         0x400060    # Bits 5, 6 and 22: uptime, sbrk, getcwd

syscall_unlocked:
    ld      t0, F_A7(a0)        # Its number: a bit of LOCK_FREE?
    (no: a0 = 0)
    (yes: sepc + 4, syscall_handle, a0 = 1)
```

`.Lback_unlocked` is in `trap_return`, just after its `kernel_unlock`:
the way back skips giving back a lock that was never taken.

Interrupts stay off all along, as the CPU set them for the trap: their
handlers need the lock, which we don't have.

One thing the locked way does that this one doesn't: on the way back to a
program, `trap_handler` checks whether it was killed (Ctrl-C, `kill`). A
program that only calls `uptime` in a loop doesn't pass there any more...
except at its next timer tick, like a program that never calls the kernel
at all. It still stops within 10 ms.

## burn, three ways

`burn` (step 49) gets two more kinds of work, to see the difference:

```
burn -k [n]     uptime, n times (1000000): without the lock now
burn -l [n]     processes, with room for none, n times (300000): with it
burn -m [n]     sbrk, a page at a time, n pages (2000: 8 MiB)
```

`-m` also checks the memory: each new page must come empty, and it fills
each with numbers of its own, checked again at the end. A page given to
two programs at once would show. `tests/harts.py` runs it on every hart at
once, on boards of 1 to 8.

One trap: run `bench burn -m` just after `bench hobc primes.hob`, and the
copy alone takes three times as long as usual, so the speed-ups come out
at 5 or 6. Copies that run later aren't slowed down, and neither is a
fresh boot. It's the pages the compiles just gave back: filling them is
slow, once. Probably QEMU, which keeps an eye on the memory that held code
it translated, to throw the translation away when that memory changes. We
didn't dig further: measure on a fresh boot.

```
hobby> bench burn -l
burn: 300000 system calls, in 0.257 s
copies  time       speed-up  busy  lock
     1  0.259 s      1.00    33%    0%
     2  0.589 s      0.87    63%    9%
     3  0.801 s      0.97    92%   33%
hobby> bench burn -k
burn: 1000000 system calls, in 0.575 s
copies  time       speed-up  busy  lock
     1  0.579 s      1.00    33%    0%
     2  0.915 s      1.26    57%    0%
     3  1.100 s      1.57    94%    0%
```

`-l` as before: three copies no faster than one. `-k` waits for nothing
now, and one copy alone is faster too (no lock to take and give back,
those `amoswap`s cost). But three copies still aren't three times as fast.
Not because of our kernel: its harts are busy, and wait for no lock. It's
QEMU, which takes longer for a trap when several harts run: with
`getcwd` instead of `uptime`, the speed-up is 2.0. On real hardware, a
system call that shares nothing goes as fast on each core as on one.

## What's left

Compiles hardly wait for the lock any more, but three still don't go
three times as fast as one: their harts are busy only half the time.
They wait for the disk, and for each other at the file system's lock:
one `write_file` at a time, while the disk works. Finer locks for the
file system (one per file, one for the FAT), and a disk that takes more
than one request at a time, would be the next steps.

The kernel lock itself is still there, for everything else. Linux needed
until 2011 to remove the last of its own.

## Testing

`tests/harts.py`, on 3 harts, measured: `bench burn -l` still waits for
the lock (15% at least) and goes slower than computing; `bench burn -k`
doesn't wait for it (5% at most); `bench burn -m` hardly (10% at most).
And on each board (1, 2, 4, 8 harts), `bench burn -m 1000`: up to 6
copies at once (the process table's room), each with its own empty pages.

## The cost

| | |
|---|---|
| `page.s` | `page_lock`: taken and given in `page_alloc` and `page_free` |
| `syscall.s` | `LOCK_FREE`, `syscall_unlocked` |
| `trap.s` | asks it before `kernel_lock`; `.Lback_unlocked` |
| `burn.hob` | `-l`, `-m` |

## Try it

```
make run
hobby> bench burn -k
hobby> bench burn -l
hobby> bench burn -m
hobby> bench hobc primes.hob
```

### Exercises

- **More calls**: `harts` reads every hart's record, which the harts
  change. Without the lock, what could a program see? Does it matter for
  `bench`? Try it.
- **The console**: give the UART a spinlock of its own (with interrupts
  off), and let `write` to the terminal run without the big lock. What
  else does `write` touch? (The screen, `display.s`; the shell's capture.)
- **Who waited**: count, per system call, how long its hart waited for the
  lock (`H_WAITED` before and after). Which calls are worth freeing next?
- **Per-hart pages**: give each hart a small list of free pages of its own,
  refilled from the shared one 16 at a time. `page_lock` is then taken
  once per 16 pages. Measure `bench burn -m` on 8 harts.

## Next

That's the end of the big lock's arc: 50, a cache; 51, a disk that sleeps
and a lock for the file system; 52, system calls that skip the lock.
