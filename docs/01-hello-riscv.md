# Step 1: A RISC-V kernel that says hello

**Goal:** get our own code running on a (virtual) RISC-V computer with
nothing else underneath: no Linux, no libraries.

**Code:** [`src/kernel.s`](../src/kernel.s), [`src/linker.ld`](../src/linker.ld)

The code has grown since this step. To see it exactly as described here, run
`git checkout 9e5e7bc` (and `git checkout main` to come back).

## The machine we're programming

QEMU emulates a RISC-V board called **virt**. It's not a copy of a real
product; it's a simple, well-documented board made for emulators. What
matters to us:

| Address | What's there |
|---------|--------------|
| `0x10000000` | UART: a serial port (16550-compatible) |
| `0x80000000` | Start of RAM (128 MiB by default) |
| `0x80000000` | OpenSBI firmware, at the start of RAM |
| `0x80200000` | Our kernel |

There's no screen and no keyboard. You talk to the computer over the
**serial port**: what the OS sends appears in your terminal, and what you type
is sent to the OS. It's how you'd talk to a server or a small board.

## What happens at boot

1. The CPU starts in **machine mode** (M-mode), the most privileged level, and
   runs **OpenSBI**. OpenSBI is firmware: it plays the role of a PC's BIOS.
2. OpenSBI sets up the hardware, prints its banner, and switches the CPU to
   **supervisor mode** (S-mode), the level made for an OS kernel.
3. It jumps to `0x80200000`, where QEMU loaded our kernel, with `a0` = the
   core's id and `a1` = the address of a hardware description (the
   *device tree*).

RISC-V has three privilege levels:

- **M (machine):** full control of the hardware. Firmware lives here.
- **S (supervisor):** the kernel. Can manage memory mapping and interrupts.
- **U (user):** ordinary programs. Can't touch hardware directly; must ask the
  kernel.

Our kernel runs in S-mode, like Linux does. Later we'll run programs in
U-mode.

## RISC-V assembly in five minutes

RISC-V has 32 general-purpose registers, each 64 bits wide on our CPU. Each
has a number (`x0`..`x31`) and a name that says how it's normally used:

| Name | Use |
|------|-----|
| `zero` | Always 0. Writes are ignored. |
| `ra` | Return address: where `ret` goes back to |
| `sp` | Stack pointer |
| `a0`-`a7` | Function arguments and return values |
| `t0`-`t6` | Temporaries: a function may change them freely |
| `s0`-`s11` | Saved: a function must restore them before returning |

The instruction set is small and regular. Arithmetic works only on
registers; memory is reached only with **loads** (`lb`, `lw`, `ld`: byte,
word, double-word) and **stores** (`sb`, `sw`, `sd`):

```asm
addi  t0, t0, 1        # t0 = t0 + 1
lbu   t2, 5(t1)        # t2 = the byte at address t1 + 5
sb    t0, 0(t1)        # store the low byte of t0 at address t1 + 0
beqz  t0, label        # jump to label if t0 == 0
```

## Walking through the code

```asm
.section .text.entry
.global _start
_start:
    la      sp, stack_top
```
`_start` is where the CPU arrives. The first thing we need is a **stack**:
memory for saving registers and return addresses. We reserve 4 KiB at the end
of the file (`.space 4096`) and point `sp` at its top, because the stack grows
downward.

```asm
    la      a0, message
    call    print_string
```
Put the address of our message in `a0` (the first argument) and call the
function. `call` saves the return address in `ra`, and `ret` jumps back to
it.

```asm
print_string:
    li      t1, UART_BASE
.Lnext_char:
    lbu     t0, 0(a0)
    beqz    t0, .Ldone
.Lwait:
    lbu     t2, UART_LSR(t1)
    andi    t2, t2, LSR_TX_IDLE
    beqz    t2, .Lwait
    sb      t0, UART_THR(t1)
    addi    a0, a0, 1
    j       .Lnext_char
.Ldone:
    ret
```
This is our first **device driver**, five instructions long. The UART's
registers appear in memory at `0x10000000` (*memory-mapped I/O*). For each
character:

1. Read the **Line Status Register** (offset 5) and wait until bit 5 says the
   UART is ready for a new byte. A real serial line is slow, so sending too
   fast would lose characters.
2. Store the character in the **Transmit Holding Register** (offset 0). The
   UART sends it down the wire, and it appears in your terminal.

Labels starting with `.L` are local: they don't show up outside this file.

```asm
hang:
    wfi
    j       hang
```
There's nothing to return to. `wfi` ("wait for interrupt") pauses the core so
it doesn't burn CPU in a busy loop.

## The linker script

The assembler (`as`) turns `kernel.s` into an object file whose addresses
aren't decided yet. The linker (`ld`) combines object files and gives every
label its final address, following [`linker.ld`](../src/linker.ld). Ours
says: start at `0x80200000`, put `.text.entry` (our `_start`) first, then the
rest of the code, constants (`.rodata`), variables (`.data`) and
uninitialized memory (`.bss`, the stack).

## Pseudo-instructions

Run `make dump` to see the real machine code:

```
0000000080200000 <_start>:
    80200000:  00001117    auipc  sp,0x1
    80200004:  0a010113    addi   sp,sp,160 # 802010a0 <stack_top>
    80200008:  00000517    auipc  a0,0x0
    8020000c:  03450513    addi   a0,a0,52 # 8020003c <message>
    80200010:  00a000ef    jal    8020001a <print_string>

0000000080200014 <hang>:
    80200014:  10500073    wfi
    80200018:  bff5        j      80200014 <hang>
```

A few things to notice:

- `la sp, stack_top` became **two** instructions. Every RISC-V instruction
  is 32 bits, so it can't hold a full address. `auipc` adds a large offset to
  the current address, and `addi` adds the small remainder. `la`, `li`,
  `call`, `j`, `ret`, `beqz` and `mv` are all *pseudo-instructions*:
  convenient names the assembler translates into real instructions.
- `j hang` is only **2 bytes** (`bff5`). That's the "c" in `rv64imac`:
  compressed versions of common instructions, to make code smaller.

## Try it

```bash
make run
```

After OpenSBI's banner you should see:

```
Hello from hobby_os!
I am a RISC-V kernel written in assembly, running in supervisor mode.
```

Quit QEMU with **Ctrl-A, then X**.

Things to try:

- Change the message.
- Remove the wait loop (`.Lwait` and the two instructions after it). In QEMU
  it still works, because the emulated UART is infinitely fast. On a real
  board, characters would get lost.
- Print the core's id: it's in `a0` when `_start` begins. Hint: save it in an
  `s` register, then add `'0'` to turn 0-9 into a printable digit.

## Next

In step 2 we'll make the kernel react to things: **traps**, RISC-V's single
mechanism for exceptions (errors like a bad memory access) and interrupts
(the timer, the keyboard). We'll handle a timer interrupt and read what you
type on the serial port.
