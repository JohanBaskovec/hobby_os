# Step 7: User mode, programs and system calls

**Goal:** run programs stored on the disk, in **user mode**, where they
can't touch the hardware or the kernel. They ask the kernel for services
with **system calls**. When a program misbehaves, the kernel stops it, and
the shell carries on.

**Code:**
[`src/proc.s`](../src/proc.s) (loading, running and ending a program),
[`src/syscall.s`](../src/syscall.s) (the system calls),
[`src/trap.s`](../src/trap.s) (traps from user mode),
[`src/trap.inc`](../src/trap.inc) (the trap frame),
[`src/vm.s`](../src/vm.s) (`vm_map_page`, `vm_free_user`),
[`src/console.s`](../src/console.s) (Ctrl-C),
[`user/`](../user) (the programs and their library),
[`tools/mkfs.py`](../tools/mkfs.py) (now updates an existing disk)

> **Since step 16**, `hello`, `upper`, `wc` and `cp` are written in Hob
> ([`user/*.hob`](../user)), and built by hobc inside hobby_os: see
> [lesson 16](16-programs-in-hob.md). This lesson describes the assembly
> versions: they're in the commit of this step (see the README), and until
> step 15: `git show c8abca3:user/wc.s`.

## What you'll see

```
hobby> hello world
Hello from user mode!
You said: "world"
hobby> wc hobbyfs.txt
30 lines, 252 words, 1305 bytes: hobbyfs.txt
hobby> cp hobbyfs.txt copy.txt
1305 bytes copied.
hobby> evil 2
Reading the kernel's memory at 0x80200000...

*** Program killed: load page fault at 0x000000004000013a, address 0x0000000080200000 ***
[exited with code 255]
hobby> spin
One dot per second. Press Ctrl-C to stop me.
...^C
*** Program stopped (Ctrl-C) ***
[exited with code 255]
hobby>
```

`hello`, `wc`, `cp`, `evil` and `spin` aren't shell commands: they're files
on the disk (`ls` lists them). When you type a name the shell doesn't know,
it looks for a file of that name and runs it.

## Why user mode?

Until now, everything ran in **supervisor mode**: every instruction allowed,
every page reachable. That's fine for the kernel, which we trust. But a
program might be buggy, or written by someone else. If it runs with the same
powers, one wrong pointer overwrites the kernel, and the whole machine is
gone.

RISC-V has three privilege levels:

| Level | Who | Can do |
|-------|-----|--------|
| M (machine) | OpenSBI, the firmware | everything |
| S (supervisor) | our kernel | everything except M's private registers |
| U (user) | programs | only ordinary instructions on its own pages |

In user mode, the CPU refuses:

- **privileged instructions**: reading or writing control registers
  (`csrr`, `csrw`), `sret`, `wfi`, `sfence.vma`... They cause an "illegal
  instruction" exception.
- **pages without the U bit** in their page-table entry: any load, store or
  jump there causes a page fault.

The kernel's pages don't have the U bit. So a program can't read the
kernel's memory, can't change its page table (the page tables are kernel
memory too), and can't turn interrupts off to keep the CPU forever. To get
anything done (print, read a key, read a file) it has to **ask the kernel**.

Both refusals are exceptions, and exceptions trap into the kernel. The
kernel is always the one who decides what happens next.

## A program's memory

Each program gets its own page table: its own **address space**.

```
0x00000000 ┌──────────────────────┐
           │ devices (UART, disk) │  kernel only (no U bit)
0x40000000 ├──────────────────────┤ ─┐
           │ the program's file   │  │ R W X U   loaded from the disk
           ├──────────────────────┤  │
           │ heap (grows up)      │  │ R W U     added by sbrk
           │         ...          │  │
0x7fffc000 ├──────────────────────┤  │ the program's own part:
           │ stack (16 KiB)       │  │ entry 1 of the root table
0x7fffff80 │ the arguments        │  │
0x80000000 ├──────────────────────┤ ─┘
           │ RAM: OpenSBI, kernel,│  kernel only (no U bit)
           │ every free page...   │
0xc0000000 └──────────────────────┘
```

In step 5 we saw that the root table has 512 entries of 1 GiB each. The
kernel uses entry 0 (devices) and entry 2 (RAM). Entry 1, from 1 to 2 GiB,
was empty: that's where programs go.

