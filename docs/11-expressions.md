# Step 11: Expressions, and the first machine code

**Goal:** `hobc`, the Hob compiler, compiles its first programs. It reads
expressions like `(1 + 2) * 3 - 10 / 4` with the right precedence, and
writes the RISC-V instructions that compute them, as a program file that
hobby_os runs.

**Code:**
[`user/hobc.s`](../user/hobc.s) (the compiler's main part),
[`user/hob/expr.s`](../user/hob/expr.s) (expressions),
[`user/hob/emit.s`](../user/hob/emit.s) and
[`user/hob/emit.inc`](../user/hob/emit.inc) (encoding instructions),
[`user/hob/runtime.s`](../user/hob/runtime.s) (the code at the start of
every program),
[`disk/calc.hob`](../disk/calc.hob) (a first program)

> **Since step 19**, the compiler is written only in Hob. The assembly
> compiler this lesson describes was translated into Hob, function for
> function and with the same names, in steps 17 and 18
> ([`user/hob/`](../user/hob)), then removed. Its files are in this step's
> commit (see the README), and until step 18: for example
> `git show 1e6140a:user/hob/expr.s`.

## What you'll see

```
hobby> hobc calc.hob
hobc: wrote calc (352 bytes)
hobby> calc
[exited with code 1]
```

`calc.hob` is:

```
fn main() -> i64 {
    return 3 * 4 + 10 / 3 == 15;
}
```

`3 * 4 + 10 / 3` is 15 (integer division: `10 / 3` is 3), so the
comparison is true, which is 1. The program's result becomes its **exit
code**, and the shell shows any exit code that isn't 0.

A division by zero stops the program, as the language promises:

```
hobby> div0
panic: division by zero, line 3
[exited with code 255]
```

For now, a program has exactly this shape: one function, `main`, with one
statement, `return <expression>;`. Variables, `if`, loops and other
functions come in step 12; types in step 13. Anything else gets a clear
error ("for now, a program is: ...").

## The compiler's parts

| File | Does |
|------|------|
| [`lexer.s`](../user/hob/lexer.s) | step 10: the source text, cut into tokens |
| [`expr.s`](../user/hob/expr.s) | reads expressions, and emits their code |
| [`emit.s`](../user/hob/emit.s) | builds instructions bit by bit, into the output |
| [`runtime.s`](../user/hob/runtime.s) | code copied at the start of every program |
| [`hobc.s`](../user/hobc.s) | reads `main`'s outline, writes the program file |

There's no syntax tree, no intermediate step: as soon as the parser has
understood a piece of the expression, it emits that piece's instructions.
That's the **single-pass** design from [the language's design](language.md).

## Parsing: precedence becomes a chain of calls

`1 + 2 * 3` must multiply first. How does a program that reads left to
right know that?

The trick, called **recursive descent**, is one function per precedence
level, each calling the next tighter level for its operands:

```
compile_expr      ||
compile_and       &&
compile_cmp       ==  !=  <  <=  >  >=
compile_add       +  -  |  ^
compile_mul       *  /  %  <<  >>  &
compile_unary     -x  !x  ~x
compile_primary   42  'x'  true  false  ( ... )
```

Follow `1 + 2 * 3`:

1. `compile_add` asks `compile_mul` for its first operand.
2. `compile_mul` asks `compile_unary`, which asks `compile_primary`: it reads
   `1`. Back in `compile_mul`, the next token is `+`: not a `*`, so it
   returns. The left operand of `+` is `1`.
3. `compile_add` sees `+`. It asks `compile_mul` for the right operand.
4. `compile_mul` reads `2`, sees `*`, reads `3`, and returns with `2 * 3`
   done.
5. `compile_add` finishes the addition: `1 + (2 * 3)`.

The multiplication happened **inside** the addition's right operand: the
call chain *is* the precedence table. Adding a level means adding a
function.

Each level loops, so `10 - 3 - 2` is read as `(10 - 3) - 2`: the result so
far becomes the left operand of the next `-`. Parentheses go back to the
top: `compile_primary` sees `(` and calls `compile_expr`, the loosest
level, so anything can be inside.

### Hob's precedence is not C's

Hob uses Go's table (see [the design](language.md#operators)): shifts and
`&` are with `*`, `|` and `^` with `+`. One expression from the test suite
shows the difference:

```
3 * -2 + 10 / 3 % 2 << 2
```

| | Read as | Result |
|-|---------|--------|
| Hob | `(3 * -2) + (((10 / 3) % 2) << 2)` | -2 |
| C | `((3 * -2) + ((10 / 3) % 2)) << 2` | -20 |

And `x & MASK == 0` means `(x & MASK) == 0`, as it looks. Comparisons
don't chain: `1 < 2 < 3` is an error, rather than `(1 < 2) < 3`.

## Generating code: a stack machine

