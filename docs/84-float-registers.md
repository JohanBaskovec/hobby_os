# Step 84: floats in float registers, and sqrt

**Goal:** two of step 72's exercises.

- A float variable lives in a float register, and an operation reads it
  there: no more moving every float through an integer register.
- `sqrt(x)` is built in: one instruction, `fsqrt.d`, exact.

The heart of a Mandelbrot set, one round of `z = z² + c` (`fmandel.hob`,
below):

```
while n < 200 && x * x + y * y <= 4.0 {
    t: f64 = x * x - y * y + cx;
    y = 2.0 * x * y + cy;
    x = t;
    n += 1;
}
```

was 68 instructions a round, and is now 23:

```
top:
addi    t0, zero, 200           n < 200?
bge     s3, t0, end
fmul.d  ft2, fs1, fs1           x * x, waiting in ft2
fmul.d  ft0, fs2, fs2           y * y
fadd.d  ft0, ft2, ft0
lui     t0, 0x40100             4.0's bits...
slli    t0, t0, 32
fmv.d.x ft1, t0                 ...into ft1
fle.d   a0, ft0, ft1
beq     a0, zero, end
fmul.d  ft2, fs1, fs1
fmul.d  ft0, fs2, fs2
fsub.d  ft2, ft2, ft0
fadd.d  fs4, ft2, fs5           t = ... + cx, straight into t's fs4
lui     t0, 0x40000             2.0
slli    t0, t0, 32
fmv.d.x ft0, t0
fmul.d  ft2, ft0, fs1
fmul.d  ft2, ft2, fs2
fadd.d  fs2, ft2, fs6           y = ... + cy
fsgnj.d fs1, fs4, fs4           x = t (fmv.d)
addi    s3, s3, 1
jal     zero, top
```

## Where step 72 left floats

Step 72 kept an `f64` like an `i64`: its 64 bits, in `a0`, in an `s`
register, in memory. Only an operation used the floating-point unit, as a
calculator: the operands' bits into `ft0` and `ft1` (`fmv.d.x`), the
operation, the result's bits back into `a0` (`fmv.x.d`). `x * x` was:

```
fmv.d.x ft0, s1                 x's bits, from its s register
fmv.d.x ft1, s1
fmul.d  ft0, ft0, ft1
fmv.x.d a0, ft0                 the result's bits
```

and every intermediate result went through `a0` and a temporary (`mv t3,
a0`) before coming back into a float register for the next operation.
Simple: nothing else in the compiler had to know. Three moves for one
multiplication.

The processor has 32 float registers, with the same conventions as the
integer ones: `fs0`-`fs11` are kept by a function for its caller, as
`s0`-`s11` are; `ft0`-`ft11` are temporaries anybody can change. Three
changes make use of them.

## 1. Float variables in fs registers

Since step 21, the first pass picks the variables that are used most for
the `s` registers (`choose_registers`), by name, before it knows their
types. Now it also notes how each name is declared: `x: f64`, `y: f32`, a
parameter `cx: f64` (`scan_float_mark`). A name declared only as a float
gets an `fs` register instead of an `s` one: the same number in the other
file. `s1` is register 9, and so is `fs1`; `s2`-`s11` are 18-27, and so
are `fs2`-`fs11`. So `reg_assign` and the rest don't change: a local's
`reg` says which, and a new `freg` says in which file.

A name declared as a float in one block and as an integer in another
keeps an `s` register, as before: the float in it is kept as bits, the
step 72 way. And a name given an `fs` register whose variable turns out
not to be a float goes in the frame. Both are rare, and both are tested
(`float_regs`).

The prologue saves those registers with `fsd` instead of `sd`, the
epilogue loads them back with `fld`: a caller expects its `fs` registers
unchanged.

Reading the variable, for something that wants bits (a call's argument,
a store into a structure) is `fmv.x.d a0, fs1`. Storing into it is
`fmv.d.x fs1, a0`.

## 2. Operands from where they are

The trick is the one step 21 played with `mv a0, s1`: `a0_source` sees
that the last instruction only copied a variable's register into `a0`,
takes it back, and the operation reads `s1` directly. Its float twin,
`float_source`, sees `fmv.x.d a0, f`, takes it back, and the operation
reads `f`: `fmul.d ft0, fs1, ft1` rather than `fmv.x.d a0, fs1; fmv.d.x
ft1, a0`. It works for an operation's result too: `fmv.x.d a0, ft0`
taken back, the next operation reads `ft0`.

That covers the right side of an operation, computed last. The left side
was computed first, and had to wait while the right side was: it's a
temporary (step 20). A float temporary now waits in a float register
(`tmp_push_float`):

- A variable in `fs1` is its own temporary, as `s1` is for an integer:
  nothing to emit.
- An operation's result: the operation writes `ft2` instead of `ft0`
  (`ft3`, `ft4`, `ft5` for the next ones), and nothing else is emitted.

`ft2`-`ft5` are temporaries like `t3`-`t6`, so a call made while one
waits saves it (`fsd`) and loads it back after, as `tmp_save` does for
`t3`-`t6`. An `fs` register needs no saving: the function called keeps it.

