# Step 30: parts of the kernel in Hob

**Goal:** write kernel code in Hob. hobc compiles whole programs: a
runtime, a `main`, system calls. A part of the kernel is different. The
kernel's assembly calls its functions, it calls the kernel's own, and
there's no program around it. `hobc -k` compiles a file of functions into
a `.s` file. asm assembles that file with the rest of the kernel. The
first part to move is the device tree reader, `dtb.s`, which becomes
`dtb.hob`.

**Code:** [`src/dtb.hob`](../src/dtb.hob) (it was `src/dtb.s`),
[`src/hobrt.s`](../src/hobrt.s) (`hob_panic`),
[`user/hobc.hob`](../user/hobc.hob) (`-k`, `write_part`),
[`user/hob/runtime.hob`](../user/hob/runtime.hob) (`kernel_runtime_code`),
[`user/hob/decl.hob`](../user/hob/decl.hob) and
[`user/hob/expr.hob`](../user/hob/expr.hob) (functions without a body),
[`src/kernel.args`](../src/kernel.args), the [`Makefile`](../Makefile),
[`tools/hobbuild.py`](../tools/hobbuild.py) (`-k`),
[`tests/boot.py`](../tests/boot.py)

## What you'll see

hobby_os can now rebuild its kernel from Hob as well as from assembly:

```
hobby> hobc -k dtb.hob
hobc: wrote dtb.s (6834 bytes)
hobby> asm @kernel.args
asm: wrote kernel (28704 bytes)
hobby> reboot
...
hobby_os 0.11 - booted on hart 0
RAM: 128 MiB at 0x0000000080000000, 32239 pages of 4 KiB free
```

The RAM line comes from Hob code. When that code makes a mistake, the
kernel stops with the message a Hob program would print:

```
*** KERNEL PANIC: index 40 out of bounds (length 40), line 66 (in Hob code)
System halted.
```

## What a part of the kernel is not

A Hob program, as hobc writes it, is a whole file loaded at 0x40000000. Its
runtime runs first: it sets up the globals and the stack, calls `main`,
and turns `main`'s result into an `exit` system call. Its panics print
with the `write` system call. `std.hob` is mostly system calls too.

None of that works inside the kernel. The kernel *is* what system calls
call, and it has its own stack and its own globals. So a part of the
kernel is only functions:

- **No `main`**: the kernel calls the functions it needs, by name.
- **No global variables**: they would need a place in the kernel's memory
  and a way to be set up. The kernel's globals stay in its assembly, which
  passes them as arguments. hobc refuses a global with `-k`.
- **No `std.hob`**: its `print` is a system call.
- **Calls to the kernel**: a part needs a way to call `uart_puts`, say,
  which is written in assembly.

## Not an object file: a `.s` file