Every expression's code leaves its result in register `a0`. For
`left OP right`:

```
<code for left>        a0 = left
addi sp, sp, -8        push a0: the right side will need the register
sd   a0, 0(sp)
<code for right>       a0 = right
ld   t0, 0(sp)         pop: t0 = left
addi sp, sp, 8
OP   a0, t0, a0        a0 = left OP right
```

Why push? Because `right` can be anything, like `(2 * (3 + 4))`, and
computing it uses `a0` and `t0` too. The stack keeps any number of pending
values, however deep the expression. Here's `(1 + 2) * 3 - 10 / 4`
(`make disasm PROG=...`, see below):

```
li   a0, 1             1
addi sp, sp, -8
sd   a0, 0(sp)
li   a0, 2             2
ld   t0, 0(sp)
addi sp, sp, 8
add  a0, t0, a0        1 + 2
addi sp, sp, -8
sd   a0, 0(sp)
li   a0, 3             3
ld   t0, 0(sp)
addi sp, sp, 8
mul  a0, t0, a0        (1 + 2) * 3
addi sp, sp, -8
sd   a0, 0(sp)
li   a0, 10            10
addi sp, sp, -8
sd   a0, 0(sp)
li   a0, 4             4
ld   t0, 0(sp)
addi sp, sp, 8
bnez a0, ok            division by zero?
li   a0, 3               (line 3)
jal  ra, rt_div_zero     panic
ok:
div  a0, t0, a0        10 / 4
ld   t0, 0(sp)
addi sp, sp, 8
sub  a0, t0, a0        9 - 2
ret
```

29 instructions to compute 7. A human would write `li a0, 7`. The
compiler could too: everything here is a constant, so it could compute the
result while compiling ("constant folding"). And it could keep values in
registers instead of the stack. Those are optimizations: they make the
compiler bigger, and they're easy to get subtly wrong. For now, the code is
simple and **always right**, which matters more. (See the exercises.)

## Encoding instructions

The compiler writes 32-bit numbers, not text: there's no assembler inside
hobby_os. Every RISC-V instruction has one of a few **formats**. The R
format, for operations on two registers:

```
| funct7  |  rs2  |  rs1  | funct3 |  rd   | opcode  |
  31-25     24-20   19-15   14-12    11-7     6-0
```

`add a0, t0, a0`: a0 is register 10, t0 is register 5, and `add` is
opcode `0x33` with funct3 and funct7 at 0:

```
0000000 01010 00101 000 01010 0110011  =  0x00a28533
 funct7  rs2   rs1   f3   rd   opcode
         a0    t0         a0   (add)
```

So [`emit.inc`](../user/hob/emit.inc) defines each instruction with its
register fields at zero (`ADD = 0x00000033`, `SUB = 0x40000033`,
`MUL = 0x02000033`...), and `emit_r` ORs the registers into place:

```
word = ADD | (rd << 7) | (rs1 << 15) | (rs2 << 20)
```

The other formats work the same way, with an **immediate** (a constant
inside the instruction) in some fields: 12 bits for `addi` (the I format),
20 for `lui` (U), and split in two for stores (S).

### The shuffled offsets of jumps

Branches (B format) and `jal` (J) hold an offset: how far to jump, from
the instruction itself. Its bits are **shuffled**:

```
B:  bit 31     30-25      11-8      7
    off[12]  off[10:5]  off[4:1]  off[11]
```

Why so odd? The designers placed each immediate bit, in every format, at
the same position as often as possible, so the processor needs fewer wires
to extract them. Decoding is done billions of times per second by the
hardware; encoding is done once, by the compiler. `b_offset_bits` and
`j_offset_bits` do the shuffle.

## Loading a constant

An instruction is 32 bits, so it can't hold a 64-bit constant. `emit_li`
picks the shortest way:

| Value | Instructions |
|-------|--------------|
| -2048 to 2047 | `addi a0, zero, value` |
| fits in 32 bits | `lui a0, upper 20 bits` + `addiw a0, a0, lower 12 bits` |
| anything else | the upper half, shifted left by 32, plus the lower half: 8 instructions |

A subtlety: `addiw` adds a **signed** 12-bit number. If bit 11 of the value
is 1, the lower part counts as negative, so the upper part must be one
more to compensate. Adding `0x800` before taking the upper bits does
exactly that. 2048 becomes `lui a0, 1` (4096) then `addiw a0, a0, -2048`.
The test suite checks every boundary: 2047, 2048, -2048, -2049,
`0x7fff_ffff`, `0x8000_0000`, `0xffff_ffff`...

## Jumping forward

Some code must jump over code that isn't written yet. `a || b` doesn't
compute `b` if `a` is true:

```
<code for a>
sltu a0, zero, a0      a0 = (a != 0): 0 or 1
bne  a0, zero, end     true: skip b, the result is 1
<code for b>
sltu a0, zero, a0
end:
```

