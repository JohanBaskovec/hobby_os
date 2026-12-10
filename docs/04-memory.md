# Step 4: Managing memory

**Goal:** find out how much RAM the machine has, and hand it out in pages.

**Code:**
[`src/dtb.s`](../src/dtb.s) (reading the device tree),
[`src/page.s`](../src/page.s) (the page allocator),
[`src/kernel.s`](../src/kernel.s) (start-up: sets up memory),
[`src/linker.ld`](../src/linker.ld) (marks where the kernel ends),
[`src/shell.s`](../src/shell.s) (new commands `mem`, `alloc`, `free`)

## What you'll see

```
hobby_os 0.4 - booted on hart 0
RAM: 128 MiB at 0x0000000080000000, 32248 pages of 4 KiB free

hobby> mem
RAM          0x0000000080000000 - 0x0000000088000000  (128 MiB)
  firmware   0x0000000080000000 - 0x0000000080200000  (2 MiB)
  kernel     0x0000000080200000 - 0x0000000080206000  (24 KiB)
  dev. tree  0x0000000087e00000 - 0x0000000087e01516  (5 KiB)
Pages        32248 free of 32248  (125 MiB free)
hobby> alloc
Allocated a page at 0x0000000087fff000
```

## Why manage memory?

So far the kernel only used memory reserved inside its own file: a 16 KiB
stack, a 256-byte keyboard buffer, a 128-byte line buffer. Their sizes were
fixed when we assembled the kernel. But much of what comes next needs memory
whose amount is only known while running: each program needs room for its
code and stack, and each file read needs a buffer. Something must keep
track of which memory is in use and which is free, and hand it out on
request: an **allocator**.

## Step 1: how much RAM is there?

Our kernel has been hard-coding hardware addresses (the UART at
`0x10000000`, the PLIC at `0x0c000000`). We could hard-code "128 MiB at
`0x80000000`" too, but QEMU lets you choose the amount (`-m 512M`), and a
real board has its own. Hard-coding would make the kernel either waste RAM or
use RAM that doesn't exist.

Instead we ask the **device tree**, the description of the hardware that
OpenSBI gives us at boot (its address arrives in `a1`). In text form, the part
we want looks like this:

```
/ {
    #address-cells = <2>;
    #size-cells = <2>;
    memory@80000000 {
        device_type = "memory";
        reg = <0x0 0x80000000 0x0 0x8000000>;   // base, size
    };
    ...
};
```

### The binary format

In memory, the tree is stored as a "flattened device tree" (that's what
`peek` showed you in step 3):

```
┌──────────────────┐
│ header           │  magic number d00dfeed, total size, offsets of the blocks
├──────────────────┤
│ structure block  │  the tree, as a list of 32-bit tokens
├──────────────────┤
│ strings block    │  property names: "reg", "compatible", ...
└──────────────────┘
```

The structure block is a sequence of tokens:

| Token | Followed by |
|-------|-------------|
| `1` BEGIN_NODE | the node's name, e.g. `memory@80000000\0` |
| `3` PROP | value length, offset of the name in the strings block, the value |
| `2` END_NODE | nothing |
| `4` NOP | nothing |
| `9` END | nothing: end of the tree |

Everything is padded to a multiple of 4 bytes. Nodes nest: a BEGIN_NODE
inside another one is its child.

[`dtb_find_memory`](../src/dtb.s) walks the tokens, counting the depth. When
it enters a node at depth 2 (a child of the root) whose name starts with
`memory`, it watches that node's properties until it finds one named `reg`.
Its value holds two 64-bit numbers: the RAM's base address and size.

### Big-endian

Device tree numbers are stored **big-endian** (most significant byte
first), while RISC-V is **little-endian** (least significant byte first).
The number `0x80000000` is stored like this:

```
big-endian (device tree):    80 00 00 00
little-endian (RISC-V):      00 00 00 80
```

So a plain `lw` would read the bytes in the wrong order. [`be32`](../src/dtb.s)
reads the four bytes one by one and puts each in its place with shifts:

```asm
    lbu     t0, 0(a0)           # 0x80
    ...
    slli    t0, t0, 24          # 0x80000000
    ...
    or      a0, t0, t1          # combine
```

## Step 2: what's free?

Not all RAM is ours to give out:

```
0x80000000 ┌──────────────┐
           │ OpenSBI      │  firmware: off limits (and protected, remember the panic)
0x80200000 ├──────────────┤
           │ kernel       │  our code, data, .bss, the stack
           │              │  ← __kernel_end
           ├──────────────┤
           │              │
           │  free pages  │  ← managed by the page allocator
           │              │
0x87e00000 ├──────────────┤
           │ device tree  │  still needed: reserved
           ├──────────────┤
           │  free pages  │
0x88000000 └──────────────┘  end of RAM
```