A C compiler writes an *object file* for each source file. It holds the
machine code, a symbol table ("`dtb_find_memory` is at offset 0x1a4"),
and *relocations* ("the 8 bytes at 0x2c call `uart_puts`: patch them once
you know where it is"). A linker then puts the object files together.

hobby_os has no object files and no linker. asm reads every `.s` file of
the kernel at once and writes the kernel directly (step 25). So `hobc -k`
writes what asm reads: assembly. It doesn't write `addi sp, sp, -16`
though. hobc already has the bytes, so it writes them as `.word`s:

```
# dtb.s - written by hobc -k from dtb.hob: change that file, not this one.
# A part of the kernel in Hob, as machine code (docs/30-kernel-in-hob.md).

.section .text
.balign 4
    .word   0x00060693, 0x00058613, 0x00050593, 0x00100513
    ...
    call    hob_panic
    .word   0x00000000

.global be32
be32:
    .word   0xff010113, 0x00113423, 0x00813023, 0x00010413
    ...
.global dtb_find_memory
dtb_find_memory:
    ...
    .word   0x01010113, 0x00008067, 0x6f6d656d
    .word   0x65727972, 0x00000067
```

The `.s` file does an object file's job:

- **The symbol table** is the labels. hobc knows where each function
  starts, from its first pass. Each function gets `.global name` and
  `name:`, so `call dtb_find_memory` in `kernel.s` finds it.
- **The relocations** are the `call` lines. Where hobc's code calls one of
  the kernel's functions, it writes `call name`. asm assembles it into
  `auipc ra, ...; jalr ra, ...(ra)`, with the real distance.
- **Everything else stays as hobc wrote it.** Most of the code would need
  no patching anyway, because hobc's code is *position-independent*. A
  `jal` to another function, a branch, a `j` are relative to the pc. A
  string is reached with `auipc` (the pc plus a number), also relative.
  The code works wherever asm puts it, as long as its bytes stay together.
  (The words `0x6f6d656d...` at the end are the string `"memory"` and
  `"reg"`, as little-endian words; a tail shorter than 4 bytes would be
  `.byte`s.)

GCC writes assembly too, and its assembler then writes the object file.
GCC writes instructions, though, not words. Instructions are easier to
read; words were easier to write here.

The code before the first label is the runtime of a part of the kernel:
its panics, below.

## Calling the kernel: a function without a body

To call `uart_puts`, the Hob code must know it exists and what it takes.
So we declare it like any function, without the body:

```
fn uart_putc(c: u8);
fn say(s: []const u8) {
    for i: i64 in 0..s.len { uart_putc(s[i]); }
}
```

For the type checker it's a function like any other: its parameters and
its result are checked at every call. In hobc's table of names, its
position (`g.value`) is `OUTSIDE` (-2), and pass 2 skips it.

A call to it is compiled as an ordinary call, up to the jump itself.
`emit_call_outside` (in `emit.hob`) remembers the position and the name,
and leaves 8 bytes there, `auipc ra, 0; jalr ra, 0(ra)`. `write_part`
writes `call name` in their place. hobc's other calls are a single `jal`,
which reaches ±1 MiB. The `call` pair reaches anywhere, since hobc can't
know how far the kernel's function will be.

Without `-k`, a body-less function is an error. A program has no kernel
to link with:

```
outside_no_k.hob:1:20: error: a function without a body is the kernel's: only in a part of the kernel (hobc -k)
```

## The calling convention: nothing to do

`kernel.s` calls `dtb_find_memory` exactly as it called the assembly
version:

```
    mv      a0, s1
    call    dtb_find_memory     # a0 = base, a1 = size
```

That works without any glue code because Hob's functions already follow
the RISC-V calling convention that the kernel's assembly uses:

| | Hob (steps 12, 21) | the kernel's assembly |
|---|---|---|
| arguments | a0-a7 | a0-a7 |
| results | a0, and a1 for a second one | the same |
| s0-s11 | saved by whoever uses them | the same |
| t0-t6, a0-a7 | anyone may change them | the same |
| sp | aligned to 16 | the same |

`dtb_find_memory` returns `(i64, i64)`, a base and a size. Since step 20
two results come back in a0 and a1, which is where the old assembly put
them. One detail is on hobc's side. Hob keeps its temporaries in t3-t6,
and an assembly function may change them, so hobc saves them around a
call to the kernel, as it does around a call to another Hob function.

## The panics: `hob_panic`

Hob checks things at run time: an index or a slice out of bounds, a null
pointer, a division by zero, a function that ends without its `return`.
In a program, the runtime prints a message and exits with code 255. A
part of the kernel gets a smaller runtime (`kernel_runtime_code` in
`runtime.hob`): five stubs that put the details in order and call the
kernel.

```
hob_panic(a0 = what, a1 = the line, a2..a4 = the numbers)
   what: 1 index (a2 = index, a3 = length), 2 slice (a2, a3 = start, end;
   a4 = length), 3 no return, 4 null pointer, 5 division by zero
```

`hob_panic`, in [`src/hobrt.s`](../src/hobrt.s), prints the same message
as a program would, through the UART, and stops the machine as `panic`
does: interrupts off, then `wfi` forever. A kernel can't exit. The
message says "in Hob code", since the line number is a line of a `.hob`
file.

So the first `call` in every `.s` file that hobc writes is
`call hob_panic`.

## dtb.hob: the same, checked

[`src/dtb.hob`](../src/dtb.hob) says what `dtb.s` said. It walks the
device tree's tokens, finds the node called `memory...` just below the
root, and reads its `reg` property. Most of it reads like the assembly
did, a little shorter:

```
fn be32(dtb: []const u8, at: i64) -> i64 {
    return (dtb[at] as i64) << 24 | (dtb[at + 1] as i64) << 16
        | (dtb[at + 2] as i64) << 8 | dtb[at + 3] as i64;
}
```

One thing is new. The kernel gets the tree as an address, a bare number.
In Hob it becomes a slice, of the size the tree's header gives:

```
    dtb: []const u8 = (address as *u8)[0..dtb_total_size(address)];
```

From then on, every `dtb[i]` is checked. The assembly read wherever the
tree's offsets pointed. A damaged tree, with an offset too big or a name
without its 0, made it read whatever came next in memory. The Hob version
stops at the tree's last byte, with a panic that gives the line. It's the
same reason we moved programs to Hob in step 16.

`tests/boot.py` checks this inside hobby_os. It puts the kernel's sources
on a disk, with `dtb.hob` changed to read 4 bytes at offset 40 of the
40-byte header:

```
    at: i64 = be32(header(address), 40); // 40: past the end
```

Then it runs `hobc -k dtb.hob` and `asm @kernel.args`, and boots the new
kernel. It must stop with
`index 40 out of bounds (length 40), line 66 (in Hob code)`. Line 66 is in
`be32`, which does the reading.

## The cost

| | code |
|---|---|
| `dtb.s` in assembly, with compressed instructions | 377 bytes |
| `dtb.s` in assembly, without them | 527 bytes |
| `dtb.hob`, by `hobc -k` | 1,732 bytes |

The Hob version is 4.6 times bigger. Most of the difference comes from:

- **Stack frames**: every function saves ra and s0, and the s-registers it
  uses, even `up4`, which is one `addi` and one `andi`. The assembly
  version's `be32` used only t-registers and had no frame at all.
- **The checks**: each `dtb[i]` compares and branches, with a call to the
  panic stub ready (a few instructions each time).
- **4-byte instructions**: hobc doesn't write compressed instructions (step
  27 taught them to asm, not to hobc), and asm can't compress a `.word`.