And when something that isn't a float operation wants a float temporary
(a call's argument: `f(x * 2.0, y)`), `tmp_get` gives it its bits in an
integer register: `fmv.x.d a0, ft2`.

## 3. Results straight into their variable

`t = x * x - y * y + cx` ends with `fadd.d ft0, ft2, fs5`, then
`fmv.x.d a0, ft0` (the value, as bits), then the store into `t`. The store
takes the `fmv.x.d` back, and since the instruction before it computed
`ft0`, changes its destination to `t`'s register: `fadd.d fs4, ft2, fs5`
(`float_into`). Only from `ft0`: when the value came from another
variable (`x = t`), its register must stay as it is, and the store is a
copy, `fsgnj.d fs1, fs4, fs4` (`fmv.d`).

All these peepholes check `label_pos`, as `a0_source` does: if a jump
lands just after the instruction taken back, the code arriving by it
expects the value where that instruction put it.

## A constant on the way

`4.0` is `0x4010000000000000`. `emit_li` loaded such a value in 6
instructions: the upper half, moved up, the lower half, cleared of its
sign extension, and both added. The lower half is 0 here, as it is for
most floats a program writes (2.0, 0.5, 10.0...): now it's 2 instructions,
`lui` and `slli`.

## sqrt

`sqrt(x)` is a built-in, like `size_of` and `csr_read` (step 70):
`fsqrt.d ft0, f`, on whatever register `float_source` finds, or
`fsqrt.s` for an `f32` (its result has its argument's type). IEEE 754
asks for a square root rounded correctly, as `+` and `*` are: it's exact.

math.hob's `sqrt` (Newton's method, `y = (y + x / y) / 2` until it stops
going down) is gone. It could be one bit off: `float_math` printed `sqrt(2)
* sqrt(2) - 2 = -4.44e-16`, and now prints `4.44e-16`, as Python does
(`math.sqrt(2) ** 2 - 2`). The true root of 2 is a little above the f64
nearest to it, and the one below was Newton's.

## How much faster?

Run on QEMU, the Mandelbrot program takes... the same time: 0.13 to 0.18
s before and after, from run to run. QEMU translates RISC-V code into the
host's: a move between registers becomes a host move, almost free, while
a float operation becomes a call to a C function that does IEEE 754
arithmetic in software ("softfloat": its NaNs and exception flags must be
exactly RISC-V's, which the host's float unit doesn't promise). The 11 float operations a round cost far more than the
moves around them, before and after.

(`fmandel.hob` is that loop, in `fn rounds(cx: f64, cy: f64) -> i64`,
called for each point of a grid:

```
for i: i64 in 0..240 {
    for j: i64 in 0..320 {
        total += rounds(-2.0 + j as f64 * 0.009375, -1.125 + i as f64 * 0.009375);
    }
}
```

and `fsqrt.hob` adds `sqrt(k as f64)` for k from 1 to 100,000; with
step 83's hobc, math.hob's `sqrt`.)

QEMU can also count instructions instead: with `-icount shift=0`, the
machine's clock advances 1 ns per instruction executed, and `time` shows
instructions rather than seconds.

| program | step 83 | step 84 |
|---|---:|---:|
| `fmandel` (320 x 240 points, 3,849,664 rounds) | 270 ms | 95 ms |
| `fsqrt` (sum of `sqrt(k)` for k up to 100,000) | 42 ms | 1 ms |

On a real RISC-V core, instructions are what takes the time (moves
between the integer and float registers too: a few cycles each), so this
is the number that counts there.

## Tests

- `programs/float_regs`: float variables across calls (a function that
  uses `fs` registers too, a recursive one), 14 floats and 3 integers in
  one function (more than 11: some in the frame), the same name as an f64
  and as an i64, arguments made of operations, an expression deeper than
  four temporaries (the fifth goes on the stack), a call while a float
  temporary waits, `op=`, `-x`, `as`, a loop over a slice of f64, an f32,
  and `sqrt` of an f64, an f32, -1 (NaN) and an expression.
- `errors/sqrt_int`: `sqrt(n)` with an i64 n.
- `float_math` expects the exact `sqrt(2)`.

And all the other float tests, unchanged.

## Try it

```
import "std";
import "math";

fn main() -> i64 {
    a: f64 = 3.0;
    b: f64 = 4.0;
    print_float(sqrt(a * a + b * b), 3);
    print("\n");
    return 0;
}
```

5.000.

### Exercises

- **Float constants in memory**: `4.0` still takes 3 instructions (`lui`,
  `slli`, `fmv.d.x`), every round. Put the constants of a function in the
  data, and `fld` them: one instruction (`auipc` + `fld`: two, or one with
  `gp`).
- **Fused multiply-add**: `fmadd.d fd, a, b, c` computes `a * b + c` with
  one rounding. Should `x * y + z` use it? (It gives a different result,
  sometimes: C compilers do it only when asked, `-ffp-contract`.)
- **Moves gone**: `x = t` is still a `fmv.d`. A compiler with "copy
  propagation" would notice that `t` isn't used after, and compute `x * x
  - y * y + cx` into `x`'s register directly... no: `y` is computed from
  the old `x` in between. Work out when it's allowed.

## Next

Step 85: `poll`, waiting for several things at once.