[`proc_run`](../src/proc.s) builds the program's root table by **copying the
kernel's root table** (512 entries), then adding pages under entry 1. Copying
means the kernel's mappings are there too, in every program's page table. So
when a trap arrives, the kernel's code is right where it expects it, with no
page table to switch. The CPU won't let user mode use those pages, since they
have no U bit. And we copy only the root table: the level 1 and level 0
tables below entries 0 and 2 are shared, not duplicated.

(Linux did exactly this for years. Since 2018 it hides most of the kernel
from programs' page tables, because of **Meltdown**: on some processors, a
program could deduce the contents of pages it isn't allowed to read by
measuring how fast its own memory accesses are, a "side channel".)

### The arguments and the stack

When you type `wc hobbyfs.txt`, the kernel copies the arguments
(`hobbyfs.txt`) to the top of the program's stack, at `0x7fffff80`. It
starts the program with `a0` pointing there, and with `sp` just below it.
For the program, it looks as if it was called as `main(arguments)`.

## Programs are files

### Flat binaries

The kernel itself is an ELF file: a format with headers that say which part
goes where. QEMU reads them. Our kernel doesn't read ELF yet, so programs are
**flat binaries**: the exact bytes to put in memory at `0x40000000`, nothing
else. The kernel copies the file there and jumps to its first byte.

The [`Makefile`](../Makefile) builds them in three steps:

```
user/hello.s ──as──> hello.o ─┐
user/lib.s ───as──> lib.o ────┴─ld (user/user.ld)──> hello.elf ──objcopy──> hello
```

- [`user/user.ld`](../user/user.ld) places everything from `0x40000000`, with
  `_start` first.
- `objcopy -O binary` throws away the ELF headers and keeps the raw bytes.
- One trap: `.bss` (variables that start at zero) normally takes no room in
  the file, because the loader is expected to clear it. Our kernel doesn't
  know about `.bss`, so `user.ld` puts it inside `.data`, and its zeros end
  up in the file.

### The library

[`user/lib.s`](../user/lib.s) is linked into every program. It has the entry
point:

```asm
_start:
    call    main                # a0 = arguments
    j       exit                # a0 = main's return value
```

It also has one small function per system call, plus `print`, `putc`,
`print_dec` and `strlen`. A program just defines `main`, returns an exit
code, and can `call print` like any function. That's what C's standard
library does for C programs: `_start` (in a file called `crt0`, "C
run-time 0") calls `main`, then `exit`.

### Getting them onto the disk

`make run` builds the programs and copies them onto `disk.img`.
[`mkfs.py`](../tools/mkfs.py) now **updates** an existing disk: it replaces
the files that changed and keeps everything else, including what you wrote
from inside hobby_os. Make's `$?` gives the list of prerequisites newer than
`disk.img`, so only changed programs are copied. `make newdisk` still starts
from an empty disk (`mkfs.py --new`).

## Entering user mode: return to where you never were

How does the kernel switch to user mode? There's no "jump to user mode"
instruction. But there is `sret`, "return from trap", which jumps to `sepc`
in the mode that `sstatus.SPP` (Supervisor Previous Privilege) says: 1 for
supervisor, **0 for user**.

So [`proc_run`](../src/proc.s) **pretends** that the program was interrupted
by a trap, at its very first instruction. It builds a trap frame by hand, on
the kernel stack:

- all registers 0,
- `sepc` = `0x40000000`, the program's first byte,
- `sp` = `0x7fffff80` and `a0` = `0x7fffff80` (the arguments),
- `sstatus` with SPP = 0 (return to user mode) and SPIE = 1 (interrupts on
  after `sret`).

Then it jumps to `trap_return`, the second half of the trap handler. That
code restores the registers from the frame and executes `sret`, and the
program starts. Starting a program and resuming an interrupted one are the
same operation.

This is also why the trap frame now includes `sepc` and `sstatus`
([`trap.inc`](../src/trap.inc)): the frame describes everything needed to
resume, or to start, a program.

## Coming back: traps from user mode

Once the program runs, the kernel gets control back only through traps: a
system call (`ecall`), an exception (a fault), or an interrupt (the timer, a
key). They all go to `trap_entry`, as before. With one new problem.

### Don't trust the program's sp

The old `trap_entry` started with `addi sp, sp, -256` and saved the
registers there, on the current stack. But in a trap from user mode, `sp` is
the program's: it could point anywhere, even into the kernel. Saving our
registers through it would let a program make the kernel write wherever it
wants.

So the kernel switches to **its own stack** first. It needs to know where
that stack is without using any register, since they all still hold the
program's values. RISC-V provides `sscratch`, a register the CPU never uses
itself, reachable only from supervisor mode. Our convention:

- while a program runs, `sscratch` = the top of the kernel stack;
- while the kernel runs, `sscratch` = 0.

```asm
trap_entry:
    csrrw   sp, sscratch, sp    # Swap sp and sscratch.
    bnez    sp, 1f              # Non-zero: from user mode, sp = kernel stack.
    csrrw   sp, sscratch, sp    # Zero: from the kernel. Swap back.
1:  addi    sp, sp, -FRAME_SIZE
    ...save every register...
```

`csrrw` reads a CSR and writes it in one instruction. With the same
register on both sides, it **swaps** them, without needing a spare register.

After saving the registers, `trap_entry` stores the program's `sp` (now in
`sscratch`) into the frame, and sets `sscratch` back to 0: we're in the
kernel now. On the way out, `trap_return` does the opposite. If it's
returning to user mode, it puts the kernel stack's top back in `sscratch`
before `sret`.

