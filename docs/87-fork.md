# Step 87: fork

**Goal:** `fork()`, Unix's oldest way to make a process: a copy of the
running program, as it is right now. Both copies go on from the same
line. The copy (the CHILD) gets 0 from `fork`, the original (the
PARENT) gets the child's PID:

```
pid: i64 = fork();
if pid == 0 {
    print("the child\n");
    return 7;
}
print("the parent, whose child says ");
print_int(wait(pid));                   // 7
```

Step 43 chose `spawn` over fork: a program starts another program from
its file, in one call. That's still the common case. But some things
only fork does: a server that hands each connection to a copy of itself,
with everything it has read and computed so far; a program that does two
things at once with the same data; a pipe between two halves of one
program. And step 75 left the tool lying around: pages shared copy on
write. Its exercise was this step.

## What the child gets

Everything the parent has, as it is:

- its **memory**: the file's pages, the heap, the stack. Every variable
  has its value. Not copied: shared, copy on write (below);
- its **registers**, all of them: the child returns from the same system
  call, at the same place, on the same stack. Only `a0` differs: 0;
- its **float registers** (step 72): a `sqrt(2.0)` computed before fork,
  and kept in a float register (step 84), is still there after it;
- its **descriptors**: the same Files, one more reference each (step
  35's `refs`). A file open in both has one position, which both move.
  A pipe's end is closed when both have closed it;
- its current folder, its name, its group (Ctrl-C stops both), whether
  Ctrl-C is a key (step 45).

And it's the parent's child: `wait(pid)` waits for it, as for a spawned
program. If the parent ends first, the child's slot is freed when it
ends (step 43).

Not the screen (step 33): a program borrows it, and only one has it.
The child doesn't get its pages.

## proc_fork

`proc_spawn` built a process from a file in ten steps (proc.s). `proc_fork`
is the same shape, with the parent instead of the file:

1. a free slot (none: -22, "too many programs running");
2. a kernel stack, and a root page table copied from the kernel's;
3. the parent's pages: `fork_pages`, in fault.hob (below);
4. the slot's fields, the parent's: the heap's end (`P_BRK`,
   `P_MAPPED`), the file it runs from (`P_EXE`: pages neither has touched
   are read from it, step 74), the name, the folder, the group. Its
   parent: us. Its descriptors: `file_fork`, in file.hob;
5. a **trap frame**: the parent's, copied, with `a0 = 0`;
6. its float registers: `fregs_save`, into the child's slot;
7. a context whose `ra` is `proc_first_run`, as for a spawned process. Its
   first turn "returns from the trap": into the program, after the ecall;
8. a PID, READY.

Step 5 is the trick. The parent is in a system call: its registers are in
its trap frame, at the top of its kernel stack, where the trap put them.
And `sepc` there is already past the `ecall`: trap_handler adds 4 before
calling `syscall_handle` (step 70). A copy of that frame is a program
that has just made the same system call, and gets 0 back. When the
parent's call returns, `syscall_handle` writes the child's PID into the
parent's `a0`.

Step 6, the float registers: the kernel doesn't use them, so during the
system call they still hold the parent's (step 72). `fregs_save` writes
them into the child's slot, where `proc_first_run` loads them from.

And all of it with the file system's lock, as `proc_spawn`: a spawn that
sleeps on the disk holds a slot that's still UNUSED, the one we would
pick.

## The pages: copy on write, everywhere

Step 75 shared a program's file pages between copies of the program: a
page of the file is mapped without W and marked COW, and a store there
faults. `cow_copy` gives the writer a copy, unless nobody else has the
page. Then it becomes writable where it is.

fork does that with every page. `fork_pages` walks the parent's table (as
`user_memory` does, step 75) and, for each page of the program's:

```
*e = (*e & ~PTE_W) | PTE_COW;           // The parent's entry: COW now,
into: i64 = vm_walk(child, page, 1);    // and the child's: the same.
*(into as *i64) = *e;
```

No page is copied. A child that writes 3 pages costs 3 pages, plus its
page tables and kernel stack. Then `vm_flush`: the parent's TLB may
still say "writable".

Three places had assumed that a COW page is a page of the file:

- **page_fault** looked for COW only in the file's room. A store to a
  heap page, or a stack page, went to `stack_page`, which found it mapped
  and said "a mistake". Now any store to a COW page, anywhere in the
  program's memory, is `cow_copy`'s.
- **cow_copy** made the page R W X: right for the file's pages, which
  hold code. A stack page isn't X, and mustn't become so. Now it keeps the
  page's R, X and U, and adds W.
- **shared_page**, the subtle one. A new copy of a program, faulting in
  a page of its file, takes it from a copy that has it COW: "COW" meant
  "never written, still what the file says". Not any more: the parent's
  globals, written before the fork, are COW now. A new copy of the program
  would get them, written. So a process that forked, or was forked, is
  marked (`P_FORKED`), and `proc_slot` says it has no file: `shared_page`
  never asks it. (Their pages of the file are still shared with the
  child, and with copies of the program that started before.)

`vm_free_user` needed nothing: it asks `page_shared` before freeing a COW
page, and the parent and child have the same pages at the same
addresses. Whoever ends first leaves them to the other.

`sharers` counts who has a page by looking at every page table, at that
address (step 75). For fork, it's the right question: parent and child
have the same pages at the same addresses. A page written by one of them
becomes its own; the other one's is COW still, with `sharers` = 0. Its
first write makes it writable, without a copy.

## fork, then?

Unix starts every program that way: fork, then `exec` in the child,
which replaces its memory with a program from the disk. Between the
two, the child changes its descriptors (`<`, `>`, `|`) with the same
calls a program uses for its own. That's why Unix needs no Spawn
structure (step 43). We have no `exec`: `spawn` does both at once, and
it's cheaper: no table walked, no pages marked, to throw them all away.

fork is for what spawn can't do: a copy that knows what its parent knows.

## Tests

`programs/fork`:

- the child sees a global, the heap, a local, a float as the parent
  left them; it writes them, and the parent's are unchanged. Its exit
  code: 7;
- a pipe made before fork: the child writes, the parent reads until the
  end, which comes when both copies of the write end are closed (the
  parent closes its own, the child's ends with it);
- a child that forks: a grandchild;
- 200 children, one after the other, each writing all of a 1 MiB block
  the parent allocated: 200 MiB of copies, on a machine of 128 MiB. A
  page not freed each time would show. Then the parent writes its block:
  nobody else has it;
- `fork fresh`, a new copy of the program, spawned after all this: its
  global `total` is the file's, 100, not 101 as the parent wrote it.
  Without `P_FORKED`, it was 101;
- forks until there's no slot left: "too many programs running". Each
  child waits on a pipe, after closing its own copy of the write end,
  else it would wait for itself. The parent closes its copy: they all
  read the end, and stop.

## Try it

In hobby_os, `edit forks.hob`:

```
import "std";

fn main() -> i64 {
    counter: i64 = 0;
    for i: i64 in 0..3 {
        if fork() == 0 {
            counter += 1;
        }
    }
    print_int(counter);
    print(" ");
    sleep(100);
    return 0;
}
```

then `hobc forks.hob` and `forks`. How many numbers, and which? Each
fork doubles the processes: 1, 2, 4, 8... but there are only 8 slots,
with the shell's and yours. Some forks fail. (Check `fork()`'s result:
`< 0` is an error, not a parent.) Each process ends without waiting for
its children: freed when they end, and printed in whatever order they run.

### Exercises

- **exec**: a system call that replaces the running program with one
  from the disk, keeping the PID, the parent and the descriptors. Then
  `spawn` is `fork` + `exec`. What does `proc_spawn` do that exec must
  undo first?
- **A forking server**: `nc -l` serves one connection. With `accept` in a
  loop and a `fork` for each, every connection gets its copy. What must
  the parent close after each fork, and why?
- **vfork**: early Unix copied every page, and programs that called exec
  at once paid for nothing. `vfork` let the child borrow the parent's
  memory, the parent stopped until the child's exec or exit. With COW,
  is it still worth it here? Time a fork of a program with 1 MiB of heap.

## Next

Step 88: read-only code: a program's code, R X, can't be written, by
mistake or otherwise.
