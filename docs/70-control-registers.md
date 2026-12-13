# Step 70: control registers, and the trap handler in Hob

**Goal:** Hob can read and write the processor's control registers, so
kernel code that needs them doesn't have to be assembly. The kernel's
trap handler, which decides what to do with each trap, moves to Hob.

## The registers Hob couldn't touch

Besides `x0`-`x31`, a RISC-V processor has **control and status
registers** (CSRs): `sstatus` (are interrupts on?), `scause` (why this
trap?), `sepc` (where it happened), `satp` (the page table), `time` (a
counter)... Up to 4096 of them, each with a number: `sstatus` is `0x100`,
`time` is `0xc01`. Six instructions reach them; the kernel uses three:

```
csrrs  a0, sstatus, zero     a0 = sstatus             ("csrr a0, sstatus")
csrrw  zero, sstatus, a0     sstatus = a0             ("csrw sstatus, a0")
csrrs  zero, sstatus, a0     sstatus |= a0            ("csrs sstatus, a0")
csrrc  zero, sstatus, a0     sstatus &= ~a0           ("csrc sstatus, a0")
```

A Hob function can't write any of these. So everything that needed one
stayed in assembly, or got an assembly helper that Hob calls: `net.hob`
declares `fn interrupts_off() -> i64;`, three instructions in
`network.s`, and calls it through a `call`, with its prologue and
epilogue on our side. The same for the time (`rdtime`, which is `csrr`
of `time`).

## Four built-ins

```
csr_read(N) -> i64          csrr  a0, N
csr_write(N, value)         csrw  N, a0
csr_set(N, bits)            csrs  N, a0
csr_clear(N, bits)          csrc  N, a0
```

They look like functions, like `syscall` (step 15), but they're one
instruction each, inline (`compile_csr`, in `expr.hob`). The register's
number is in the instruction itself, in the 12 bits where an `addi` has
its immediate: so `N` must be known when compiling, a constant from 0 to
`0xfff`:

```
csr_variable.hob:4:21: error: n isn't a constant: its value is only known when the program runs
    return csr_read(n);
                    ^
```

It's compiled in constant mode, as `static_assert`'s condition (step 69)
and step 61's constants are: `csr_read(SSTATUS)` with `const SSTATUS:
i64 = 0x100;`, or `csr_read(COUNTERS + 1)`.

Why not names, `csr_read(sstatus)`? asm knows 27 of them by name (and the
rest by number). The compiler would need the same table, and a name for
`sstatus` that isn't a variable. A constant is what a C kernel writes
too (`#define SSTATUS 0x100` and a `csrr` in inline assembly), and the
kernel's files name the few they use.

### From a program

The counters `cycle`, `time` and `instret` (instructions retired) can be
read in user mode, if the kernel lets them (`scounteren`; under QEMU,
they're readable):

```
t0: i64 = csr_read(TIME);
i0: i64 = csr_read(INSTRET);
for i: i64 in 0..1000 { sum += i; }
i1: i64 = csr_read(INSTRET);       // i1 - i0: at least 1000
```

That's how to measure a piece of code precisely: no system call, one
instruction. The others are the kernel's. A program that tries is
stopped by the processor, not by the compiler:

```
*** csr_kernel (pid 2) killed: illegal instruction at 0x0000000040000434, address 0x0000000010053073 ***
```

For an illegal instruction, `stval` (the "address") holds the instruction
itself: `0x10053073` is `csrrc zero, sstatus, a0` (`0x100` in the top 12
bits, then `a0`, `3` for `csrrc`, `0x73` for "system").

## The kernel's side

`network.s`'s four helpers are now four Hob functions in `net.hob`:

```
fn interrupts_off() -> i64 {
    old: i64 = csr_read(SSTATUS) & SSTATUS_SIE;
    csr_clear(SSTATUS, SSTATUS_SIE);
    return old;
}

fn time_ms() -> i64 {
    return csr_read(TIME) / TICKS_PER_MS;
}
```

`interrupts_off` was one instruction, `csrrc a0, sstatus, t0`: read and
clear at once. Now it's two. An interrupt can arrive between them; it
runs, and `sret` gives `sstatus` back as it was: what we read is still
true. (With an interrupt that *changed* `SIE` for good, it wouldn't be.
None does.)

### The trap handler

When a trap arrives, `trap_entry` (`trap.s`, step 2, then 7, 47, 48, 52)
saves the 31 registers into a **trap frame** on the kernel's stack,
takes the kernel lock, and calls `trap_handler(scause, sepc, stval,
frame)`. That function decides: a timer tick, a device, another hart's
nudge, a system call, a program's crash, a breakpoint, a bug. 180 lines
of assembly, of which most were `ld`, `li`, `beq` to tell the cases
apart and calls to functions written elsewhere. It's `src/traps.hob`
now:

```
fn trap_handler(cause: i64, pc: i64, value: i64, f: *TrapFrame) {
    from_user: bool = (f.sstatus & SSTATUS_SPP) == 0;
    if (cause & INTERRUPT) != 0 {
        switch cause & ~INTERRUPT {
            case IRQ_S_TIMER {
                timer_handle_interrupt();
                if from_user {
                    display_flush_soon();
                    yield();
                }
            }
            ...
            case IRQ_S_SOFTWARE {
                csr_clear(SIP, SIP_SSIP);
            }
            else {
                trap_panic(cause, pc, value);
            }
        }
    } else if from_user {
        ...
```

`switch` (step 56) is the table of cases the assembly spelled out with
branches. A program's crash, `*** name (pid N) killed: ... ***`, and the
kernel's breakpoint (`*(pc as *u16) & 3`: a 2-byte instruction or a
4-byte one?) are Hob functions too.

