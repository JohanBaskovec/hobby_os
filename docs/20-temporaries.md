# Step 20: Temporaries in registers

**Goal:** a better code generator, the first change to hobc that isn't
about the language. Values that wait in the middle of an expression are
kept in registers instead of on the stack. Constants go inside the
instructions. A value is computed directly in the register where it's
needed. Every program gets about 25% smaller, and so does the compiler,
which also gets faster: it compiles itself with 25% fewer instructions.

**Code:**
[`user/hob/expr.hob`](../user/hob/expr.hob) (the temporaries: `tmp_push`
and the others, at the end; immediates: `op_imm`, `compare_imm`;
`try_retarget`), [`user/hob/stmt.hob`](../user/hob/stmt.hob) (assignments
and `return` use them), [`user/hob/emit.hob`](../user/hob/emit.hob)
(`label_pos`), [`tests/programs/temps.hob`](../tests/programs/temps.hob)

## What you'll see

The same programs, built by the same source, but smaller:

| Program | Step 19 | Step 20 | |
|---------|--------:|--------:|--:|
| `hello` | 5,668 | 4,348 | −23% |
| `wc` | 6,224 | 4,760 | −24% |
| `edit` | 18,400 | 13,788 | −25% |
| `tokens` | 21,088 | 16,004 | −24% |
| `hobc` | 122,008 | 90,596 | −26% |

(`hello` is mostly `std`, compiled into every program that imports it.)

Remember the editor's `move_left`, 18 lines of hand-written assembly and
70 instructions from hobc? Now it's 52. And `c = a + b;`:

```
step 19                          step 20
ld   a0, -8(s0)        a         ld   t3, -8(s0)       a
addi sp, sp, -8        push      ld   a0, -16(s0)      b
sd   a0, 0(sp)                   add  a0, t3, a0
ld   a0, -16(s0)       b         sd   a0, -24(s0)      c =
ld   t0, 0(sp)         pop
addi sp, sp, 8
add  a0, t0, a0
sd   a0, -24(s0)       c =
```

## Where the instructions went

Before changing anything, I counted the instructions in hobc itself, the
biggest Hob program there is: **13,011 used `sp`**, the stack pointer.
That's more than 40% of its code. About 2,000 of those were the prologues and epilogues of
functions. The rest were the push and pop of step 11:

```
addi sp, sp, -8         push a0          2,321 times
sd   a0, 0(sp)
...
ld   t0, 0(sp)          pop into t0
addi sp, sp, 8
```

Values went through memory just to wait a few instructions, while the
other side of a `+` was computed, or the other arguments of a call. That's
four memory accesses and four instructions for each one. And a value that
waits is exactly what registers are for.

## Temporaries

A value that waits is a **temporary**. They come and go in a strict order:
the last one to start waiting is the first one used. In `a * (b + c)`, `a`
waits; then, inside the parentheses, `b` waits too; `b` is used first (by
the `+`), then `a` (by the `*`). That's a stack, and that's why step 11
used *the* stack. But a stack doesn't have to be in memory: it can be a
list of registers and a counter.

RISC-V has seven `t` registers, the temporaries. hobc already uses t0,
t1 and t2 as scratch registers, for one instruction or two (`li t0, 5;
add a0, a0, t0`). That leaves **t3, t4, t5 and t6**: they become the first
four places of the stack. The fifth temporary and beyond still go on
the real stack in memory. An expression that deep is rare.

In [`expr.hob`](../user/hob/expr.hob), a few functions do it all, and the
rest of the compiler uses them instead of pushing and popping:

```
tmp_depth: i64;                     // the temporaries now (words)

fn tmp_push(reg: i64) {
    if tmp_depth < TMP_REGS {
        emit_i(ADDI, T3 + tmp_depth, reg, 0);       // mv t<3+k>, reg
    } else {
        emit_i(ADDI, SP, SP, -8);                   // On the stack.
        emit_s(SD, reg, SP, 0);
    }
    tmp_depth += 1;
}
```

`tmp_depth` is counted **while compiling**, not while the program runs. The
compiler always knows how many temporaries are waiting at any point of the
code, so it knows which register each one is in. To use one, `tmp_get`
gives the register it's in. If it's on the stack, it loads it into a
scratch register first. All the temporaries above one on the stack are on
the stack too, so it's at `8 * i(sp)`, where `i` counts the temporaries
above it.

After each statement, `tmp_depth` must be back to 0. The compiler checks
it, as a check on itself: "hobc's own bug: a temporary was left after this
statement".

### Calls

