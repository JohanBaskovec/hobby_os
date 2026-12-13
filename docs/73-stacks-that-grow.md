# Step 73: stacks that grow

**Goal:** a program's stack starts with a single page, and grows a page at
a time, when the program touches it, up to 8 MiB. A stack that grows past
that stops the program with a clear message: a stack overflow. `ps` shows
how much memory each program has.

## 256 KiB, all at once

Since step 18, `proc_spawn` gave every program 64 pages of stack, 256 KiB,
mapped before its first instruction. The compiler needed that much: it's
recursive, and a long expression goes deep. Most programs need a page or
two. `echo` got 256 KiB to print a word, and with 7 programs running,
1.75 MiB of the machine's memory held zeros nobody would read.

And 256 KiB was a wall. A recursion that went one call too far stored its
return address below the stack's last page, at an address nobody had
mapped:

```
*** deep (pid 3) killed: store page fault at 0x40000a2c, address 0x7ffbfff8 ***
```

True, but it doesn't say what went wrong.

## Page faults, on purpose

The processor checks every load and store against the page table. An
address with no valid entry is a **page fault**: a trap, with `scause` 13
(a load), 15 (a store) or 12 (an instruction fetch), `stval` the address,
and `sepc` the instruction. Until now, a page fault from a program was
always a mistake (`crash`, in `traps.hob`).

But a fault isn't necessarily a mistake. The kernel can fix the cause, a
missing page, and return to the same instruction, which runs again and
works this time. The program never knows. That's **demand paging**: memory
given when it's used, not when it's asked for. Every modern kernel does it,
for stacks, heaps, and files (step 74).

The stack's room is now 8 MiB, the 2048 pages below `USER_TOP`. Only the
top one is mapped at the start: it holds the arguments, and the program's
first frames.

```
0x40000000  the program's file, then the heap (sbrk)
    ...
0x60000000  HEAP_LIMIT: the heap stops here
    ...     nothing
0x7f700000  the guard (1 MiB): a fault here is a stack overflow
0x7f800000  STACK_BOTTOM: the stack can grow down to here
    ...     pages mapped as they're touched
0x7ffff000  the top page: the arguments, mapped at the start
0x80000000  USER_TOP
```

## fault.hob

`trap_handler` (step 70) sends a program's faults to a new part of the
kernel, in Hob, `src/fault.hob`:

```
} else {                        // A fault: a page it may have, now
    why: i64 = page_fault(cause, value);    // (step 73: fault.hob)?
    if why != FAULT_FIXED {     // If so, it runs its instruction
        crash(cause, pc, value, why);   // again, and goes on.
    }
}
```

`page_fault` looks at the address:

```
fn page_fault(cause: i64, address: i64) -> i64 {
    if cause != CAUSE_LOAD_PAGE_FAULT && cause != CAUSE_STORE_PAGE_FAULT {
        return FAULT_BAD;               // (Running code on the stack: no.)
    }
    if address >= STACK_BOTTOM - GUARD && address < STACK_BOTTOM {
        return FAULT_STACK_OVERFLOW;
    }
    if address < STACK_BOTTOM || address >= USER_TOP {
        return FAULT_BAD;
    }
    return stack_page(address);
}
```

and `stack_page` maps a zeroed page there with `vm_map_page`, unless one is
there already: then the fault was something else, a page the program has
but not with that right. Then `vm_flush` (`sfence.vma`), in case the
processor kept the answer "not mapped" in its TLB. Returning from the trap
runs the load or the store again.

Below the stack's 8 MiB, a megabyte of nothing is the **guard**. A fault
there is a stack that wanted more, nearly always a recursion that never
ends:

```
*** deep (pid 3) killed: stack overflow at 0x40000a2c, address 0x7f7ffff8 ***
```

