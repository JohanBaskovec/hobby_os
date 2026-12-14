# Step 98: memory that processes share

**Goal:** two processes with the same memory: what one writes, the other
reads, at once, with no copying.

```
a: []u8, err: i64 = share(42, 10000);   // the region with key 42: 3 pages
a[0] = 7;                               // another process that shares 42
                                        // reads 7 there
unshare(a);
```

This is the first of six steps that make desk's programs (the
Calculator, the Editor...) programs of their own, processes, instead of
parts of desk. A program will draw its window's inside in memory that
it shares with desk, and desk will copy it to the screen. A window
maximized is 3 MiB of pixels: too much to send through a pipe each
time it changes. Shared, it isn't sent at all.

## Until now, nothing was shared on purpose

Each process has its own page table: the same address, 0x40001000, is
another page in each. That's what keeps processes from reading or
breaking each other's memory, and it's been so since step 7.

Two things were shared already, but not as memory to talk through:

- the screen's pixels (step 33): the kernel's framebuffer, mapped into
  the one program that has the screen, with a mark, `PTE_SHARED`, so
  that when the program ends its pages aren't freed as if they were its
  own;
- the pages of a program's file, between copies of the program (step
  75), and all of a parent's pages after `fork` (step 87). But those are
  copied as soon as one of them writes: copy on write. Sharing them only
  saves memory. Nobody sees anybody's writes.

## Keys

Two processes need a way to say "the same memory". Here, a number: the
KEY. The first process to share a key makes the region, zeroed. Every
other process that shares that key gets the same pages, mapped in its
own memory.

That's how System V Unix did it (1983): `shmget(key, size)`, then
`shmat` to map it. Two system calls here:

| | | |
|---|---|---|
| 36 | `share(key, size)` | the region with this key, in the caller's memory: its address |
| 37 | `unshare(address)` | not in the caller's memory any more |

In std.hob, `share` gives a slice, the region's bytes:

```
fn share(key: i64, size: i64) -> ([]u8, i64) {
    none: []u8;
    address: i64 = syscall(SYS_SHARE, key, size, 0, 0);
    if address < 0 {
        return none, address;
    }
    return (address as *u8)[0..size], 0;
}
```

A program that wants pixels makes it a `[]u32` the way gfx.hob makes the
screen one: `(memory.ptr as *u32)[0..width * height]`.

Keys have a weakness: anyone who knows a key, or guesses it, can share
the region. System V added permissions, as a file has. Later systems
pass the memory itself: a file descriptor that stands for it, which a
process hands to the one it means it for, and nobody else can name it.
That's what Linux's window systems do, and an exercise here.

## Where a region goes

Each process has a region at its own address, in a part of its memory
nothing else uses: between the screen's pixels and the stack.

```
0x40000000  the program's file, then its heap
0x60000000  the screen's pixels, for the program that has it (step 33)
0x64000000  SHARE_BASE: regions, one after the other
    ...
0x7f000000  SHARE_END
0x7f700000  the stack's guard, then the stack (step 73)
```

Two processes sharing a key usually have it at different addresses:
each takes the next free one in its own memory. So a region can't hold
pointers that both follow. Offsets work.

## The table

share.hob, a part of the kernel in Hob (step 30), keeps a table of the
regions. Its state is in proc.s's `.bss`, as file.hob's table is in
files.s: a part of the kernel in Hob has no globals.

```
struct Region {
    key: i64,                           // 0: a free place in the table
    pages: i64,                         // how many
    lists: [LISTS]i64,                  // the pages' addresses, LIST a page
    at: [MAX_PROCS]i64,                 // where each slot has it, or 0
}
```

The pages aren't next to each other: `page_alloc` gives one page at a
time, from anywhere. So a region keeps a list of its pages, in pages of
its own: one holds 512 addresses, two hold 1024, 4 MiB. The screen is
3 MiB: a window can be as big as the screen.

