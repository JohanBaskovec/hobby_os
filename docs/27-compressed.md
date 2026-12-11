# Step 27: compressed instructions

**Goal:** asm writes 2-byte instructions where it can, as GNU's
assembler does for RISC-V's "C" extension, byte for byte the same. The
kernel is assembled with them: its code is 20% smaller.

**Code:** [`user/asm.hob`](../user/asm.hob) (`compress`, `emit_branch`,
`insn_size`, `pad_code`), [`src/kernel.args`](../src/kernel.args),
[`tests/asm.py`](../tests/asm.py), [`tests/asm/compressed.s`](../tests/asm/compressed.s),
[`tests/asm/align.s`](../tests/asm/align.s), [`tests/asm/tie.s`](../tests/asm/tie.s)

## What you'll see

```
$ make
...
HOBBY_KERNEL=seed/kernel python3 tools/asmbuild.py build/kernel @src/kernel.args
    asm: wrote kernel (21234 bytes)
HOBBY_KERNEL=build/kernel python3 tools/asmbuild.py build/stage2/kernel @src/kernel.args
    asm: wrote kernel (21234 bytes)
cmp build/kernel build/stage2/kernel
    the kernel assembled itself into the same bytes.
```

The same size as before? The kernel's sections start on page boundaries
(4 KiB), so the file's size hardly moves. Inside, its code went from
16,312 bytes to 12,982: 1,667 of its 4,079 instructions are 2 bytes now.
And it's still the same, byte for byte, as what GNU's tools write with
`-march=rv64imac`, as the Makefile had them build the kernel until step 26.

In hobby_os, the option is `-march`:

```
hobby> asm evil2 lib.s evil.s
asm: wrote evil2 (1065 bytes)
hobby> asm -march=rv64imac evil3 lib.s evil.s
asm: wrote evil3 (927 bytes)
hobby> evil3
```

## Two bytes instead of four

Every instruction so far was 4 bytes. But most instructions in a program
are simple: `addi sp, sp, -16`, `ld ra, 8(sp)`, `mv a0, s0`, `ret`. The C
extension gives the most common ones a second, 2-byte encoding. The CPU
tells them apart by the low 2 bits: `11` for 4 bytes, `00`, `01` or `10`
for 2. A 2-byte instruction is expanded into its 4-byte twin as it's read;
nothing else changes.

```
addi a0, a0, 1      00150513      000000000001 01010 000 01010 0010011
                                  imm          rs1        rd    opcode
c.addi a0, 1        0505          000 0 01010 00001 01
                                      | rd    |     opcode
                                      |       imm[4:0]
                                      imm[5]
```

16 bits don't hold much, so each short form has limits:

- **One register for two.** `c.addi rd, imm` is `addi rd, rd, imm`: the
  destination is also the source. `addi a0, a1, 1` has no short form.
- **Small constants.** 6 bits: −32..31 for `c.addi`, `c.li`, `c.andi`.
  Loads and stores take offsets in steps of 4 or 8 (`c.ld`: 0, 8, ...
  248), since an aligned `ld`'s offset is a multiple of 8 anyway.
- **Eight registers.** Many forms have 3 bits for a register, not 5:
  x8-x15, that is `s0`, `s1`, `a0`-`a5`, the most used ones.
- **`sp` gets its own forms**, for the stack: `c.ldsp`/`c.sdsp` (any
  register, offsets to 504), `c.addi16sp` (`addi sp, sp, -512..496` in
  steps of 16), `c.addi4spn` (`addi a0, sp, 4..1020`: the address of a
  local).

`compress(word)`, in asm.hob, takes the 4-byte encoding asm built, and
returns its 2-byte form, or 0:

```
if op == 0x13 && f3 == 0 {                      // addi
    ...
    if rd == rs1 && imm != 0 && small {
        return 0x0001 | ci(rd, imm);            // c.addi
    }
```

`emit`, which every instruction goes through, uses it when compressed
instructions are on: with `-march=rv64imac` (the "c"), or after `.option
rvc` in a file (`.option norvc` turns them off).

### GNU's choices

The aim is still GNU's bytes, so asm must compress exactly what GNU's
assembler compresses. Its rules are in its source, as a table of forms
tried in order; asm.hob's tests (below) caught the ones I'd guessed wrong:

- `addi a0, a0, 0` is `c.mv a0, a0`, but `mv a0, zero` stays 4 bytes:
  `mv` is `c.mv` or nothing, even where `c.li a0, 0` would do.
