# Step 75: copies of a program share their pages

**Goal:** two copies of a program running at once share the pages of its
file: one copy in memory, mapped in both. A page is copied when one of
them writes to it: COPY ON WRITE. `ps` counts a shared page as a share of
it for each.

## The same pages, twice

Since step 74, a program's pages are read from its file as it touches
them. Start `sh` in `sh` in `sh`: three programs read the same pages of
the same file, into three copies, identical. `serve` starts a copy of
itself for each connection (step 43); `bench` starts up to 6 `burn`s.

A page nobody writes to can be in two page tables at once. The processor
doesn't care: two entries, in two tables, with the same physical page.
Code is never written. The rest, data and strings, mostly isn't.

## Copy on write

But a page of the file may be written: a global with a value (`counter:
i64 = 7;`, step 14), in the file's data. So a page of the file is mapped
without W, and with a mark, `PTE_COW`: bit 9 of the entry, the second of
the two bits RISC-V leaves for the OS (the first, bit 8, marks the
screen's pages, step 33).

```
.equ PTE_COW,       1 << 9      # The other (step 75): a page of a program's
                                # file, not written yet, perhaps shared by
                                # copies of the program (fault.hob).
```

A store there is a page fault (`scause` 15): the page is valid, but not
writable. `page_fault` sees the mark, and `cow_copy` gives the program a
copy of its own:

```
fn cow_copy(address: i64) -> i64 {
    root: i64 = proc_pagetable();
    page: i64 = address & ~(PAGE - 1);
    entry: *i64 = vm_walk(root, page, 0) as *i64;
    memory: i64 = (*entry >> 10) << 12;
    if sharers(root, page, memory) > 0 {
        copy: i64 = page_alloc();
        ...
        for i: i64 in 0..PAGE / 8 {     // 4 KiB, 8 bytes at a time.
            *((copy + 8 * i) as *i64) = *((memory + 8 * i) as *i64);
        }
        memory = copy;
    }
    *entry = (memory >> 12) << 10 | PTE_R | PTE_W | PTE_X | PTE_U | PTE_V
             | PTE_A | PTE_D;
    vm_flush();
    return FAULT_FIXED;
}
```

If nobody else has the page any more, there's nothing to copy: the page
becomes writable where it is. Either way it isn't COW any more, and the
store runs again. The other copies keep the page as it was, still marked
COW in their tables.

Unix does this for `fork`, which copies a whole process: the copy shares
everything with the original, and pays only for what it writes. hobby_os
has no `fork` (step 43's `spawn` starts a program from its file): its
copies share their file's pages.

## Who has a page?

To know whether to copy, the kernel must know if another program has the
page. Linux keeps a count for each page of memory. hobby_os has 8
processes at most, and a shared page is always at the same address in
each, since it's the same page of the same file. So `sharers` looks: in
each running program's page table, at that address, is that page there?

```
fn sharers(root: i64, page: i64, memory: i64) -> i64 {
    count: i64 = 0;
    for slot: i64 in 0..MAX_PROCS {
        other, first, size = proc_slot(slot);
        if other != 0 && other != root {
            entry: i64 = vm_walk(other, page, 0);
            if entry != 0 && (*(entry as *i64) & PTE_V) != 0
                    && (*(entry as *i64) >> 10) << 12 == memory {
                count += 1;
            }
        }
    }
    return count;
}
```

Three walks of three levels, for 8 slots: nothing, next to a page fault.
And no count to keep right: the page tables are the count.

**Finding a page to share.** `file_page` (step 74), before reading from
the disk, asks `shared_page`: another running copy of the same file (the
same first block, the same size: `P_EXE`, `P_EXE_SIZE`) that has this page
still COW? Then it maps the same page. If not, it reads it, and maps it COW
too, for the next copy.

**Freeing.** When a program ends, `vm_free_user` (`vm.s`) frees its
pages. Not a COW page another program still has: it asks `page_shared`.
The last one to have it frees it.

## The kernel writes too

`read(fd, buf)` with `buf` a global of the file: the kernel writes there.
The page is valid, not writable: the kernel's store faults, and a fault in
the kernel is a panic. So the calls that write to a program's memory
(`read`, `read_file`, `pipe`, `getcwd`, `list`, `processes`, `harts`,
`screen`) check with `check_user_write`, which copies the COW pages in
the range first (`user_range_write`). The others, which only read the
program's memory (`write`, `spawn`'s request...), keep `check_user_range`.

`getcwd` runs without the kernel lock (step 52). It can't look at the
other programs' page tables then: `user_range_ready` asks whether the
buffer's pages are there and writable. If not, the call takes the lock.

## ps: shares

A page shared by 3 copies counts a third for each, in `ps`'s MEMORY
(`user_memory`): add up the column, and that's what the programs take
(Linux calls that the "proportional set size").

```
hobby> sh
sh> ps
  PID  PARENT  STATE      MEMORY  NAME
    0       0  sleeping       0K  shell (kernel)
    1       0  sleeping      28K  sh
    2       1  running       12K  ps
sh> sh
sh> sh
sh> ps
  PID  PARENT  STATE      MEMORY  NAME
    0       0  sleeping       0K  shell (kernel)
    1       0  sleeping      14K  sh
    3       1  sleeping      14K  sh
    4       3  sleeping      14K  sh
    5       4  running       12K  ps
```

Three `sh` take 42 KiB, where one takes 28. The stack and the heap are
each one's own.

## Testing

- `programs/cow_share`: starts a copy of itself, which reads the
  parent's global (the same page), has the kernel `read` into another
  global (a copy first), and writes the first one (its own copy). The
  parent still sees its values. Then it takes 64 KiB of new pages: if the
  child's end had freed the pages they shared, those would be among them,
  zeroed, and the parent's code with them. Tried by hand, once each:
  without `check_user_write` for `read`, the kernel stops; without the
  copy, the parent sees 5; with the shared pages freed at the child's
  end, garbage.
- `shell.py`: 3 `spin`s, each with less memory than one alone.

## Try it

```
make run
hobby> spin > a.txt &
hobby> ps
hobby> spin > b.txt &
hobby> spin > c.txt &
hobby> ps
  PID  STATE      MEMORY  NAME
    0  hart 0         0K  shell (kernel)
    1  ready          6K  spin  (background)
    2  ready          6K  spin  (background)
    3  ready          6K  spin  (background)
```

(One `spin` alone: 12K.) Then `kill 1`, `kill 2`, `kill 3`.

### Exercises

- **fork**: a system call that copies the running program: every page of
  it COW, the file's, the heap's, the stack's, in both. The child gets
  0, the parent the child's PID. What must `cow_copy` change, for pages
  that aren't the file's?
- **Count once**: `ps` walks every page table for every shared page. Keep
  a count per page of memory instead (a byte each: 32,768 of them for
  128 MiB). Where must it change?
- **Read-only code** (step 74's exercise): with code R X, not COW, a
  program can't write there at all, and its code is always shared.
- **Shared libraries**: two different programs both have std.hob's code,
  at different places. What would it take for them to share it?

## Next

That's the end of the virtual memory arc. hobby_os's programs now get
their memory as they use it, share what they can, and are told when
their stack runs out. Step 76 goes back to the language.