When the compiler emits the `bne`, it doesn't know where `end` will be. So
it emits it with offset 0, remembers its position, compiles `b`, then
**patches** the `bne` with the right offset (`patch_b`). That's how every
forward jump works in a single-pass compiler: `if`, `while` and `break` will
use it too.

This is why `0 && 1 / 0` doesn't panic: the division is never run.

A branch reaches 4 KiB at most. An expression whose right side is longer
than that gets an error rather than broken code. (`jal` reaches 1 MiB, more
than a program can be. Real compilers flip the condition and jump around a
`jal` when a branch can't reach.)

## Comparisons and booleans

RISC-V has one comparison that produces a value: `slt` ("set if less
than"). `slt a0, t0, a0` makes `a0` 1 if `t0 < a0`, else 0. The others are
built from it:

| Hob | Instructions |
|-----|--------------|
| `a < b` | `slt a0, t0, a0` |
| `a > b` | `slt a0, a0, t0` (b < a) |
| `a >= b` | `slt a0, t0, a0` then `xori a0, a0, 1` (not a < b) |
| `a <= b` | `slt a0, a0, t0` then `xori a0, a0, 1` |
| `a == b` | `sub a0, t0, a0` then `sltiu a0, a0, 1` (is the difference 0?) |
| `a != b` | `sub a0, t0, a0` then `sltu a0, zero, a0` |

So `true` is 1 and `false` is 0. For now, everything is an `i64`, so
`true + true` is 2 and `if 5` would be accepted. Step 13 adds the types
that forbid it: `bool` and the numbers will be different types.

## The runtime

Every program the compiler writes starts with the same few dozen bytes,
copied from [`runtime.s`](../user/hob/runtime.s):

```
0x40000000   jal  ra, main        the kernel starts here
             li   a7, 0           then exit(main's result)
             ecall
             rt_div_zero, rt_panic, printing...
             main's code
```

The runtime is assembled into the **compiler** (as data), and copied into
each program. For that to work, it uses only relative jumps and addresses
(`jal`, branches, `lla`), so it runs wherever it ends up. The compiler
patches the first `jal` once it knows where `main` starts, and calls
`rt_div_zero` with a `jal` from the division checks.

When you disassemble a program, the runtime's messages ("panic: ") show up
as nonsense instructions: objdump can't tell text from code.

## Exit codes keep 64 bits now

Until now, the kernel kept only the lowest 8 bits of an exit code, like
Unix (0 to 255). As exit codes now carry our results, the kernel keeps all
64 bits, and the shell prints them signed:

```
[exited with code -5]
```

## Checking the compiler

A compiler is easy to get *almost* right, and almost right is wrong. So
step 11 was checked with a suite of 62 expressions, each compiled and run
inside hobby_os, its exit code compared with the expected value: precedence,
left-to-right order, signed division (`-17 / 5` is -3, `-17 % 5` is -2),
shifts, every comparison, short-circuits, overflow (`0x7fff_ffff_ffff_ffff
+ 1` wraps to the most negative number), and all the constant boundaries.

You can also read what the compiler produced. After compiling inside
hobby_os and quitting, on your computer:

```bash
make disasm PROG=calc
```

`mkfs.py --get` copies the program out of `disk.img`, and objdump
disassembles it.

## Try it

```bash
make run
```

- `hobc calc.hob`, then `calc`.
- `edit calc.hob`: try other expressions, `hobc calc.hob` again, `calc`.
  - `1 + 2 * 3` versus `(1 + 2) * 3`
  - `-17 / 5` and `-17 % 5`
  - `1 << 62`, then `1 << 63` (negative: the sign bit), `1 << 64` (shifts
    use the low 6 bits of the amount, so that's `1 << 0`)
  - `0 && 1 / 0`, then `1 && 1 / 0`
  - `'a' - 'A'`
- Errors: `1 < 2 < 3`, `(1 + 2`, `1 +`, a missing `;`.
- After quitting: `make disasm PROG=calc`, and find your expression's code
  after the runtime.

### Exercises

- **Constant folding:** when both operands of `+` are constants, compute
  the result while compiling and emit one `li`. The trick: delay emitting
  a constant until you know what it's used for.
- **Immediates:** `x + 5` doesn't need a push and a pop: `addi a0, a0, 5`.
  Recognize a constant right operand that fits in 12 bits.
- **Register stack:** instead of pushing to memory, use `t0`, `t1`, `t2`...
  as a stack of registers, and only fall back to memory when they run out.
- **Long branches:** when a branch can't reach, emit the opposite branch
  over a `jal`, which reaches 1 MiB.

## Next

Step 12: **statements and functions**. Local variables on the stack,
assignment, `if`, `while`, `for`, and functions that call each other, with
parameters. Programs will finally do more than compute one value.
