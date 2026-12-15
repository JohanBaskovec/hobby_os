# Step 153: breakpoints, one process stops and looks at another

**Goal:** what a debugger needs from the kernel. A program starts
another, *stopped*; puts a breakpoint in its code; lets it run; and
when it gets there, reads its registers and its memory, changes them,
and lets it go on. Step 154 builds a debugger, `dbg`, on this. Here,
the kernel's part: system call 46, `debug`, in a new part of the kernel
in Hob, `src/debug.hob`.

```
debug_next();                           // the next spawn starts stopped
pid = spawn("hello", STDIN, STDOUT);
debug_wait(pid, -1);                    // -> STOP_START
debug_write(pid, address, ...EBREAK...);    // a breakpoint
debug_continue(pid);
debug_wait(pid, -1);                    // -> STOP_BREAKPOINT
debug_regs(pid, &regs);                 // regs.pc == address
```

## A breakpoint is an instruction

RISC-V has one for it: `ebreak` (`0x00100073`). Executed, it traps,
cause 3, "breakpoint", with `sepc` at the `ebreak` itself. The kernel
has known it since step 2, for its own code (the shell's `ebreak`
command). In a program, until now, it was a crash:

```
*** hello (pid 3) killed: breakpoint at 0x40000a2c, address 0x0 ***
```

A debugger puts a breakpoint at an address by writing `ebreak` over the
instruction there, keeping the instruction. The program runs at full
speed until it gets there; then it traps, and stops. To go on, the
debugger writes the instruction back, and the program runs it, at the
same `pc`: nothing was lost. (To keep the breakpoint for next time, a
debugger runs that one instruction alone, then writes `ebreak` again:
step 154.) That's how Unix's first debuggers did it, with `ptrace`
(1975), and how gdb still does.

An instruction is 4 bytes; the kernel reads and writes a program's
memory 8 at a time, at a multiple of 8. So a debugger reads the 8 bytes
around it, and changes the 4 it wants:

```
shift: i64 = (address & 7) * 8;
mask: i64 = 0xffffffff << shift;
_ = debug_write(pid, address & ~7, (word & ~mask) | (EBREAK << shift));
```

## Stopped

When a debugged program traps on an `ebreak`, `trap_handler`
(`traps.hob`) asks `debug_trap` first. The program is in the kernel,
with everything it had in its registers saved in its trap frame (step
70): that's exactly what a debugger wants to see. So it simply stays
there, asleep: `debug_stop` marks it stopped, wakes its debugger, and
sleeps until the debugger says continue.

```
        } else if cause == CAUSE_BREAKPOINT && debug_trap(f, STOP_BREAKPOINT) {
            // A breakpoint, debugged (step 153): it stopped, and its
            // debugger let it go on, at f.sepc (the instruction back).
        } else {
```

Two more ways to stop:

- **At the start.** `debug_next` asks that the next program the caller
  spawns be debugged: `spawn_program` (`spawn.hob`) marks it, before
  it can ever run. Its first turn starts at `proc_first_run`
  (`proc.s`), which asks `debug_first_run`: it stops before its first
  instruction, so the debugger can put its breakpoints in first.
- **A fault.** A fault the kernel can't fix (a store at address 16)
  stops a debugged program too, before `crash` kills it: its debugger
  sees where, and with what in its registers. When it goes on, it's
  killed, as before.

## Who does what

The table, in `proc.s`'s memory (`debug_table`), has an entry for each
slot of the process table: the program's PID (a slot used again isn't
taken for the old program), its debugger's PID, whether it's stopped
and why, its trap frame, and a *request*.

The registers are in the stopped program's trap frame, in the kernel's
memory: the debugger copies them (`DEBUG_REGS`), or changes them
(`DEBUG_SET_REGS`), itself.

Its memory is another matter: it's in the program's page table, not
the debugger's. So the debugger asks, and the stopped program does it:
`ask` puts the request in the table (`DEBUG_READ`, the address), wakes
the program, and sleeps; the program, in `debug_stop`'s loop, does it
and wakes the debugger with the result. Running in its own context,
the program can use what every system call uses: `check_user_range`
gets the page if it isn't there yet (its file's, step 74; its
stack's, step 73).

Writing to its code takes more. Code is read-only (step 88): the
program's page table says so, and the kernel's stores through it would
fault too. But the kernel can reach every page of memory at its
physical address: `poke` writes there.

```
    *((memory + (address & (PAGE - 1))) as *i64) = value;
```

And a page of code may be shared with other copies of the same program
(step 75). An `ebreak` there would stop them all, or kill those that
aren't debugged! So a page shared that the program may not write is
copied first, a page of its own, with the same rights. And from the
start, a debugged program is marked as if it had forked (`P_FORKED`,
step 87): `proc_slot` tells the others it has no file, so no new copy
of the program takes a page from it. After a write, `fence.i`: the
hart fetches its instructions anew.

Everyone waits with a deadline (50 ms), and looks again: a debugger may
end while its program is stopped (the program goes on), a program may
be killed while its debugger waits (`debug_wait` says 0, it ended).
Its entry stays in the table once it ended, until its slot is used
again: `debug_wait` still knows it was ours, and says 0 rather than
-21.

## The system call

`debug(op, pid, a, b)`, system call 46, and std's functions:

| | std | |
|---|---|---|
| 1 | `debug_next()` | the next program spawned starts stopped |
| 2 | `debug_wait(pid, ms)` | -> `STOP_START`, `STOP_BREAKPOINT`, `STOP_FAULT`; 0 if it ended; -15 if not in time |
| 3 | `debug_regs(pid, &regs)` | its pc, then x1 to x31 (`Registers`) |
| 4 | `debug_set_regs(pid, &regs)` | the other way |
| 5 | `debug_read(pid, address, &value)` | 8 bytes, at a multiple of 8 |
| 6 | `debug_write(pid, address, value)` | the same, its code too |
| 7 | `debug_continue(pid)` | it goes on |

Only the program's debugger may: anyone else gets -21, "not a program
of ours". And only while it's stopped: -26, "it isn't stopped".
`register(&regs, 10)` is a0.

## A function's address

The test needs `target`'s address, to put the breakpoint there. A
function is a value since step 63 (`at: fn(i64) -> i64 = target;`),
but `as` didn't turn one into a number. Now it does, as for a pointer:
`at as i64` (`user/hob/expr.hob`, `compile_as`). The other way stays
forbidden: a number can't become a function.

## The test

`tests/programs/debug_break.hob` debugs a copy of itself (a copy has
its functions and its variables at the same addresses). The copy
starts stopped; an `ebreak` goes over `target`'s first instruction; the
copy runs to it, and stops. There, its `pc` is `target`'s address, its
a0 is 42 (`target(42)`), and its variable `counter` is 7 (ours is
still 0). The debugger writes 100 there, puts the instruction back,
and lets it go on: `target` returns 142. Then a copy that stores at
address 16 (not 0: Hob checks a pointer for null, and panics first): its debugger sees it stop with its `pc` in `crasher`, then
the kernel kills it, exit code 255.

## What's next

Step 154: `dbg`, a debugger. Breakpoints by Hob line, stepping, a
variable's value, the stack.