There's a catch. A function can change t3–t6 without putting them back:
they're **caller-saved** registers, a rule all RISC-V code follows.
So in `a + f(b)`, `a` waits in t3, and `f` may change t3. The call has to
protect what's waiting:

```
ld   t3, -8(s0)        a waits in t3
...                    the arguments
addi sp, sp, -8        save t3 (tmp_save)
sd   t3, 0(sp)
jal  ra, f
ld   t3, 0(sp)         and back (tmp_restore)
addi sp, sp, 8
add  a0, t3, a0
```

That's the old cost, but only for the values that wait across a call, and
most calls happen with nothing waiting (`x = f(a, b);`). A system call
(`ecall`) needs nothing: the kernel saves every register on a trap (step
7).

The arguments are temporaries too: each one waits while the next is
computed. Except **the last one**: nothing comes after it, so it doesn't
need to wait. It's computed in a0, then moved to its register. With one
argument, it's already in a0, so there's nothing to move.

## Immediates

`x - 1` was `li t0, 1; sub a0, a0, t0`. But most RISC-V operations have a
version with a constant inside, an **immediate** of 12 bits (−2048 to
2047): `addi a0, a0, -1`. `op_imm` picks it:

| Hob | Instruction |
|-----|-------------|
| `x + 5`, `x - 5` | `addi a0, a0, 5`, `addi a0, a0, -5` |
| `x & 7`, `x \| 7`, `x ^ 7` | `andi`, `ori`, `xori` |
| `x << 3`, `x >> 3` | `slli`, `srai` or `srli` (by the type) |
| `x * 5`, `x / 5`, `x % 5` | none: `li t0, 5`, then the instruction |

When the right side turns out to be a constant, the left side's push is
taken back (`tmp_unpush`, as in step 11), and one instruction does the job.

Comparisons with a constant are just as common: `if n == 0`, `while i <
10`. `compare_imm` has the ones that fit:

```
x == 0     seqz a0, a0                (sltiu a0, a0, 1: below 1, unsigned)
x == 5     addi a0, a0, -5; seqz a0, a0
x != 0     snez a0, a0                (sltu a0, zero, a0)
x < 5      slti a0, a0, 5             (sltiu for unsigned types)
x >= 5     slti a0, a0, 5; xori a0, a0, 1
```

`x > 5` isn't done. It would be `!(x < 6)`, and `6` may not fit: `x > 2047`
needs 2048. For unsigned types it's worse: "x > the biggest u64" + 1 wraps
around to 0. (An exercise.)

## Computing in the right place

With temporaries in registers, the most common pattern became this:

```
ld   a0, -8(s0)        a
mv   t3, a0            push
```

There's no need to load into a0 and then copy. `ld t3, -8(s0)` does both.
So `tmp_push` first looks at the instruction just before. If that
instruction computes the register being pushed, it changes the
instruction's **destination register**. The rd field, bits 11–7, says where
the result goes. Then the push emits nothing:

```
fn try_retarget(from: i64, to: i64) -> bool {
    ...
    word: i64 = get_word(code_pos - 4);
    ...
    if (word >> 7) & 31 != from {
        return false;
    }
    set_rd(code_pos - 4, to);
    return true;
}
```

It works for loads, `li`, `add`, anything with a destination. It doesn't
work for stores, branches and jumps, which have no destination, or whose
destination is something else: `jal` writes `ra`. The same trick puts the
last argument of a call directly in its register: `f(a, b + 1)` computes
`b + 1` with `addi a1, a0, 1`, not `addi a0, a0, 1; mv a1, a0`.

This kind of rewrite is called a **peephole optimization**: it looks at the
last instruction or two, through a peephole, and replaces them with
something better. It's simple, but it has two traps.

**The value must not be needed in its old register.** After `ld t3,
-8(s0)`, a0 doesn't have `a` any more. One place in the compiler relied on
it: `p.x += 1` pushed p's address, then loaded `p.x` from the address still
in a0. Now it loads from the temporary.

**No jump may land after it.** `||` stops early:

```
<left side>            a0 = 1 if true
bne  a0, zero, end     true: skip the right side
<right side>           ...ends with: sltiu a0, a0, 1
end:                   a0 = the result, whichever way we came
mv   t3, a0            push
```

Retargeting the `sltiu` into `sltiu t3, a0, 1` would be wrong. When the
left side is true, the code jumps to `end`, skipping the `sltiu`, and t3
never gets the value. So the compiler remembers where the last jump
landed: `patch_b` and `patch_j` set `label_pos` when a jump's target is the
current position. And `try_retarget` refuses when `label_pos ==
code_pos`.