`at` says who has the region: for each of the 8 slots of the process
table, the address it's at there, or 0. There's no count to keep right.
A region nobody has is freed: its pages, its lists, its place in the
table. That happens when the last process that had it unshares it, or
ends.

## Mapping it

Sharing a region is writing its pages into the caller's page table:

```
fn region_map(r: *Region, address: i64) -> bool {
    root: i64 = proc_pagetable();
    for i: i64 in 0..r.pages {
        entry: i64 = vm_walk(root, address + i * PAGE, 1);
        if entry == 0 {
            region_unmap_pages(r, address, i);
            return false;
        }
        *(entry as *i64) = (region_page(r, i) >> 12) << 10 | PTE_R | PTE_W | PTE_U | PTE_V
                           | PTE_A | PTE_D | PTE_SHARED;
    }
    vm_flush();
    return true;
}
```

`vm_walk(..., 1)` makes the page tables that are missing, and may run out
of memory doing it: then what was mapped is taken back, and `share` says
so. (`vm_map` would panic: it's for the kernel's own mappings, which
must work.)

The mark is the screen's, `PTE_SHARED`, and does the same two things:

- when a program ends, `vm_free_user` (vm.s) doesn't free those pages:
  they aren't its own. `share_exit` has already said it doesn't have the
  region any more, and freed it if it was the last;
- `fork` doesn't give them to the child (step 87: `fork_pages` skips
  them). The child shares the key itself if it wants the region.

## The end of a process

`proc_exit` calls `share_exit` after closing the process's files:

```
call    files_exit          # Close its files (step 35): that may write
call    exe_exit            # to the disk, so it comes first. Its file's
                            # blocks too, if they were kept (step 74).
csrrci  s1, sstatus, SSTATUS_SIE    # Its shared memory (step 98): the
la      a0, share_table             # last one to have a region frees
call    share_exit                  # it. (Interrupts off, as for
...                                 # share.)
```

`proc_exit` runs however a process ends: `exit`, a crash, Ctrl-C,
`kill`. A region can't be left behind by a program that didn't clean up.

## Harts

Four harts may share and unshare at once (step 52 took away the lock
the whole kernel had). The table has a lock of its own, taken with
`spin_lock` (harts.s), and `defer` gives it back on every way out:

```
spin_lock(&s.lock as i64);
defer spin_unlock(&s.lock as i64);
```

A spin lock mustn't be held by a process that's switched out: another
process on the same hart could then spin forever, waiting for a lock
whose holder can't run. So the system calls run with interrupts off
(`with_interrupts_off` in syscall.s), as the page allocator's lock does.
Nothing in `share` sleeps.

## The shell's `mem`

`mem` has a new line:

```
Shared       1 regions, 3 pages
```

## Tests

- `tests/programs/share.hob`: a region zeroed; the same address when a
  process shares a key twice; a parent and its child (`fork`) writing
  and reading each other's bytes; another key, other pages; `unshare`,
  twice (the second is an error); a key nobody has any more, made again,
  zeroed; key 0, and more than 4 MiB, refused.
- `tests/shell.py`, with `tests/shell/hold.hob` (share a key, then
  sleep): a region freed as its program ends; two holders of a key, one
  region; one killed, still there; both, freed; Ctrl-C, freed.

## Try it

```
hobby> mem
...
Shared       0 regions, 0 pages
```

Write a program that shares a key and writes a counter there, once a
second; and another that prints what's there. Run the first in the
background (`&`).

### Exercises

- **Descriptors**: `share` without a key: it gives a file descriptor;
  `map(fd)` maps it. A child started by `spawn` gets it as its input,
  say. Who can share the memory now?
- **Read-only**: a third argument, so a process can map a region it may
  only read. A window server reads its programs' pixels and never
  writes them.
- **Holes**: a process that shares and unshares again and again runs out
  of room between SHARE_BASE and SHARE_END: an unshared region's
  addresses are never used again. Reuse them.

## Next

More room: 16 file descriptors instead of 8, and gfx.hob drawing into any
memory, not only the screen.