- **Copies between registers**, to put arguments in place, that a person
  would have avoided.

The kernel went from 24,608 to 28,704 bytes. That's exactly 4 KiB more,
because the code crossed a page boundary: `linker.ld` starts each
section on a new 4,096-byte page. It still fits in a fraction of one of the 32,000 pages, and code
that reads the device tree once at boot doesn't need to be fast. The
exercises below bring some of it back.

## The build

The Makefile treats every `src/*.hob` as a part of the kernel:

```
$(KERNEL_PARTS): $(BUILD)/%.s: src/%.hob $(HOBC) disk/std.hob | $(SEED_KERNEL)
	$(ON_SEED) python3 tools/hobbuild.py -k $< $@
```

`hobbuild.py -k` boots hobby_os, types `hobc -k dtb.hob`, and copies
`dtb.s` out of the disk, into `build/dtb.s`. The generated file isn't in
`src/`, and isn't in git: `dtb.hob` is the source. `kernel.args` still
lists `dtb.s` where `dtb.s` always was. asmbuild.py, `tests/asm.py`
(which compares asm with GNU's assembler, kernel included) and
`tests/boot.py` look in `build/` for a file that isn't in `src/`. The
disk gets both, `dtb.hob` and the `dtb.s` built from it. In hobby_os's
shell, `hobc -k dtb.hob` writes a new `dtb.s` next to the other
sources.

The order matters. The kernel needs `build/dtb.s`, which needs hobc, which
is built from `seed/hobc` in three stages. The seed doesn't know `-k`, and
doesn't need to: stage 1, built by the seed from the new sources, does.

## The tests

- `tests/boot.py` builds the kernel from `dtb.hob` in hobby_os
  (`hobc -k`, then `asm @kernel.args`), reboots, and checks the RAM line.
  Then it checks the panic, as shown above.
- `tests/run.py` has a new kind of test, whose first line is
  `// hobc -k`. It runs `hobc -k NAME.hob`, then shows `NAME.s` without
  its `.word` and `.byte` lines. What's left is the labels and the calls,
  which don't change when the code generator does.
  [`tests/programs/kernel_part.hob`](../tests/programs/kernel_part.hob)
  checks them, and [`tests/errors/`](../tests/errors) has the two new
  errors: `kernel_global` and `outside_no_k`.
- `tests/asm.py` still checks that asm assembles the whole kernel, now
  with `dtb.s` from hobc, into the same bytes as GNU's assembler.

## Try it

```bash
make run
```

```
hobby> hobc -k dtb.hob
hobc: wrote dtb.s (6834 bytes)
hobby> cat dtb.s
```

The `.word`s are dtb.hob's machine code. To see them as instructions:

```bash
make dump | less
```

dtb.hob's code comes right after `hob_panic`'s (`kernel.args` lists
`hobrt.s`, then `dtb.s`). It starts with its panic stubs, `mv a3,a2` and
so on.

Change the kernel in Hob. In `dtb.hob`, make `dtb_find_memory` return
half the size it found:

```
                return be64(dtb, at + 8), be64(dtb, at + 16) / 2;
```

```
hobby> hobc -k dtb.hob
hobby> asm @kernel.args
hobby> reboot
...
RAM: 64 MiB at 0x0000000080000000, 15857 pages of 4 KiB free
```

`make newdisk` puts the original back.

### Exercises

- **Call the kernel**: declare `fn uart_putc(c: u8);` in dtb.hob, and
  print the memory node's full name ("memory@80000000") when
  `dtb_find_memory` finds it. `name_length` tells you how many characters
  to print.
- **A smaller frame**: `be32` and `up4` call nothing, but hobc saves ra
  and s0 anyway. Make hobc skip the frame of a function that has no calls
  and no variables on the stack (a *leaf* function). Measure dtb.s before
  and after, and the programs too.
- **More of the kernel in Hob**: `print.s`'s `print_dec` is a good next
  candidate. It calls `uart_putc` and uses only its stack. Then
  `string.s`. Which parts can't move, and why? Think of `trap.s`, which
  saves every register, and `kernel.s`, which runs before there's a stack.
- **Globals for the kernel**: allow a global in a part of the kernel by
  writing it into the `.s` file, in a `.section .data` of its own, with a
  label. hobc would then have to reach it with `auipc` and a relocation,
  like a call: what would `write_part` write?
- **Instructions, not words**: write `dtb.s` with real instructions
  (`addi sp, sp, -16`) instead of words, using the disassembler of
  `make dump` as a model. asm would then compress it.

## Next

That's the roadmap done. Since step 26, hobby_os builds itself: its kernel,
its compiler and its assembler, all from its own sources and from inside
itself. Since this step, it does so partly in its own language. Some
directions from here: more of the kernel in Hob; a better code generator
(leaf functions, compressed instructions) to pay for it; `chdir` and a
shell in Hob; or a real board, since OpenSBI and the virtio disk exist on
real hardware too.