One detail needs care: `trap_return` restores `sstatus` **first**. The saved
value has interrupts off (the CPU cleared SIE when the trap arrived), so no
interrupt can arrive in the middle of the restore, after `sscratch` is set
but before `sret`.

## System calls

### The mechanism

A program asks for a service like this (see
[`user/lib.s`](../user/lib.s)):

```asm
    li      a7, 1           # which service: 1 = write
    la      a0, message     # arguments in a0, a1, a2
    li      a1, 6
    ecall                   # trap into the kernel
    # result in a0
```

`ecall` causes exception 8, "ecall from user mode". The trap handler sees it
and calls [`syscall_handle`](../src/syscall.s). That function reads the
number and the arguments **from the trap frame**, calls the right function
through a table (like the shell's command table), and writes the result
**into the frame's a0**. When `trap_return` restores the registers, the
program finds the result in `a0`, as if `ecall` were a function call.

One more thing: `sepc` points **at** the `ecall`. If we returned there, the
program would make the same call again, forever. So the handler adds 4 to
the saved `sepc`. (In step 2 we did the same for `ebreak`.)

### The list

| a7 | Name | Arguments | Returns |
|----|------|-----------|---------|
| 0 | exit | code | doesn't return |
| 1 | write | text, length | length, or < 0 |
| 2 | getc | | a key, or -1 if Ctrl-C was pressed |
| 3 | read_file | name, name length, buffer, size | the file's full size, or < 0 |
| 4 | write_file | name, name length, data, length | 0, or < 0 |
| 5 | uptime | | milliseconds since boot |
| 6 | sbrk | bytes | address of the new memory, or -1 |

`read_file` returns the file's **full** size, even if the buffer was
smaller. So a program can ask "how big is it?" with a size of 0, get that
much memory with `sbrk`, then read it ([`wc`](../user/wc.hob) and
[`cp`](../user/cp.hob) do exactly that, through `read_file` in `std.hob`). C's `snprintf` works the same way.

> **Changed after step 9.** In step 7, file names ended with a zero byte,
> the C way, and `read_file` took `name, buffer, size`. Our language, Hob,
> stores text as an address and a length, so the kernel now takes names the
> same way: an address and a length, with no zero needed. The kernel copies
> the name into its own memory and refuses a name that's too long or
> contains a zero byte (`"a\0b"` would otherwise quietly open `a`).

Real systems have many more (Linux has around 450). They are the complete
list of what a program can ask the kernel for: the kernel's "API".

### Never trust a pointer

The CPU checks the program's own loads and stores. But when a program passes
an address to a system call, it's the **kernel** that reads or writes there,
and the kernel can access any page. Without a check:

- `write(0x80200000, 100)` would print the kernel's memory,
- `read_file("x", 1, 0x80200000, 1000)` would overwrite the kernel's code with
  a file the program wrote. Game over.

So every address from a program goes through
[`check_user_range`](../src/proc.s) first: the whole range must lie in the
program's own memory (its file and heap, or its stack). The check also
catches a range that "wraps around" past the highest address (`end < start`),
a classic trick to slip past a naive "start ≥ X and end ≤ Y" test.

File names are copied byte by byte into a kernel buffer, checking each
byte's address (`copy_name` in [`syscall.s`](../src/syscall.s)). That way,
the file system only ever sees kernel memory, and the program can't change
the name while the kernel uses it.

There's a CPU feature that helps here. By default, supervisor mode **can't**
touch pages marked U either: a fault, as if the kernel had followed a bad
pointer by mistake. The `sstatus.SUM` bit ("permit Supervisor User Memory
access") lifts that protection. We turn it on at boot, so the kernel can copy
data in and out, and we rely on `check_user_range` instead. A more careful
kernel turns SUM on only inside its copy functions.

`evil 1` tries this: it asks the kernel to print 16 bytes of kernel memory,
and gets an error back instead.

## When a program misbehaves

Until now, an unexpected exception was a kernel bug, so `trap_handler`
panicked. Now it first looks at where the trap came from: the `SPP` bit of
the saved `sstatus`. An exception from user mode is the **program's**
problem. The kernel prints what happened, then ends the program
(`proc_exit(255)`) and returns to the shell.

```
hobby> evil 3
Running a supervisor-only instruction (csrr sstatus)...

*** Program killed: illegal instruction at 0x000000004000015a, address 0x00000000100022f3 ***
```

For an illegal instruction, `stval` holds the instruction itself rather
than an address: `0x100022f3` is the machine code of `csrr t0, sstatus`
(CSR number `0x100` = sstatus, in the top 12 bits).

`evil 2` reads kernel memory: load page fault, address `0x80200000`.
`evil 4` jumps into the kernel's code: instruction page fault, and this time
`sepc` itself is `0x80200000`, since the program reached the kernel's address
but couldn't fetch the instruction there.

### Running a text file

What happens if you run something that isn't a program at all?

```
hobby> hello.txt

*** Program killed: load page fault at 0x0000000040000000, address 0x0000000080000008 ***
```

The kernel doesn't know the difference: it loads the bytes and jumps to
them. The first two bytes, "He" (`0x48 0x65`), happen to be a valid
compressed instruction: `ld a0, 136(a0)`. `a0` holds the arguments' address,
`0x7fffff80`, and `0x7fffff80 + 136 = 0x80000008`: kernel memory, so it
faults. Whatever the bytes do, they run in user mode, so they can't do any
harm. Real systems check a "magic number" at the start of the file first:
ELF files start with `0x7f 'E' 'L' 'F'`.

## Ending a program

`proc_run` never returns by itself: it ends with a jump into the program.
So who returns to the shell?

When the program exits, crashes, or is stopped, the trap handler calls
[`proc_exit`](../src/proc.s). That function:

1. switches back to the kernel's page table,
2. frees the program's memory with
   [`vm_free_user`](../src/vm.s): every page marked U under entry 1, the
   level 0 and level 1 tables, and the root table (not the shared kernel
   tables!),
3. sets `sp` back to the value `proc_run` saved in `kernel_sp`, just after
   pushing `ra` and `s0`-`s11`,
4. restores those registers and executes `ret`.

Step 4 returns from `proc_run` to the shell, with the exit code in `a0`, as
if `proc_run` had returned normally. Everything that was on the stack
below (the trap frame, the trap handler's own saved registers) is simply
abandoned. C programmers know this trick as `setjmp`/`longjmp`.

`proc_run` saves **all** of `s0`-`s11`, not only the ones it uses. The
calling convention promises the shell that they survive the call, and
`proc_exit` can't know which ones the shell was using.

The shell prints the exit code if it isn't 0: by convention, 0 means
success and anything else an error (`wc` without a file name returns 1).

**No leaks:** `mem` shows the same number of free pages before and after
running programs, even after one that grabbed all the memory it could.

## Ctrl-C

While a program runs, the shell isn't reading the keyboard. So
[`console_input`](../src/console.s), called by the UART interrupt, handles
Ctrl-C itself: if a program is running, instead of storing the character,
it sets `kill_requested`.

The kernel can't stop the program right there, in the middle of an
interrupt handler (the PLIC is waiting for its "complete"; the disk driver
might be halfway through a request). So it acts at a safe moment: at the end
of `trap_handler`, just before returning to user mode. If `kill_requested`
is set, it calls `proc_exit` instead.

- A program stuck in a loop that never calls the kernel, like `spin` (or
  `while (1) {}`), is still interrupted by the key press itself, which is a
  UART interrupt. On the way back from that interrupt it gets stopped.
- A program waiting for a key in `getc` would never return to user mode. So
  `console_getc` also checks `kill_requested` and returns -1. The system call
  finishes, and the program is stopped on its way back.

On Unix, Ctrl-C sends a "signal" (`SIGINT`) that the program may catch, to
save its work for example. Ours is the uncatchable version (`SIGKILL`).

## The heap: sbrk

A program's memory is its file and its stack. For more, it calls `sbrk(n)`
("set break": the end of the heap is traditionally called the **break**).
[`proc_sbrk`](../src/proc.s) moves the break up by `n` bytes, maps new pages
to cover it, and returns the old break: the start of the new memory. The
kernel checks the request doesn't wrap around and stays below `0x60000000`.

If the memory runs out, `sbrk` returns -1. This is a normal situation, not
a kernel bug, so the pages are mapped with `vm_map_page`, a new function
that reports failure instead of panicking like `vm_map`.

C's `malloc` is built on top of `sbrk`. It gets big chunks from the kernel
and cuts them into small pieces itself, because a system call for every
`malloc(16)` would be slow.

## Try it

```bash
make run
```

- `ls`: the programs are there, next to the text files. `hello`,
  `hello some words`, `upper`, `wc hobbyfs.txt`, `cp hello.txt hi.txt`,
  `cat hi.txt`.
- `evil` with 1, 2, 3 and 4. After each one, the shell still works.
- `spin`, then Ctrl-C. `upper`, type a few letters, then Ctrl-C.
- **Check for leaks:** `mem`, run a few programs, `mem` again.
- **Run a text file:** `hello.txt`, as above.
- **See the program's address space:** `translate 40000000` in the shell
  says "not mapped". The shell uses the kernel's page table, and the program
  is gone by then.
- **Remove the protection:** in `sys_write`
  ([`syscall.s`](../src/syscall.s)), comment out the `beqz a0, 3f` after
  `check_user_range`, rebuild, and run `evil 1`. The kernel happily prints
  its own code, as 16 bytes of garbage characters. Put it back!

### Write your own program

1. Create `user/name.s` with a `main` function (start from
   [`user/evil.s`](../user/evil.s)). `a0` holds the arguments, return the
   exit code in `a0`.
2. Add `name` to `ASM_PROGS` in the [`Makefile`](../Makefile). (Since step
   16, programs are usually written in Hob: `user/name.hob`, in
   `HOB_PROGS`.)
3. `make run`, then type `name`.

Ideas:

- **`cat` as a program**: `read_file` + `sbrk` + `write`. Compare it with
  the built-in `cat` command: which one could crash the kernel if it had a
  bug?
- **`rev`**: read lines with `getc` and print them backwards.
- **`stack`**: a function that calls itself forever. The stack has 4 pages;
  what happens when the program goes below `0x7fffc000`? (Nothing is mapped
  there: a store page fault. Real kernels leave an unmapped **guard page**
  there on purpose.)

### Exercises in the kernel

- **A `sleep(ms)` system call**, so that `spin` doesn't keep the CPU 100%
  busy. The kernel can wait with `wfi` until `uptime` reaches the deadline.
  Remember to stop waiting if Ctrl-C is pressed.
- **A `list_files` system call**, then an `ls` program.
- **Turn SUM on only while copying**: write `copy_from_user` and
  `copy_to_user` functions that set `sstatus.SUM`, copy, and clear it. Then
  check that an accidental kernel access to user memory faults.

## Next

Step 8: **multitasking**. Right now the shell waits while a program runs.
Next, several programs will run "at the same time": the timer interrupt will
regularly take the CPU from one program and give it to the next. Each
program gets its own kernel stack and its own saved trap frame. The trap
frame already holds everything needed to resume a program, so most of the
work is already done.
