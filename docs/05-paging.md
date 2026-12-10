# Step 5: Virtual memory (paging)

**Goal:** make the CPU translate every address through page tables that the
kernel controls, and use that to protect the kernel's code and data.

**Code:**
[`src/vm.s`](../src/vm.s) (page tables, turning paging on, translating),
[`src/linker.ld`](../src/linker.ld) (code, constants and data on separate pages),
[`src/kernel.s`](../src/kernel.s) (start-up: calls `vm_init`),
[`src/shell.s`](../src/shell.s) (new commands `translate` and `poke`)

## What you'll see

```
hobby_os 0.5 - booted on hart 0
RAM: 128 MiB at 0x0000000080000000, 32246 pages of 4 KiB free
Virtual memory on (Sv39), page tables use 69 pages

hobby> translate 80200000
Virtual address:  0x0000000080200000
Level 2 table at 0x0000000087fff000, index 2: entry 0x0000000021ffe801
  -> points to the level 1 table at 0x0000000087ffa000
Level 1 table at 0x0000000087ffa000, index 1: entry 0x0000000021ffe401
  -> points to the level 0 table at 0x0000000087ff9000
Level 0 table at 0x0000000087ff9000, index 0: entry 0x00000000200800cb
  -> page at 0x0000000080200000, flags R-X--AD
Offset in the page: 0x0000000000000000
Physical address: 0x0000000080200000
```

## The idea

Until now, an address in an instruction like `ld t0, 0(a0)` went straight to
the memory chips: a **physical address**. With paging on, every address the
CPU uses (to fetch instructions, to load, to store) is a **virtual address**.
The CPU translates it into a physical address using **page tables**: data
structures the kernel builds in ordinary memory.

```
                      ┌──────────────┐
  virtual address ──► │  page tables │ ──► physical address ──► RAM / device
  (what code uses)    │ (set by the  │     (what the hardware sees)
                      │   kernel)    │
                      └──────────────┘
```

Translation works per **page** (4 KiB): the low 12 bits of the address (the
position inside the page) pass through unchanged, and only the page number is
translated. Each page can be:

- mapped anywhere in physical memory, or not mapped at all,
- readable, writable and/or executable, separately,
- reserved to the kernel or open to user programs.

This one mechanism is behind most of what makes a modern OS work:

| Feature | How paging does it |
|---------|-------------------|
| Each program has its own memory | each program gets its own page tables |
| Programs can't touch the kernel | kernel pages aren't marked "user" |
| Code can't be overwritten | code pages aren't writable |
| Data can't be run as code | data pages aren't executable |
| A null pointer crashes cleanly | address 0 isn't mapped |
| Programs bigger than RAM | unmapped pages are fetched from disk on access |
| Sharing memory between programs | two tables point to the same physical page |

We start with the kernel's own page table. Programs get theirs in step 7.

## Sv39: a tree of tables

A single flat table listing every page would be enormous: 2^27 pages of
virtual address space × 8 bytes per entry = 1 GiB. Instead, RISC-V's
**Sv39** scheme ("39-bit virtual addresses") uses a tree, 3 levels deep. Each
table is one page holding 512 entries of 8 bytes, and the virtual address is
cut into pieces that index each level:

```
   38        30 29        21 20        12 11            0
  ┌────────────┬────────────┬────────────┬───────────────┐
  │  VPN[2]    │  VPN[1]    │  VPN[0]    │    offset     │
  │  9 bits    │  9 bits    │  9 bits    │    12 bits    │
  └─────┬──────┴─────┬──────┴─────┬──────┴───────┬───────┘
        │            │            │              │
        ▼            ▼            ▼              │
   ┌─────────┐  ┌─────────┐  ┌─────────┐         │
   │ level 2 │─►│ level 1 │─►│ level 0 │─► page ─┴─► physical address
   │ (root)  │  │  table  │  │  table  │
   └─────────┘  └─────────┘  └─────────┘
       ▲
      satp
```

9 bits pick one of 512 entries. Tables only exist where something is mapped,
so a small address space needs few tables: our whole kernel and 128 MiB of
RAM take 69 pages (276 KiB).

Let's follow `0x80200000` (the start of our kernel) using the output above:

- **VPN[2]** = bits 30-38 = `2`. Entry 2 of the root table points to a
  level 1 table.
- **VPN[1]** = bits 21-29 = `1`. Entry 1 of that table points to a level 0
  table.
- **VPN[0]** = bits 12-20 = `0`. Entry 0 of the level 0 table gives the page:
  `0x80200000`.
- **Offset** = bits 0-11 = `0`. Physical address = `0x80200000` + 0.

The `translate` command does exactly this walk in software and prints each
step. The hardware does it on every memory access (well, almost: see the TLB
below).

## Page table entries

Each entry is 64 bits:

```
   53                     10  9  8  7   6   5   4   3   2   1   0
  ┌─────────────────────────┬─────┬───┬───┬───┬───┬───┬───┬───┬───┐
  │ PPN: physical page no.  │ RSW │ D │ A │ G │ U │ X │ W │ R │ V │
  └─────────────────────────┴─────┴───┴───┴───┴───┴───┴───┴───┴───┘
```

- **V** (valid): if 0, the rest is ignored, and any access faults.
- **R, W, X**: readable, writable, executable. If all three are 0, the entry
  points to the next-level table instead of a page.
- **U**: user programs may access this page. Not set for any kernel page.
- **A, D** (accessed, dirty): set when the page has been used / written.
  Some processors set them themselves, others trap. We set them in advance.
- **PPN** (physical page number): the physical address divided by 4096.

Decoding the level 0 entry above, `0x200800cb`:

- `0x200800cb >> 10` = `0x80200`, the PPN. × 4096 = `0x80200000`.
- `0xcb` = `1100 1011` in binary: D, A, X, R, V. Code: readable and
  executable, **not writable**.

## Our kernel's mappings

[`vm_init`](../src/vm.s) creates the root table, maps each region with
[`vm_map`](../src/vm.s), which creates the intermediate tables as needed
(with [`vm_walk`](../src/vm.s) and our page allocator), then turns paging on.

| Region | Addresses | Permissions |
|--------|-----------|-------------|
| PLIC | `0x0c000000`, 4 MiB | `RW-` |
| UART | `0x10000000`, 1 page | `RW-` |
| kernel code | `__text_start` – `__text_end` | `R-X` |
| kernel constants | `__rodata_start` – `__rodata_end` | `R--` |
| kernel variables, stack | `__data_start` – `__kernel_end` | `RW-` |
| the rest of RAM | `__kernel_end` – end of RAM | `RW-` |

Every page is mapped to the **same** physical address ("identity mapping").
Our addresses don't change, so the kernel keeps running as before. Programs
in step 7 will get different mappings.

Nothing is executable *and* writable. This rule is called **W^X** ("write
xor execute"), and it blocks a whole family of attacks where malicious data
is written into memory and then executed. Permissions apply per page, so the
[linker script](../src/linker.ld) now starts code, constants and variables
each on a new page (`. = ALIGN(4096)`). As a side effect, the linker's
"RWX segment" warning went away, and we removed the option that silenced it.

What's **not** mapped matters just as much: address 0 (so null pointers
crash cleanly), OpenSBI's memory, the boot ROM.

## Turning it on

```asm
    srli    t0, s0, 12          # root table's page number
    li      t1, 8 << 60         # mode 8 = Sv39
    or      t0, t0, t1
    csrw    satp, t0            # from the next instruction on: translated
    sfence.vma zero, zero
```

The **`satp`** register holds the mode and the root table's page number.
Right after `csrw satp`, the next instruction is fetched through the page
tables. This only works because we mapped the kernel code to itself: if
`0x80200xxx` translated somewhere else, the CPU would fetch garbage.

### The TLB

Walking 3 tables on every memory access would make each access 4 times
slower. So the CPU keeps recent translations in a small cache, the **TLB**
(Translation Lookaside Buffer). The catch: when the kernel changes a page
table, the TLB may still hold the old translation. **`sfence.vma`** empties
it. Forgetting it causes some of the most confusing bugs in kernel
development: the change works sometimes, and sometimes not.

## Page faults

When a translation fails (entry not valid, or the access isn't allowed), the
CPU raises a **page fault**, a new kind of exception:

| scause | Exception |
|--------|-----------|
| 12 | instruction page fault (fetching code) |
| 13 | load page fault (reading) |
| 15 | store page fault (writing) |

`stval` holds the virtual address that failed. In our kernel, a page fault
is a bug, so it panics. Later, page faults become a tool: when a program
touches a page that isn't there yet, the kernel can create it on the spot
and resume the program as if nothing happened. That's how programs get
memory on demand, and how they can use more memory than there is RAM.

`peek` and `poke` now ask the page table first (with
[`vm_translate`](../src/vm.s)) and refuse unmapped addresses instead of
crashing. `poke` deliberately doesn't check permissions, so you can watch the
hardware enforce them.

## Try it

```bash
make run
```

- `translate 80200000` (code), `translate 80202000` (constants), and
  `translate` an address from `alloc`. Compare the flags.
- `translate 0`: the walk stops at level 1, nothing is mapped there.
  `peek 0` and `peek 80000000` now say "not mapped" instead of crashing.
- **Write protection:** `poke 80202000 41` tries to write into the kernel's
  constants. The hardware refuses: **store page fault**, with `stval` =
  `0x80202000` and `sepc` = the `sb` instruction inside `cmd_poke` (find it
  with `make dump`).
- **Allowed writes:** `alloc`, then `poke` a byte into that page and `peek`
  it.
- **Saw off the branch you're sitting on:** the root page table is the first
  page allocated by `vm_init`, so it's at the top of RAM: `0x87fff000` with
  128 MiB. Its entry 0 maps the first GiB of addresses, which includes the
  UART. Run `poke 87fff000 0`. The entry becomes invalid, the UART vanishes
  from the kernel's view, and the system freezes without a word. It can't
  even print the panic message, because printing needs the UART: the panic
  itself page faults, and so does that panic, and so on. The kernel's page
  table is the most powerful data structure in the system.
- **Exercise: make a page read-only by hand.** `alloc` a page, `translate`
  it to find its level 0 entry (the table's address + index × 8), and `poke`
  the entry's lowest byte to clear the W bit (bit 2): `c7` becomes `c3`.
  `translate` confirms the flags are now `R----AD`. Then `poke` the page
  itself... and the write goes through anyway! `alloc` had just written
  zeros into that page, so the TLB still holds the old translation, with
  write permission. Now add `sfence.vma zero, zero` just before the `sb` in
  `cmd_poke`, rebuild, and repeat: this time you get a store page fault. Every
  time the kernel changes a page table, it must flush the TLB.
- **Exercise: megapages.** An entry at level 1 with R, W or X set maps a
  whole 2 MiB "megapage" directly, with no level 0 table. Mapping the free
  RAM with megapages would cut the page tables from 69 pages to about 6, and
  make the TLB more effective. `vm_walk` and `vm_print_walk` would need to
  stop early when they meet such an entry.

## Next

Step 6: **a disk and a file system**. We'll write a driver for QEMU's
virtual disk (virtio), and a simple file system to store named files on it.
That's where the compiler's source files will live one day.
