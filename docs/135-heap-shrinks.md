# Step 135: the kernel takes memory back

**Goal:** since step 134 programs give memory back, but only to their own
heap: the next `alloc` can use it, other programs can't. A program that
once opened a big file keeps its pages until it exits. Now a big free
block at the end of the heap goes back to the kernel, and `ps` sees the
program shrink:

```
sh> ps
  PID  PARENT  STATE      MEMORY  NAME
    7       5  sleeping     412K  editor          /big.txt open
sh> ps
    7       5  sleeping     216K  editor          /hello.txt in its place
```

## sbrk, the other way

Since step 7, `sbrk(n)` makes the heap n bytes longer: the kernel maps
new pages, zeroed, and returns where they start. Unix's `sbrk` (and
`brk`) also take a negative n: the heap gets shorter, and the pages past
its new end go back. hobby_os's does too, now.

```
proc_sbrk:
    ...
    add     s1, s0, a0          # s1 = new end
    bltz    a0, .Lsbrk_shrink
    ...
.Lsbrk_shrink:                  # Smaller (step 135):
    bgeu    s1, s0, .Lsbrk_fail # (wrapped around)
    ld      t0, P_HEAP(s3)      # not below the heap's start.
    bltu    s1, t0, .Lsbrk_fail
    ...                         # s2 = the first page wholly past the new
    call    heap_unmap          # end: from there on, given back.
    sd      s2, P_MAPPED(s3)
    sd      s1, P_BRK(s3)
```

Two things to check:

- **Not below the heap's start.** Below it are the program's own file
  and its globals. The kernel didn't remember where the heap started:
  `P_BRK` moved on. A process has a new field, `P_HEAP`, set when the
  program starts (a fork copies it).
- **Only whole pages.** The page that holds the new end stays: the heap
  still uses its start.

`heap_unmap` (in fault.hob, as Hob) goes through the pages, from the
first one wholly past the end to `P_MAPPED`, the end of what was mapped:

```
fn heap_unmap(from: i64, to: i64) {
    root: i64 = proc_pagetable();
    page: i64 = from;
    while page < to {
        entry: i64 = vm_walk(root, page, 0);
        if entry != 0 && (*(entry as *i64) & PTE_V) != 0 {
            e: i64 = *(entry as *i64);
            memory: i64 = (e >> 10) << 12;
            if (e & PTE_W) != 0 || sharers(root, page, memory) == 0 {
                page_free(memory);
            }
            *(entry as *i64) = 0;
        }
        page += PAGE;
    }
    vm_flush();
}
```

The page leaves the program's page table in any case. It goes back to
the kernel's list of free pages unless another program has it too. Since
fork (step 87) a child gets its parent's pages, copy on write: neither
may write them, and the first to write gets a copy. A page without W may
be the parent's too, then: `sharers` asks the other page tables, as
`vm_free_user` does when a program exits. A page with W is the program's
alone.

Then `vm_flush`: each hart keeps a cache of the page table's answers,
the TLB. Without `sfence.vma`, the program could go on using a page
that's now someone else's.

## With the kernel lock

Since step 52 `sbrk` runs without the big kernel lock: it only touched
the program's own page table, and pages from the page allocator (which
has its own lock). Giving back reads other programs' page tables
(`sharers`), which other harts may be changing. So `syscall_unlocked`
lets a negative `sbrk` through to the locked path, as `getcwd` does when
its buffer's pages aren't there yet:

```
    li      t1, SYS_SBRK        # sbrk giving memory back (step 135) asks
    bne     t1, t0, 3f          # whether other programs have its pages
    ld      t1, F_A0(a0)        # (fork): it reads their page tables. With
    bltz    t1, 1f              # the lock.
```

Growing is still lock-free: `bench burn -m` (step 52) measures it.

## When std gives back

`free` joins a block with its free neighbours (step 133). If the block
it ends up with is the last one in the heap, just before the end fence,
and it's big, std gives most of it back: `_heap_trim`.

```
    _heap_trim(_heap_free_block(b, size, HEAP_DIRTY));
```

- **Big:** 128 KiB at least (`HEAP_KEEP + HEAP_GROW`).
- **Not all of it:** `HEAP_KEEP`, 64 KiB, stays. A program that frees a
  block and takes another of the same size right after (a picture after
  a picture) would otherwise give pages back and ask for them again each
  time. Between keeping 64 KiB and needing 128 KiB to give anything
  back, there's room: freeing and taking back the same block doesn't go
  back and forth to the kernel.
- **Only whole pages,** from the end.
- **Only if the heap's end is the end of the program's memory.** A
  program can call `sbrk` itself (`burn -m` does): then what's past std's
  heap isn't std's to give. `sbrk(0)` says where the end is now.

Then a new fence at the new end, and the free block is shorter.

Only `free` trims, not `_heap_grow`. The heap grows when `alloc` finds
no block big enough: the new free block is at the end and big, and
trimming it there would give back what `alloc` is about to use; `alloc`
would grow the heap again, and again. That's what happened first: the
kernel stopped asm with a stack overflow, `try_alloc` calling itself
for ever.

## The Editor, again

text.hob's `_fit` (step 134) took the new room, then gave back the old
one. Opening a small file after a big one: the small room was taken
first, from the free bytes at the end of the heap, after the big room.
The big room, given back, was then in the middle: no longer at the end,
nothing to give back. Now, when the new room is smaller, the old one is
given back first: it joins the free end, the heap shrinks, and the small
room comes from what's kept.

Which shows something about allocators: where a block is matters as much
as its size. A long-lived block at the end of the heap holds everything
before it. Real allocators put big blocks elsewhere: glibc gives blocks
of 128 KiB or more their own pages (`mmap`), so that freeing one always
gives them back. hobby_os has no `mmap` for programs yet.

## Tests

- `programs/heap_shrink.hob`: 1 MiB taken then given back: `sbrk(0)` says
  the heap is 64 KiB again; taken again, it's all zeros (new pages); 40
  blocks given back in a mixed order: the heap shrinks once the last one
  is back. `sbrk` below the heap's start: -1.
- `programs/heap_gone.hob`: an address in memory given back is no longer
  the program's: `write` from there says "bad memory address".
- `programs/heap_fork.hob`: a child gives back a block whose pages it
  shares with its parent. The parent's bytes are still there (`sharers`),
  and it can still write them.
- `screen.py`: the Editor opens /big.txt, then /hello.txt in its place;
  `ps` in a Terminal says the Editor had 412 KiB, then 216 KiB.
