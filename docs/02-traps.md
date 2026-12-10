# Step 2: Traps (exceptions and interrupts)

**Goal:** make the kernel react to events: errors in its own code, a clock
that ticks every second, and keys typed on the keyboard.

**Code:**
[`src/kernel.s`](../src/kernel.s) (start-up),
[`src/trap.s`](../src/trap.s) (the trap handler),
[`src/timer.s`](../src/timer.s) (timer),
[`src/plic.s`](../src/plic.s) (interrupt controller),
[`src/uart.s`](../src/uart.s) (serial port driver),
[`src/print.s`](../src/print.s) (printing numbers),
[`src/riscv.inc`](../src/riscv.inc) (constants)

## What you'll see

```
hobby_os - step 2: traps
Running on hart 0
Trap handler installed at 0x00000000802001d4
Testing the trap handler with an ebreak instruction...
  -> Trap! Breakpoint (ebreak) at 0x0000000080200080
  -> Moving sepc past it and returning with sret.
Back in the kernel: the exception was handled.
Timer and keyboard interrupts on. Type something!
(Quit QEMU with Ctrl-A, then X.)

hello world

[timer: 10 seconds]
```

Whatever you type is echoed back, and every 10 seconds the timer reports.

## Why traps matter

Until now the kernel ran from start to end, then stopped. A real OS spends
most of its time doing nothing, waiting for something to happen: a key
press, a disk finishing a read, the time to switch to another program. The
CPU mechanism that makes the kernel run when something happens is the
**trap**. Every OS feature still to come relies on it: system calls are
traps, multitasking is driven by timer traps, memory protection reports
violations through traps.

There are two kinds:

- **Exceptions** are caused by the instruction being run: reading memory
  you're not allowed to, an invalid instruction, `ebreak` (breakpoint),
  `ecall` (a call to a more privileged level). They happen at a predictable
  place.
- **Interrupts** come from outside the CPU: the timer, a device. They can
  happen between any two instructions.

RISC-V handles both the same way.

## What the CPU does on a trap

When a trap happens in supervisor mode, the CPU, all by itself:

1. saves the address of the interrupted instruction in the **`sepc`**
   register,
2. stores the reason in **`scause`**, and extra information (such as the bad
   address) in **`stval`**,
3. turns interrupts off, so that a second interrupt can't arrive in the
   middle of handling the first,
4. jumps to the address stored in **`stvec`**.

The **`sret`** instruction reverses this: interrupts go back to how they
were, and execution continues at `sepc`.

These are **CSRs** (control and status registers): special registers for
controlling the CPU, read with `csrr` and written with `csrw`, `csrs` (set
bits) and `csrc` (clear bits). The `s` at the start of their names means
"supervisor"; machine mode has its own copies (`mepc`, `mcause`, ...).

`scause` packs two things together. Its top bit says interrupt (1) or
exception (0), and the rest is a number:

| scause | Meaning |
|--------|---------|
| `0x0000000000000003` | Exception 3: breakpoint (`ebreak`) |
| `0x0000000000000005` | Exception 5: load access fault |
| `0x8000000000000005` | Interrupt 5: supervisor timer |
| `0x8000000000000009` | Interrupt 9: supervisor external (a device) |

## The trap handler

### Saving every register

[`trap_entry`](../src/trap.s) is the address we put in `stvec`. Its first job
is to save all the registers on the stack, and its last job is to restore
them all.

Why all of them? An interrupt can strike between *any* two instructions. The
interrupted code might be halfway through a calculation with values in `t0`
and `a3`. It had no warning, so it couldn't save anything. If the handler
changed `t0` without restoring it, the interrupted code would continue with
a wrong value, and fail in mysterious ways much later. The rule: after a
trap, the interrupted code must find every register exactly as it left it.

```asm
trap_entry:
    addi    sp, sp, -256        # Room for 32 registers of 8 bytes
    sd      x1,   1*8(sp)
    ...
    sd      x31, 31*8(sp)
    csrr    a0, scause
    csrr    a1, sepc
    csrr    a2, stval
    call    trap_handler
    ld      x1,   1*8(sp)
    ...
    addi    sp, sp, 256
    sret
```

(We skip `x0`, which is always zero, and `x2`, which is `sp` itself.)

### Sorting out the cause

[`trap_handler`](../src/trap.s) receives `scause`, `sepc` and `stval` in
`a0`-`a2` and dispatches:

- **Timer interrupt** → `timer_handle_interrupt`
- **External interrupt** → `plic_handle_interrupt`
- **Breakpoint** → print a message, skip the `ebreak`, return
- **Anything else** → **kernel panic**: print everything we know and stop

Checking "interrupt or exception" uses a neat trick: a 64-bit number with
its top bit set is negative when read as a signed number, so `bltz` (branch
if less than zero) tests the top bit.

### Returning after an exception

For an interrupt, `sepc` points to the instruction that was about to run, so
returning there is right. For an exception, `sepc` points to the instruction
that *caused* it. If we returned there after an `ebreak`, it would trap
again, forever. So the handler moves `sepc` past it.

How far? RISC-V instructions are 4 bytes, or 2 bytes for compressed ones (the
`c` in `rv64imac`). The low 2 bits of an instruction tell them apart: `11`
means 4 bytes, anything else means 2. The assembler turned our `ebreak` into
the 2-byte `c.ebreak`; the handler works either way.