- `addi zero, zero, 0` is `c.nop`, but `li zero, 0` isn't.
- `ret` and `jr t0` are `c.jr`, `jalr t0` is `c.jalr`; `jalr ra, 0(t0)`
  isn't, though it's the same instruction: written in full, GNU keeps it.
- `add a0, a1, a0` is `c.add a0, a1` (a + b = b + a), not `sub s0, a5,
  s0`.
- `la` and `call` never: their second instruction's constant is written
  by GNU's linker, after the assembler chose the sizes.
- A constant must be known on the line: `addi a0, a0, SMALL` is
  compressed if `.equ SMALL` is above it, as GNU does; pass 1 decides, and
  writes each instruction's size in a list, `insn_sizes`, that the next
  passes follow.

## Branches

`beqz s0, loop` has a short form too, `c.beqz`, and `j loop` has `c.j`.
But their constant is a distance, and with 2-byte instructions everywhere,
distances aren't known until sizes are, which aren't known until
distances are. That's the hard part.

What GNU does with a branch, depending on how far its label is:

| Distance        | `beqz s0, x` becomes                         | Size |
|-----------------|----------------------------------------------|------|
| −256..254       | `c.beqz s0, x`                               | 2    |
| −4096..4094     | `beq s0, zero, x`                            | 4    |
| further         | `c.bnez s0, 6` then `jal zero, x`            | 6    |

The last one is the **long form**: the opposite test, jumping over a `jal`,
which goes 1 MiB away. (`bnez` for `beqz`, `bge` for `blt`: flipping one
bit, 0x1000.) Without a short form (`blt a0, a1, x`, or without the "c"),
it's `bge a0, a1, 8` then `jal zero, x`: 8 bytes. A label in another
file or another section is always "further": GNU's assembler doesn't know
where the linker will put it.

So step 24's asm was wrong in a way no test showed: a branch to another
file was 4 bytes, GNU's 8, and a branch further than 4 KiB was an error
("too far"), which GNU turns into a long form. Both fixed.

`j x` is `c.j` within −2048..2046, else `jal zero, x`. `jal x` (with `ra`)
is always 4 bytes: there's no `c.jal` on RV64.

### The measure passes

Pass 1 can't know the distances: labels further down aren't there yet. So
there are more passes now, between pass 1 and the layout:

```
pass 1:    sizes from the operands; branches: a guess
measure:   again, each branch sized from the labels' places...
measure:   ...which moved, since branches changed size: again...
measure:   ...until a whole pass changes nothing
layout, pass 2
```

A measure pass is pass 1 again, but a label isn't defined, it's moved:
`define_label` writes its new offset. A branch to a label above uses where
the label is in this pass; to a label below, where the previous pass put
it. When a pass changes no size, nothing moved, so every distance it used
was the real one. The kernel takes 3 measure passes.

My first version was wrong in an instructive way: branches could only
grow. It ends for sure (sizes can't grow forever), and I thought it was
right: once a branch is long, it stays long, no harm done. But a label
below is where the *previous* pass put it, before the branches in between
grew. Seen from a branch, it's too close, or even behind it: a branch a
few bytes before its label measured it hundreds of bytes back, out of
`c.beqz`'s reach, grew to 4, and never shrank back. The fix is to let sizes go both
ways, as GNU does: the next pass corrects the mistake. (After 20 passes,
sizes may only grow, so that it ends whatever happens.)

### Two right answers

```
    beqz    a0, 1f
    .space  252
1:
```

As a `c.beqz`, the branch is 2 bytes, so `1:` is 254 bytes from it: it
reaches. As a `beq`, 4 bytes, so 256: too far for `c.beqz`, fine for
`beq`. Both are right, and GNU picks... it depends on its first guess.
The measure passes keep whatever the guess was.

To agree with GNU, asm must guess the same way. GNU's assembler cuts the
code into **fragments**, pieces that are fixed once written: one ends
after each branch and jump, each alignment and `.space`, after `la`'s
`auipc` and after `call`. In its first guess, a label below is at its
offset in its fragment, as if the fragment were at address 0: so a branch
far down a long file sees most labels below it as far behind it, and
starts long. asm's first measure pass does the same (`guessing`,
`new_frag`, `seen_at`), and `tests/asm/tie.s` checks that: six files,
each with a tie, and between the branch and its label a different thing
that starts a fragment, or nothing.