Then there's the undo. When the right side of `a + 1` turns out to be a
constant, the push of `a` is taken back, and the retargeted `ld t3` must
become `ld a0` again. `tmp_push` records which instruction it changed, and
`tmp_unpush` puts its register back.

Here are both tricks in `c = f(a, b + 1);`, 13 instructions in step 19 and
6 now:

```
ld   t3, -8(s0)        a, the first argument (retargeted from a0)
ld   a0, -16(s0)       b
addi a1, a0, 1         b + 1, the last argument (retargeted from a0)
mv   a0, t3
jal  ra, f
sd   a0, -24(s0)
```

## Checking it

The compiler changed in a way that makes it **write different bytes** for
every program. The old check, "the same bytes", is gone. So:

- **The tests**: 287 of them, with their expected outputs. They pass.
- **The fixed point**: the new hobc compiles itself into itself. It does,
  on the first build.
- **The old compiler as a reference.** `seed/hobc` still has step 19's
  code generator. So I wrote a script,
  [`tests/fuzz.py`](../tests/fuzz.py) (`make fuzz`), that makes random
  programs. It nests expressions up to 7 deep, with calls of 1, 3 and
  6 arguments inside them, indexes, fields, `&&` and `||`, `op=`, constants
  at the edges of 12 bits (2047, 2048, −2049...) and all the integer types.
  It compiles each one with the seed and with the new hobc, runs both, and
  compares what they print. About 1,000 programs, a dozen values each:
  the outputs are all the same.

That last check proved its worth. To see if it would notice, I removed the
`label_pos` check on purpose. The broken compiler **still compiled itself
into itself**: the compiler's code hardly ever uses `||` that way. And
**all 287 tests still passed**. But the random programs found it at once:
23 programs out of 50 printed wrong values. A compiler that compiles itself
is a good test, but it only tests what the compiler's own code happens to
do. Now `temps.hob` has those cases too, and it fails with the bug:

```
show(pick(a == 1 || id(b) == 99, 10, 20));
```

## Faster

Fewer instructions should mean faster programs. How much faster? Timing
hobc in QEMU gives numbers that change from one run to the next by a factor
of two, because QEMU shares your computer with everything else.

QEMU can count instead: with **`-icount shift=0`**, the virtual machine's
clock advances by exactly 1 nanosecond per instruction. So inside hobby_os,
`uptime()` measures instructions executed, the same on every run. With a
copy of hobc that prints `uptime()` before and after its work (after
reading the files, before writing the program), compiling `hobc.hob`
takes:

| hobc compiled by | Instructions |
|------------------|-------------:|
| step 19's code generator | 499 million |
| step 20's code generator | 376 million |

That's 25% fewer instructions, for the same work, from the same source.
(Disk reads don't count that way: waiting for the disk is time, not
instructions. That's why the measure starts after the files are read.)

### The seed didn't change

`seed/hobc` is still step 19's compiler. It doesn't need to know the new
code generator: it only builds stage 1. Stage 1 has the new code generator
(it's built from the new source), so stage 2, the compiler on the disk, is
made by the new code generator. Stage 3 checks it. The seed only has to
change when the compiler's source uses something new in the language
(step 19).

## Try it

```bash
make
```

```bash
make newdisk
```

```bash
make run
```

```
hobby> hobc primes.hob
hobby> ls
```

Then on your computer, see the code it wrote:

```bash
make disasm PROG=primes
```

Look for `t3`: the values waiting. And for the `addi` and `slti` with
constants inside.

### Exercises

- **`x > 5`**: do it with an immediate when it's safe: `x > c` is `!(x <
  c + 1)` if `c + 1` fits in 12 bits and doesn't wrap around. When does it
  wrap, for signed and unsigned types? Add a test that would catch the
  wrong answer.
- **Slices**: a slice is loaded as `ld a1, 8(...)` then `ld a0, 0(...)`,
  so pushing it retargets only the second load, and emits `mv t4, a1` for
  the first. Find where slices are loaded, and swap the order. Is it
  enough?
- **More registers**: why not use a2–a7 as temporaries too? What would go
  wrong in `f(a, g(b), c)`?
- **Branches**: `if a < b` computes `slt a0, ...; bnez a0, ...; j else`.
  RISC-V has `bge a0, t3, else`: compare and branch in one instruction.
  Where would the compiler need to know that an expression is a condition?

## Next

The temporaries live in registers now, but the **variables** still live in
memory: `i += 1` in a loop is a load, an add and a store, every time. Keeping
variables in registers is the next big step for the code generator. It
needs to know which variables a function uses most, and which registers
are free.