### Kernel panic

An unexpected exception means a bug in the kernel. Carrying on would make
things worse, so we print the cause and stop. You'll see this screen often
while writing an OS: it's your main debugging tool. `sepc` tells you which
instruction failed (find it with `make dump`), and `stval` the address it
tried to use.

## The timer

RISC-V has a counter called `time` that counts up steadily, 10 million times
per second on QEMU's virt board. You read it with `rdtime`. A comparator
fires a **timer interrupt** when `time` reaches a chosen value.

The comparator belongs to machine mode, so the kernel asks OpenSBI to set it
through the **SBI** (Supervisor Binary Interface):

```asm
sbi_set_timer:
    li      a7, 0x54494D45      # Extension: "TIME"
    li      a6, 0               # Function 0: set timer
    ecall                       # a0 = the deadline
    ret
```

`ecall` is an exception on purpose: it traps into the level above (here,
OpenSBI in machine mode), which does the work and returns. Later, our own
programs will use `ecall` the same way to ask our kernel for services: that's
a **system call**.

On each tick, [`timer_handle_interrupt`](../src/timer.s) sets the next
deadline to *previous deadline + 1 second* (not *now + 1 second*, which would
slowly drift, since handling the interrupt takes time). Setting a new
deadline also tells the hardware the interrupt was dealt with.

## Keyboard input: UART and PLIC

When you type in the terminal, QEMU sends the character to the virtual UART.
Three things must be set up for that to reach our handler:

1. **The UART** must be asked to raise an interrupt when a byte arrives:
   bit 0 of its Interrupt Enable Register ([`uart_init`](../src/uart.s)).
2. **The PLIC** (Platform-Level Interrupt Controller) must forward it. The
   CPU has a single "external interrupt" input, but there are many devices.
   The PLIC collects their interrupt lines (the UART is line 10 on the virt
   board) and forwards them to the CPU cores. We give the UART a priority
   above 0 and enable line 10 for our core ([`plic_init`](../src/plic.s)).
3. **The CPU** must accept it: one bit in `sie` per kind of interrupt
   (timer, external), plus the master switch `SIE` in `sstatus`.

When an external interrupt arrives, the handler **claims** it from the PLIC
(reading the claim register returns the line number, 10), handles the
device, and then **completes** it (writes 10 back). Then the UART driver
reads every waiting character and passes each one to `console_input`, which
echoes it.

```
 keyboard → QEMU → UART ──line 10──→ PLIC ──external interrupt──→ CPU
                                                                   │
              console_input ← uart_handle_interrupt ← plic ← trap_handler
```

## The idle loop

After start-up, the kernel turns the master switch on and does this:

```asm
idle:
    wfi
    j       idle
```

The CPU sleeps. When a key is pressed or the timer fires, it wakes up, runs
the trap handler, returns to the `j idle`, and goes back to sleep. That's
what an OS does most of the time: nothing, until something happens.

## Other new things in this step

**Several source files.** Each `.s` file is assembled on its own into an
object file. A label marked `.global` can be used from other files; the
linker connects them. Constants shared by several files live in
`riscv.inc`, included with `.include`.

**Clearing `.bss`.** Variables like the tick counter must start at zero.
They live in the `.bss` section, which takes no room in the kernel file, so
nothing has written zeros into that memory. Start-up code clears it, using
`__bss_start` and `__bss_end`, which the linker script defines.

**Functions that call functions.** `call` puts the return address in `ra`.
A function that calls another one overwrites its own `ra`, so it saves it on
the stack first. The same goes for `s` registers: by convention, a function
must give them back unchanged, so it saves those it uses. That's the
*prologue* and *epilogue* you'll see at the start and end of most functions:

```asm
uart_puts:
    addi    sp, sp, -16         # prologue: make room, save
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    ...
    ld      ra, 8(sp)           # epilogue: restore, give the room back
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
```

**Numeric labels.** `1:` is a label you can reuse. `1b` means "the nearest
`1:` going backwards", `1f` "going forwards". Handy for small loops.

## Try it

```bash
make run
```

Type something, try Backspace, wait 10 seconds for the timer.

Things to try:

- **Cause a kernel panic.** In `kernel.s`, replace `ebreak` with:
  ```asm
  li      t0, 0x80000000
  ld      t1, 0(t0)
  ```
  That reads memory belonging to OpenSBI, which the CPU forbids supervisor
  mode from touching. You'll get `scause = 5 (load access fault)`, the
  address in `stval`, and the guilty instruction in `sepc`.
- **Make the timer faster.** Change `TIMER_HZ` in `timer.s` (the number of
  `time` counts per tick) and `REPORT_EVERY`.
- **Count the keys.** Add a counter in `.bss` that `console_input`
  increments, and print it from the timer handler.
- **Forget to save a register.** Remove `sd x5`/`ld x5` (`t0`) from
  `trap_entry` and type quickly. Does anything break? It may not, by luck:
  that's why these bugs are so hard to find.

## Next

In step 3 we'll turn the echo into a **shell**: collect a line of text,
then recognize commands like `help`, `uptime` or `clear`.