The guard needs no page table entries: it's an address range that
`page_fault` recognizes. (A function whose frame is bigger than 1 MiB could
jump over it, to the addresses below. Hob's compiler refuses such frames.)
And if the page allocator has nothing left, the program is stopped with
"out of memory", rather than the kernel stopping.

## The kernel touches the stack too

A program passes a buffer on its stack to `read`. The kernel writes there,
in `file.hob`, perhaps after sleeping for the disk, holding the file
system's lock. If that page isn't mapped yet, the KERNEL faults, and a
fault in the kernel is a bug: `trap_panic`.

Every address a program passes goes through `check_user_range` (step 7),
before the kernel touches it. So that's where the stack's missing pages are
mapped now, with `stack_range`:

```
    li      t1, STACK_BOTTOM    # Inside the stack?
    bltu    a0, t1, 1f
    li      t1, USER_TOP
    bgtu    t0, t1, 1f
    tail    stack_range         # Yes: its pages, mapped (1, or 0 if no
2:  li      a0, 1               # memory was left for them).
```

Linux does it the other way: it lets the kernel fault, and a table of
"fixups" says, for each instruction that copies from or to a program, where
to go on. Checking first is simpler, and hobby_os already checks.

## A frame of 1 MiB

The compiler refused functions whose variables took more than 12 KiB: from
step 14, when the stack was 16 KiB. A local array of 100,000 bytes needed a
global, or `alloc`. With 8 MiB of stack, the limit, `MAX_FRAME` in
`symbols.hob`, is 1 MiB. Bigger frames already worked: a frame over 2 KiB
is made with `lui` and `sub`, and its far variables are reached through
`t1`. Note that Hob fills a local array with zeros: a 1 MiB array touches
its 256 pages at once.

The compiler's own check on its stack (`check_stack`, step 18, "this is
nested too deeply") stays at 256 KiB. hobc also runs on the seed
kernel, which builds hobby_os, and that one still gives 256 KiB, mapped at
once.

## ps: MEMORY

`ps` shows, for each program, its pages: those marked `U` in its page
table, under entry 1 of its root table (where `vm_free_user` frees them).
`user_pages`, in `fault.hob`, counts them, for the kernel's `ps` and for
the system call `processes`: std.hob's `Process` has a field more,
`memory`, in KiB.

```
hobby> sh
sh> ps
  PID  PARENT  STATE      MEMORY  NAME
    0       0  sleeping       0K  shell (kernel)
    1       0  sleeping      32K  sh
    2       1  running       20K  ps
```

`ps`: 4 pages of file (12,928 bytes), and the stack's top page. Before
step 73, it would have had 272 KiB: the same 4 pages, and 64 of stack.

## Testing

- `programs/stack_deep`: a recursion 100,000 calls deep (about 3 MiB of
  stack), a local array of almost 1 MiB, and a `read` into a buffer 2 MiB
  below the stack's pages, untouched (the kernel's side). Without
  `stack_range`, that `read` makes the kernel panic: checked once, by hand.
- `programs/stack_overflow`: a recursion that never ends: "stack overflow".
- `errors/frame_too_big`: now over 1 MiB.
- `shell.py`: sh's `ps`, with its MEMORY column; `ps` itself has fewer
  than 64 KiB. `ps`'s new column in `net.py` and `harts.py`.

## Try it

```
make run
hobby> edit deep.hob
```

```
import "std";

fn down(n: i64) -> i64 {
    if n % 10000 == 0 {
        print_int(n);
        print(" calls\n");
    }
    return down(n + 1) + 1;
}

fn main() -> i64 {
    return down(0);
}
```

```
hobby> hobc deep.hob
hobby> deep
0 calls
10000 calls
...
260000 calls

*** deep (pid 2) killed: stack overflow at 0x0000000040000420, address 0x000000007f7ffff8 ***
```

Then `spin &` and `ps`: a program that does nothing has a few pages.

### Exercises

- **A smaller guard**: is 1 MiB the right size? Make it a page, then write
  a function with a 2 MiB array (a global's size, as `[N]u8`, in an
  `alloc`'d block) to jump over it.
- **Heaps on demand**: `sbrk` maps its pages at once. Map them at the
  first touch instead, as the stack's: `page_fault` needs `P_BRK`.
- **The high-water mark**: count, for each program, the most pages its
  stack ever had, and show it at the end, as `time` shows the time.
- **Give back**: a deep recursion leaves its pages mapped after it
  returns. Linux keeps them too. When could the kernel take them back?

## Next

The stack was the easy part: its pages start as zeros. A program's FILE
is still read whole when it starts: hobc reads 230 KiB of itself to
compile a file of 20 lines. Step 74 reads a program's pages from the disk
when it touches them.
