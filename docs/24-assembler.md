# Step 24: An assembler

**Goal:** the first step towards a hobby_os that rebuilds itself, kernel
included. The kernel is written in assembly, and until now only GNU's
tools on your computer could assemble it. This step adds **asm**, an
assembler written in Hob that runs inside hobby_os. For now it builds the
user programs written in assembly: `make` builds `evil` with it, inside
hobby_os, and the result is the same file, byte for byte, as the one GNU's
assembler and linker make.

**Code:** [`user/asm.hob`](../user/asm.hob),
[`tools/asmbuild.py`](../tools/asmbuild.py),
[`tests/asm.py`](../tests/asm.py) and [`tests/asm/`](../tests/asm/)

## What you'll see

```
hobby> asm evil2 lib.s evil.s
asm: wrote evil2 (1065 bytes)
hobby> cmp evil evil2
the same (1065 bytes)
```

`evil` on the disk was made by asm too, when `make` built it. The step 9
text editor, written in assembly before Hob existed, is on the disk as
well, as `edit.s`. Its 1,300 lines take a tenth of a second:

```
hobby> asm oldedit lib.s edit.s
asm: wrote oldedit (5712 bytes)
hobby> oldedit hello.txt
```

A mistake is reported like hobc reports one. With `add a0, a1, a8` on
line 2 of `bad.s` (there's no register a8):

```
hobby> asm x bad.s
bad.s:2:21: error: expected a register
[exited with code 1]
```

## What an assembler does

An assembler turns each line of text into bytes. For most lines this is
simple: look the instruction up in a table, read its operands, and put
them in the right bits. hobc's code generator already does the second half
(`emit.hob`). For example `add a0, a1, a2`:

```
funct7   rs2    rs1    funct3 rd     opcode
0000000  01100  01011  000    01010  0110011     = 0x00c58533
         a2=12  a1=11         a0=10
```

asm's table gives each instruction a **kind** (which operands it takes,
and in which format they go) and its **bits**: the opcode, funct3 and
funct7, which never change. The operands are then ORed in:

```
"add",  K_R, 0x00000033      rd, rs1, rs2
"sub",  K_R, 0x40000033
"addi", K_I, 0x00000013      rd, rs1, a 12-bit immediate
"ld",   K_LOAD, 0x00003003   rd, offset(rs1)
"beq",  K_BRANCH, 0x00000063 rs1, rs2, label
```

There are six formats (R, I, S, B, U, J). In B (branches) and J (`jal`)
the bits of the offset are shuffled, as step 11 showed; `emit_b` and
`emit_j` put them in place. asm knows 76 instructions: RV64I, the
multiplications and divisions (M), the CSR instructions (Zicsr), and the
privileged ones the kernel needs (`sret`, `wfi`, `sfence.vma`...). That's
everything in hobby_os's assembly, kernel included.

The rest of an assembler is about everything that isn't an instruction:
labels, constants, data, sections, and 38 **pseudo-instructions**.

## Two passes

```
    beqz    a0, done        # done: where is it?
    ...
done:
    ret
```

A branch needs the distance to its target, and the target can be further
down. hobc has the same problem, and solves it by remembering each jump
forward and patching it once the target is known (step 11). asm reads the
files twice instead:

1. **Pass 1** reads every line and only counts bytes. Each label gets its
   place: a section and an offset in it.
2. **The layout** decides where each section of each file goes in the
   program: now every label has an address.
3. **Pass 2** reads every line again and writes the bytes. A label further
   down already has its address.

For that to work, pass 1 must know the size of every line without knowing
any address. Every instruction is 4 bytes, so that's easy, except for `li`:
`li a0, 5` is one instruction, `li a0, 0x80200000` two, and some values
take up to eight. Its size depends on its value, so the value must be known
in pass 1: a number, or constants (`.equ`) defined above it, never a label.
asm checks it:

```
    li      a1, msg
li_label.s:2:17: error: this must be a number known here: constants defined above, no labels
```

(`la a1, msg` is the instruction for an address.) Each pass runs the same
code, `do_line`. A global, `cur_pass`, tells the few places that differ:
`put` writes the bytes only in pass 2, and a label's address is "unknown"
in pass 1 (`expr_unknown`), which is fine everywhere but in `li`.

### What GNU does that asm doesn't

GNU's assembler has two features that make sizes depend on addresses.

- **Compressed instructions** (the C extension): many common instructions
  have a 2-byte form, used when the operands are small enough. A branch
  has one too, if its target is near. Near or not, it depends on the size
  of everything in between, which may depend on other branches.
- **Relaxation**: `call f` is two instructions (`auipc` and `jalr`, which
  reach anywhere), but if `f` turns out to be close, the linker replaces
  them with a single `jal` and moves all the code after it.

Both make programs smaller: `edit` from the old editor's source is 5,712
bytes without them, 5,256 with relaxation, 4,336 with both. But both need
an assembler that guesses, computes the addresses, and fixes its guesses
until nothing changes. asm doesn't. When it's compared with GNU, GNU is
told not to do either:

```bash
riscv64-unknown-elf-as -march=rv64ima_zicsr_zifencei -mabi=lp64 -mno-relax
```

(no `c` in `-march`, and `-mno-relax`). Step 23 did the same kind of thing
in hobc: a branch that doesn't reach makes it compile the whole function
again, with long branches everywhere, rather than fix just that branch.

## Pseudo-instructions

Shorthands that become one or more real instructions:

| You write | It is |
|-----------|-------|
| `mv a0, a1` | `addi a0, a1, 0` |
| `not a0, a1` | `xori a0, a1, -1` |
| `beqz a0, L` | `beq a0, zero, L` |
| `bgt a0, a1, L` | `blt a1, a0, L` (swapped) |
| `ret` | `jalr zero, 0(ra)` |
| `csrr a0, sstatus` | `csrrs a0, sstatus, zero` |
| `call f` | `auipc ra, hi` + `jalr ra, lo(ra)` |
| `tail f` | `auipc t1, hi` + `jalr zero, lo(t1)` |
| `la a0, msg` | `auipc a0, hi` + `addi a0, a0, lo` |
| `li a0, 1234` | 1 to 8 instructions |

### `la` and `call`: auipc

`la a0, msg` must put an address in `a0`. The address is known (in pass
2), so `li` could do it, but `la` uses the distance from the instruction
instead: `auipc a0, hi` adds `hi << 12` to its own address (pc), then
`addi a0, a0, lo` adds the low 12 bits. Two instructions, whatever the
distance up to ±2 GiB, and the program works wherever it's loaded.

The low part is **signed**: `addi` adds -2048 to 2047. So when bit 11 of
the distance is set, `lo` is negative and `hi` must be one more:

```
distance = 0x1800:   lo = 0x800 - 0x1000 = -2048,  hi = 2
                     (2 << 12) - 2048 = 0x1800
hi = (distance + 0x800) >> 12;   lo = distance - (hi << 12)
```

That's all of `emit_pcrel`, used by `la`, `call` and `tail`.

### `li`: the same choices as GNU

To get the same bytes as GNU, asm must choose the same instructions for
each value. GNU's algorithm (`load_const`, in binutils' `tc-riscv.c`) is:

- -2048 to 2047: `addi rd, zero, value`;
- a 32-bit value: `lui rd, upper` (the top 20 bits), then
  `addiw rd, rd, lower` (the low 12, signed as above), leaving out either
  one if it's zero;
- anything bigger: shift the value right to remove the zeros at the bottom
  of its upper part, load that (recursively: the same algorithm), shift it
  back with `slli`, then `addi` the low 12 bits if they aren't 0.

```
li a0, 0x80200000      (the kernel's address)
    addiw a0, zero, 1025         0x401
    slli  a0, a0, 21             0x401 << 21 = 0x80200000

li a0, 0xffffffff
    addiw a0, zero, 1
    slli  a0, a0, 32             0x100000000
    addi  a0, a0, -1             0xffffffff
```

`0x80200000` doesn't fit in 32 *signed* bits (it's above 0x7fffffff):
`lui` would give 0xffffffff80200000. Hence the shift. In Hob, that's
two dozen lines, `load_const` in `asm.hob`. `tests/asm/li.s` checks about
forty values, chosen at the edges, and the random programs (below)
hundreds more.

## Sections, and the linker's work

A program has code, read-only data (strings), data, and `.bss` (variables
that start at zero). A file says which one each line goes to:

```
    .section .text.entry       # _start: must be first
    .text                      # code
    .section .rodata           # strings
    .data                      # variables with a value
    .bss                       # zeros
```

With GNU, each file is assembled into an **object file** (`.o`): the bytes
of each section, plus the list of places where an address is still
missing (relocations). Then the linker, `ld`, puts the sections of all the
files together, as a **linker script** says (`user/user.ld`), and fills in
the addresses. Then `objcopy` keeps only the bytes.

asm does all three at once, so there are no object files: it's given all
the files of a program at once (`asm evil lib.s evil.s`), and the layout
step between the passes is the linker's work. Each file's part of a
section is a **piece**. The layout follows `user.ld`:

```
0x40000000  .text.entry of each file    _start, from lib.s
            .text of each file          lib.s's functions, then evil.s's
            .rodata of each file
            .data of each file
            .bss of each file           zeros, written into the file: the
                                        kernel loads the file as it is
```

The details, each checked against GNU:

- each piece starts at a multiple of its **alignment**: 4 for code, 1 for
  data, unless a `.balign` (or `.align`, `.p2align`) in it asks for more;
- a group starts at a multiple of the largest alignment in it;
- GNU's assembler pads the end of a piece of code with `nop`s up to its
  alignment; between pieces, the gaps are zeros;
- `.balign` in code pads with `nop`s (they could be executed), in data
  with zeros.

### Names

A label belongs to its file: `lib.s` and `evil.s` may both have a `loop:`.
`.global name` makes a label visible to the other files (`_start`, `print`,
`exit`...). Symbols are found in a hash table, as in hobc (step 22): the
key is the name and the file. A second table holds the names that are
`.global`, filled after pass 1. `.equ` constants belong to their file
too.