One difference is left: GNU's assembler also starts a fragment when its
block of memory for them is full, which depends on how GNU's tools were
compiled. In a tie, at such a place, asm and GNU can disagree. I haven't
seen it happen: programs full of branches at those exact distances only
found differences that were asm's own mistakes.

## Padding

In code, `.balign 8` fills the gap with nops. GNU's assembler fills it
with a 0 byte if the gap is odd (nothing runs there), a 2-byte nop
(`c.nop`) to get to a multiple of 4, then 4-byte nops. The `c.nop` even
without the "c": a CPU that can't run it never gets there either. Step 24
put zeros where GNU put the `c.nop`.

And `.balign 4` in code does nothing at all, without the "c" (`.balign 2`
with it): instructions are already aligned that much, so GNU's assembler
only notes the section's alignment. Its end gets padded, not the place of
the `.balign`:

```
.byte 1
.balign 4               # nothing here
.word 0x11223344        # at offset 1
```

That looked like a bug in GNU's assembler, until its source said why.
`tests/asm/align.s` checks both rules.

## The kernel

`kernel.args` has `-march=rv64imac` now. Two places in the kernel already
expected compressed instructions, from the days GNU's tools built it with
them:

- `stvec` needs the trap entry's address to be a multiple of 4 (its low 2
  bits choose a mode): `trap.s` has `.balign 4` before `trap_entry`, which
  now pads.
- The breakpoint handler moves `sepc` past the `ebreak`: 2 bytes, if it's a
  `c.ebreak`. It reads the instruction's low 2 bits to know.

`seed/kernel` is now this compressed kernel, assembled on step 26's seed
(copied from `build/kernel`; `seed/hobc` doesn't change).
`tools/seedcheck.py` checks that link too.

## Tests

Every test that compares asm with GNU runs twice now: as before, and as
`NAME_c`, with `-march=rv64imac` for both. The kernel runs once, as
`kernel.args` says.

- `compressed.s`: each short form at the edges of its limits (`lw a0,
  124(a1)`, `lw a0, 128(a1)`...), the cases above where GNU says no, and
  branches near, far, to another section, with `.option rvc` and `norvc`.
- `align.s`: the padding.
- `tie.s`: the ties.
- `rvcN`: random programs made for this: registers from x8-x15 more often,
  constants and offsets near the limits, branches to labels near and far
  (`.space` between them), in another section, in another file.

```bash
python3 tests/asm.py --random 40
```

To check the tests, I broke asm.hob on purpose, one rule at a time
("mutants": no fragment after `la`, no first guess, `c.addi16sp` up to 512,
`sub` both ways...): each broken asm must fail a test. Of 14, two passed
every test: `c.beqz` reaching only 254 bytes back, and `c.j` only 2044
forward. `compressed.s` and `tie_j.s` now have branches at exactly those
edges, and all 16 mutants fail.

## Try it

```bash
make && make test
```

```bash
make run
```

```
hobby> asm -march=rv64imac evil3 lib.s evil.s
hobby> evil3
hobby> asm @kernel.args
```

On your computer, with GNU's tools, see what they chose:

```bash
riscv64-unknown-elf-as -march=rv64imac -mno-relax tests/asm/compressed.s -o /tmp/c.o
```

```bash
riscv64-unknown-elf-objdump -d -M no-aliases /tmp/c.o | less
```

### Exercises

- **Relaxation**: `call f` is `auipc` + `jalr`, 8 bytes. If `f` is within
  1 MiB, `jal f` does it in 4. GNU's linker does that (without
  `-mno-relax`). The measure passes can do it too: a call is a branch
  that has a 4-byte and an 8-byte form.
- **The programs**: `evil` and `edit` are still assembled without the "c"
  (`edit` would go from 5,712 bytes to 4,792). `tools/asmbuild.py` could
  pass `-march=rv64imac`, as `kernel.args` does.
- **hobc**: the compiler writes its machine code itself, 4 bytes at a
  time. It could compress too. Its jumps are already measured (step 23):
  what would change?
- **`.option push` and `pop`**: save and restore `rvc`, for a file
  included in another.

## Next

A boot loader: QEMU still loads `build/kernel` from your computer. A small
loader will read the kernel from HobbyFS, so that `asm @kernel.args` and a
reboot run the kernel hobby_os just made.