The linker script now defines **`__kernel_end`**, the first address after
the kernel, rounded up to a page boundary. The code uses it like any label:
`la a0, __kernel_end`. The pages from there to the end of RAM are free,
except those holding the device tree.

## Step 3: pages and the free list

Memory is handed out in **pages** of 4 KiB (4096 bytes). Why not any size?
Fixed sizes make the allocator very simple, and 4 KiB is the unit the
hardware uses for virtual memory, which comes in step 5. (General-purpose
allocators like C's `malloc` usually get their memory from a page allocator
like this one, then cut it into small pieces.)

### The free list

How do we remember which pages are free? The trick: **free pages store
the list themselves**. Nobody is using a free page, so we write in its first
8 bytes the address of the next free page:

```
free_list ──► ┌────────┐     ┌────────┐     ┌────────┐
              │ next ──┼───► │ next ──┼───► │ 0      │
              │        │     │        │     │        │
              │ page A │     │ page B │     │ page C │
              └────────┘     └────────┘     └────────┘
```

The list costs no extra memory at all, whatever the RAM size.

- **`page_alloc`** takes the first page: `free_list = page.next`. Then it
  fills the page with zeros, so no leftover data leaks into its new use
  (imagine a page that held a password, handed to another program).
- **`page_free`** puts the page in front: `page.next = free_list`, then
  `free_list = page`.

Both take a handful of instructions, with 128 MiB or 128 GiB of RAM.

That's a *stack* (last in, first out), so `free` then `alloc` gives back the
same page. And since [`page_init`](../src/page.s) frees pages from the lowest
address to the highest, the first `alloc` returns the highest page,
`0x87fff000`, and addresses go down from there.

### Rounding to pages

Rounding an address down to a page boundary means clearing its low 12 bits
(4096 = 2^12). `and` with `-4096` does it, since `-4096` in binary is
`...1111 0000 0000 0000`. Rounding up: add 4095 first, then round down.

```asm
    li      t0, -4096
    li      t1, 4095
    add     a0, a0, t1
    and     a0, a0, t0          # a0 rounded up to a page
```

Why `li t1, 4095` + `add` instead of `addi a0, a0, 4095`? An instruction is
32 bits, and `addi` has only 12 of them for its number: it accepts -2048 to
2047. The assembler refused 4095. That's the RISC-V trade-off: few, simple
instruction formats, and bigger constants go through a register.

## Catching bugs with `panic`

Freeing an address that isn't a page we manage would corrupt the free list,
and the damage would show up much later, somewhere unrelated. So
`page_free` checks the address first, and calls **`panic`** if it's wrong:

```
hobby> free 87fff001

*** KERNEL PANIC: page_free: address is not the start of a page
System halted.
```

`panic` (in [`trap.s`](../src/trap.s)) is now a function any code can call
with a message. Stopping right away, at the scene of the crime, makes bugs
far easier to find. This is what Linux's `BUG_ON()` and C's `assert()` do.

## Try it

```bash
make run
```

Then try `mem`, `alloc`, `free <address>`, and:

- **More RAM:** `make run MEM=512M`, then `mem`. The kernel found out by
  itself.
- **Watch the stack order:** `alloc`, `alloc`, free the first one, `alloc`
  again: you get the freed page back.
- **The double free bug:** `alloc` (say it gives `87fff000`), then
  `free 87fff000` twice, then `alloc` twice. You get **the same page
  twice**: the list now contains it two times. In a real system, two
  programs would share that page and overwrite each other's data. This is
  one of the most dangerous bugs in C programs, and attackers exploit it.
  Our `page_free` doesn't detect it (that would mean searching the whole
  list on every free).
- **Look inside a free page:** `alloc` a page, `free` it, then `peek` it.
  The first 8 bytes are the address of the next free page, stored
  little-endian.
- **Exercise:** make `page_free` fill the page with a recognizable pattern,
  like `0xdeadbeef`, before putting it on the list. If some code keeps using
  a page after freeing it (a *use-after-free* bug), it will read nonsense
  that's easy to spot with `peek`. Linux does this in debug mode.
- **Exercise:** add an `allocall` command that allocates pages until
  `page_alloc` returns 0, counts them, and checks the count matches the
  number of free pages. Then reboot, since you can't free them all by hand.

## Next

Every address so far has been **physical**: the address the hardware sees.
In step 5, we turn on **virtual memory** (paging): the CPU translates every
address through tables we control. It's what lets each program believe it
has the whole memory to itself, and what protects the kernel from programs.
Our page allocator provides the pages those tables are made of.