**Numeric labels**, `1:`, can be defined many times. `1b` means the
nearest `1:` before, `1f` the nearest after:

```
1:  remu    t2, a0, t1         # the loop of print_dec
    ...
    bnez    a0, 1b
```

Pass 1 lists them all, in order. Pass 2 counts them as it meets them, so
at each line it knows where it is in the list: `1b` searches backwards
from there, `1f` forwards.

### Expressions

Operands can be calculations: `.equ STACK_TOP, KERNEL + 64 * 1024`,
`li a0, 'A'`, `.byte msg_end - msg`. Watch out: GNU's assembler doesn't
use C's priorities, nor Hob's:

| Tightest | `-x` `~x` |
|----------|-----------|
| | `*` `/` `%` `<<` `>>` |
| | <code>&#124;</code> `&` `^` |
| Loosest | `+` `-` |

So `A + B | 8` is `A + (B | 8)`, and `1 << A + 1` is `(1 << A) + 1`. asm
follows GNU, so that the same source means the same thing. Its parser is
step 11's: one function per level.

## Same bytes as GNU

How do we know asm is right? The same way as hobc in step 18: it must
write the very same bytes as a tool we trust. `make test` now also runs
[`tests/asm.py`](../tests/asm.py), which builds each test with GNU's tools
(the reference), runs asm in hobby_os, and compares:

```
Running 30 assembler tests...
30/30 passed
```

- `tests/asm/insts.s`: every instruction, with every register somewhere;
- `pseudo.s`: the shorthands, branches backwards and forwards, `la`,
  `call`, `tail` to labels 3,000 bytes away;
- `li.s`: values at every edge of `li`'s algorithm;
- `data.s`: directives, strings with escapes, expressions, alignments,
  sections;
- `two_a.s` and `two_b.s`: two files with labels of the same name,
  `.global`, and their pieces put together;
- `evil` and `edit`, the real programs;
- two random programs: 300 `li` with values of every shape, and 300
  loads, stores, branches and jumps between random labels.
  `python3 tests/asm.py --random 40` makes 40 of them.

And 21 error tests in `tests/asm/errors/`, each with its message.

Only one bug showed up in asm itself: `lib.s` stopped it at its line 137:

```
    addi    t2, t2, '0'
lib.s:137:24: error: unexpected text after the operands
```

To find where a comment starts, asm looks for a `#` outside strings and
character constants. After the `'` that opens `'0'`, it skipped one
character, then saw the closing `'`... as the opening of another
character constant, which swallowed the end of the line. A real source
file is a better test than any made-up one.

Are the tests good enough to catch a bug? As in step 21, eight deliberate
mistakes, each tried alone (a **mutant**): `li` adding a zero low part, a
branch's bit 12 taken from bit 11, no group alignment, no `nop`s at the end
of code, `auipc` without the rounding, zeros instead of `nop`s in code,
`bgt` not swapped, `li`'s 32-bit test off by one bit. The tests catch every
one of them.

## The build

`make` now builds `asm` with hobc, like every program in Hob, then `evil`
with asm, inside hobby_os, by
[`tools/asmbuild.py`](../tools/asmbuild.py): a small disk with asm and
the `.s` files, and the command typed in hobby_os's shell:

```
python3 tools/asmbuild.py build/user/evil user/lib.s user/evil.s
    asm: wrote evil (1065 bytes)
```

The assembly sources (`lib.s`, `evil.s`, `edit.s`) are on the disk too.
GNU's assembler is still needed, for the kernel, and as the tests'
reference.

`evil` is 1,065 bytes now, 863 before: GNU used to build it with
compressed instructions and relaxation.

## Try it

```
hobby> asm evil2 lib.s evil.s
hobby> cmp evil evil2
hobby> asm oldedit lib.s edit.s
hobby> oldedit hello.txt
```

Change `evil.s` with `edit evil.s` (add a mistake, or a fifth test), and
assemble it again. On your computer:

```bash
make test
```

```bash
python3 tests/asm.py --random 40
```

### Exercises

- **Compressed instructions**: `addi sp, sp, -16` has a 2-byte form
  (`c.addi16sp`). Add the forms that don't depend on addresses (`c.mv`,
  `c.addi`, `c.ld`, `c.sd`...). What happens to `.balign` in code? To the
  branches?
- **Relaxation**: make `call f` a single `jal` when `f` is within ±1 MiB.
  Pass 1 can't know. How many passes do you need? Do they always end?
- **A listing**: `asm -l` could print each line with its address and its
  bytes, as `as -al` does. Useful to check an instruction's encoding.
- **`.equ` with labels**: `.equ LEN, msg_end - msg`. The value isn't known
  in pass 1. Where could it still be used?

## Next

The kernel. Its 18 files use what asm can't do yet: `.include` (for
`riscv.inc` and `trap.inc`), a different linker script (`src/linker.ld`,
at 0x80200000, with its own sections and symbols), and GNU builds it with
compressed instructions. Once asm can assemble it, hobby_os can rebuild
its own kernel, then boot it.