### TrapFrame

The frame is a structure now:

```
struct TrapFrame {
    sepc: i64,                          // where to resume
    x: [31]i64,                         // x1 to x31: xN is x[N - 1]
    sstatus: i64,
    kernel_tp: i64,
}
```

Its layout was `trap.inc`'s, by hand (`F_SEPC 0`, `F_SSTATUS 32 * 8`,
`FRAME_SIZE 272`). Step 69 lets the structure be the only description:
`trap.inc` includes `traps.inc`, which `hobc -k traps.hob` writes, and
says `.equ F_SSTATUS, TrapFrame.sstatus`. `trap.s`, `proc.s` (which
builds a frame to start a program) and `syscall.s` follow.

### What stays in assembly, and why

- **`trap_entry` and `trap_return`.** Their first instruction runs with
  the interrupted code's registers, all of them still in use: nothing
  can be touched before it's saved. Even `sp` isn't ours: from a
  program, it's swapped with `sscratch` to get the kernel's stack. A
  compiled function starts with `addi sp, sp, -16` and `sd ra, 8(sp)`:
  that already changes two registers. And at the end, `sret`, which no
  function returns with. (Some compilers have
  `__attribute__((interrupt))` for this: a function whose prologue saves
  everything. It fits a small machine with one stack; ours swaps stacks,
  takes a lock and keeps a frame other code reads.)
- **`device_interrupt`**: it reads and writes the hart's record, at `tp`
  (step 47). Hob can't name a register like `tp`.
- **`trap_panic`**: it stops the machine with `wfi`, and clears a
  variable of the assembly (`shell_capture`): a part of the kernel has no
  globals (step 30).
- **`exception_name`**: its table of names is used by `trap_panic` too.

So `trap.s` is 322 lines instead of 455, `traps.hob` is 133, of which
half are comments.

## Testing

`ebreak`, a new shell command, does what the kernel did at boot in step
2: a breakpoint, in the kernel. `tests/shell.py` checks that the handler
says so and the shell goes on: that's the only path the other tests
didn't take (timer ticks, devices, system calls, crashes and other
harts' nudges happen in every test). New Hob tests: `csr_counters` (a
program reads `cycle`, `time` and `instret`), `csr_kernel` (and can't
touch `sstatus`), `csr_variable`, `csr_range` and `csr_dropped` (the
errors). In a crash line, `tests/run.py` now writes `(pid N)` and `at
...`: the pid depends on the tests that ran before on the same machine,
the address on the compiler's code.

| | |
|---|---|
| `expr.hob` | `compile_csr` |
| `symbols.hob` | the four built-ins |
| `emit.hob` | `CSRRW`, `CSRRS`, `CSRRC` |
| `src/traps.hob` | new: `trap_handler`, `crash`, `breakpoint`, `TrapFrame` |
| `src/trap.s` | `device_interrupt`, `trap_panic`; the rest of `trap_handler` gone |
| `src/trap.inc` | the frame's offsets from `traps.inc` |
| `src/net.hob`, `src/network.s` | `interrupts_off`, `interrupts_restore`, `time_ms`, `time_us` in Hob |
| `src/shell.s` | `ebreak` |

## Try it

```
make run
hobby> ebreak
  -> Trap! Breakpoint (ebreak) at 0x00000000802xxxxx
  -> Moving sepc past it and returning with sret.
hobby> edit t.hob
```

```
import "std";

const TIME: i64 = 0xc01;
const INSTRET: i64 = 0xc02;

fn fib(n: i64) -> i64 {
    if n < 2 {
        return n;
    }
    return fib(n - 1) + fib(n - 2);
}

fn main() -> i64 {
    t: i64 = csr_read(TIME);
    i: i64 = csr_read(INSTRET);
    print_int(fib(20));
    print("\n");
    print_int(csr_read(INSTRET) - i);
    print(" instructions, ");
    print_int((csr_read(TIME) - t) / 10);
    print(" microseconds\n");
    return 0;
}
```

```
hobby> hobc t.hob
hobby> t
6765
...
```

How many instructions for `fib(20)`'s 21 891 calls? Change the
compiler's code for a call, compile again, and count.

### Exercises

- **Atomic again**: `csrrc` returns the old value as it clears. Add
  `csr_swap(N, value) -> i64` (`csrrw a0, N, a0`), and write
  `interrupts_off` with one instruction again.
- **The hart's record**: give Hob a way to reach `tp` (a built-in
  `hart() -> i64`, say), make the record a structure in a part of the
  kernel, and move `device_interrupt` to Hob.
- **Counting the kernel**: with `instret`, measure how many instructions
  a system call costs, from a program: `getc_timeout(0)` a thousand
  times.

## Next

Step 71: `test` blocks.
