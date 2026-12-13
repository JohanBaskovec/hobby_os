# Step 72: floating-point numbers

**Goal:** Hob gets `f64`, 64-bit floating-point numbers: literals like
`3.14`, `+ - * /`, comparisons, and `as` to and from integers. The kernel
turns the processor's floating-point unit on and keeps each program's
floating-point registers its own. A small library prints floats, and a
demo draws the Mandelbrot set.

## What an f64 is

Until now, a fraction in hobby_os was an integer in disguise: 12.5 kept as
12500 thousandths. An `f64` is a number in binary scientific notation,
in 64 bits, as the IEEE 754 standard ("binary64", a C `double") lays it
out:

```
  63  62        52  51                                                0
[ s ][ exponent: 11 ][ fraction: 52 bits                               ]

value = (-1)^s * 1.fraction (in binary) * 2^(exponent - 1023)
```

1.0 is `0x3ff0000000000000`: exponent 1023, fraction 0. The 53 bits of
`1.fraction` give about 16 decimal digits; the exponent reaches from
10^-308 to 10^308. Two exponents are special: 2047 is infinity (1.0 /
0.0) or NaN, "not a number" (0.0 / 0.0); 0 is zero, and the "subnormal"
numbers below 2^-1022 (Hob's literals stop there).

Most decimal fractions have no exact binary form, just as 1/3 has no
exact decimal one. 0.1 is stored as the nearest f64,
0.1000000000000000055511151231257827..., and so `0.1 + 0.2 == 0.3` is
false: each side is rounded differently. That's not a bug in Hob or in the
processor. Every language that uses the hardware's floats does the same
(Python's `0.1 + 0.2` is `0.30000000000000004`).

RISC-V's floats are extensions: F (32-bit floats) and D (64-bit). QEMU's
processor has both: 32 more registers, `f0`-`f31`, a control register,
`fcsr` (the rounding mode, and flags like "inexact" or "divided by zero"),
and their instructions: `fadd.d`, `fmul.d`, `flt.d`, `fcvt.d.l`, `fld`,
`fsd`...

## The kernel's part

**Turning it on.** At reset, the unit is off: `sstatus`'s FS field (bits
13-14) is 0, and any floating-point instruction is an illegal instruction
(the kernel would kill the program). `kernel.s` and `harts.s` set it to 1,
"Initial", on every hart. A program's `sstatus` is saved in its trap frame
and given back by `sret`, so programs inherit it.

**Keeping each program's registers.** Every program now has 33 more
registers that another program could change. The kernel saves the
integer registers in the trap frame, at every trap (step 7). It could do
the same with `f0`-`f31`: 33 more stores and loads at every system call
and every timer tick, for programs that mostly never touch a float.

But the kernel itself never uses them. (A part of the kernel in Hob can't:
`hobc -k` refuses `f64`, `float_kernel`.) So from the moment a program
traps until another program runs, its values are still in the registers,
untouched. They only need saving when the hart switches programs, in
`schedule` (`proc.s`):

```
schedule:
    ...
    ld      a0, H_PROC(tp)      # Our floating-point registers (step 72).
    call    fregs_save          # fsd f0-f31, and fcsr, into P_FREGS
    ...
    call    context_switch      # (other programs run)
    ld      a0, H_PROC(tp)      # (Perhaps on another hart: tp is its.)
    call    fregs_load          # fld f0-f31, fcsr, from P_FREGS
```

The process table's slot grows by 33 * 8 bytes, `P_FREGS`. A new program
starts with zeros: `proc_first_run` loads them too. With several harts, a
program that sleeps on hart 0 can wake on hart 2: its values are in its
slot, not in a hart, so they follow it.

**asm learns `fld` and `fsd`.** The kernel is assembled by asm, which
didn't know a single floating-point instruction. It learns the registers
(`f0`-`f31`, and their names in the calling convention: `ft0`, `fa0`,
`fs0`...), `flw`, `fld`, `fsw`, `fsd`, and `fcsr`, `frm` and `fflags` by
name. With `-march=rv64imac`, `fld` and `fsd` have 2-byte forms too
(`c.fld`, `c.fsd`, `c.fldsp`, `c.fsdsp`), laid out like `c.ld`'s. GNU as
uses them, and asm must write the same bytes: `tests/asm.py` now gives GNU
as `-march=rv64imafd` (and `rv64imafdc`). `fld a0, 0(sp)` is an error, as
is `ld fa0, 0(sp)`.

**Testing it.** `user/fregs.s` puts a pattern in `f0`-`f31` and `fcsr`'s
flags, made from the time it starts, then 100 times: sleeps 1 ms, and
checks them. `tests/harts.py` runs `bench fregs` on boards of 1 to 8
harts: up to 6 copies at once, each with its own pattern, sleeping and
waking up on any hart. Without `fregs_save` and `fregs_load` in
`schedule`, the 4-hart board fails:

```
FAIL   bench fregs: 4 at once, each keeps its floating-point registers
     fregs: my floating-point registers changed while I slept!
     bench: the command failed (exit code 1)
```

## The compiler's part

### An f64 lives in an integer register

The real work for a compiler would be a second set of registers: values
in `f0`-`f31`, their own allocation, their own saving around calls, and
arguments in `fa0`-`fa7`. hobc keeps it simple: an `f64` is kept like an
`i64`, as its 64 bits, in `a0`, in a variable's `s` register, in memory.
It's assigned, passed, returned, stored in a structure or an array, all
with the integer instructions it already has: `ld` and `sd` move a
float's bits unchanged. Only an operation needs the floating-point unit,
and it's used as a calculator:

```
x + y       fmv.d.x  ft0, t3          the bits of x (pushed: a temporary)
            fmv.d.x  ft1, a0          y
            fadd.d   ft0, ft0, ft1
            fmv.x.d  a0, ft0          the result's bits, back in a0
x < y       ...      flt.d a0, ft0, ft1   (1 or 0: a bool, in a0)
-x          fsgnjn.d ft0, ft0, ft0    (the sign bit flipped: fneg.d)
n as f64    fcvt.d.l ft0, a0          (fcvt.d.lu for an unsigned)
x as i64    fcvt.l.d a0, ft0, rtz     (toward zero)
```

`fmv` copies bits between the two register files without converting.
Two extra instructions per operation: slower than a real float compiler,
but all of it fits in `float_binop`, `float_compare` and `float_convert`
(`expr.hob`), about 120 lines. Everything else (calls, `return`,
structures, step 65's arguments past `a7`, function pointers) works
unchanged: `float_values` tests them.

A comparison gives a `bool` in `a0`, as the integer ones do, so `if x <
y` branches on it (`bnez`). `!=` is `feq.d` then `xori 1`: with NaN,
`x != x` is true, and every other comparison false, as IEEE 754 says.

### The rules

- **`f64` only.** `f32` would be the same work again (an exercise).
- **No implicit conversions,** as for integers: `x * 2` is an error,
  `mismatched types: f64 and a number: write the number with a point
  (2.0), or convert it (n as f64)`. A number literal never becomes a
  float on its own: whether `2` is an integer or a float decides what
  `7 / 2` means.
- **`+ - * /` and the comparisons.** `%`, `&`, `|`, `^`, shifts and `~`
  are for integers.
- **Dividing by zero doesn't stop the program**, unlike an integer
  division: `1.0 / 0.0` is infinity and `0.0 / 0.0` NaN, as IEEE 754 and
  the processor say. A program can test for them (`x != x` is NaN).
- **`as` to an integer rounds toward zero** (3.9 is 3, -3.9 is -3), then
  cuts to the type like any `as`: `300.0 as u8` is 44. Past the `i64`
  range (or NaN), `fcvt` gives the largest `i64`.
- **A constant is a literal**: `const PI: f64 = 3.141592653589793;`, or
  `-2.5`. `const TAU: f64 = PI * 2.0;` is an error (`float_const`): hobc
  computes nothing with floats, not even with constants.

Why not? Folding `1.5 * 2.0` while compiling needs float arithmetic in the
compiler, and hobc has none: it's compiled by `seed/hobc`, which doesn't
know `f64`, and must stay compilable by it. It could be done with
integers (as literals are, below), but every operation would have to
round exactly as the processor does. The program does it instead, with
the processor's own rounding.

### Literals: the nearest f64, exactly

`3.14`, `0.5`, `6.02e23`, `1e-9`, `1_000.5`. A literal needs a digit on
both sides of the point (`1.` and `.5` aren't), so that `0..10` stays a
range and `0.5..1.5` is two floats. The lexer (`lex_float`) reads its
digits as an integer and a power of ten: `3.14` is 314 and -2, at most 19
significant digits, so that the integer fits in 64 bits.

Then which f64 is nearest to 314 * 10^-2? That's the hard part, and it
must be exact: rounding twice, once per operation, gives the wrong last
bit for some literals. And again, the lexer can't use floats. So it uses
big integers: arrays of 32-bit pieces, 1280 bits, enough for 10^340
(`float_bits`, `big_mul_small`, `big_shl`..., in `lexer.hob`).

- `M * 10^E` with E >= 0 is an integer: compute it, keep its top 54
  bits, and note whether any bit below them is 1.
- With E < 0, it's a division, `M / 10^-E`: shift M left first so that
  the quotient has 55 to 57 bits, divide long-hand, a bit at a time, and
  note whether the remainder is 0.
- Round the 54 bits to 53 "to the nearest, ties to even": the 54th bit
  says whether it's at least half, the others whether it's exactly half.

`tok_float` checks 30 literals, chosen for being hard (1e23,
`9007199254740993.0` exactly between two f64s, the largest and the
smallest). While writing this step, 3000 random ones were checked against
Python's `float()`: all the same bits. `tokens` shows the bits:

```
1:13      float     3.14 = 0x40091eb851eb851f
```

## math.hob

`disk/math.hob` is Hob, written with what the compiler gives an `f64`:

| | |
|---|---|
| `PI`, `E` | constants |
| `print_float(x, decimals)` | `3.1416`; `nan`, `inf`, `-inf`; past 9e18, `1.50e20` |
| `format_float(to, x, decimals) -> i64` | the same, into bytes |
| `sqrt(x)`, `floor(x)`, `abs(x)`, `is_nan(x)` | |

They are simple, and not exact. `print_float` rounds with a float
operation (`x * 10^decimals + 0.5`), so the last digit can be off.
Printing a float with exactly the right shortest digits took decades to
get right, with algorithms like Ryu (2018). `sqrt` uses Newton's method
(`y = (y + x / y) / 2`, from above, until it stops going down), and can be
one bit off: `float_math` prints `sqrt(2) * sqrt(2) - 2 = -4.44e-16`.
The processor has an exact `fsqrt.d` (an exercise).

`disk/mandel.hob` draws the Mandelbrot set: for each character, a point c
of the plane, it repeats `z = z * z + c` and counts the steps until z
runs away. 1728 points (72 by 24), up to 100 steps each, all with
`f64`s.
`tests/run.py` runs it too, as `mandel`.

## Testing

- `float_basic`: the operations, comparisons, `as` both ways, 0.1 + 0.2,
  infinity and NaN;
- `float_values`: structures, arrays, globals, constants, 10 parameters,
  two results, a function pointer, a pointer, `+=`;
- `float_math`: math.hob;
- `mandel`: `disk/mandel.hob`'s output;
- `tok_float`: the literals' bits;
- the errors: `float_mixed`, `float_ops`, `float_const`, `float_kernel`,
  `float_big`, `float_small`, `float_convert`, `float_switch`,
  `float_range`;
- `tests/asm.py`: `float` (`fld`, `fsd` and their short forms, `fcsr`),
  `fregs`, `fld_xreg` and `ld_freg` (the errors);
- `tests/harts.py`: `bench fregs`.

| | |
|---|---|
| `src/riscv.inc`, `kernel.s`, `harts.s` | `SSTATUS_FS_INITIAL`: the unit on |
| `src/proc.s` | `P_FREGS`, `fregs_save`, `fregs_load`, in `schedule` and `proc_first_run` |
| `user/asm.hob` | `f0`-`f31`, `flw`, `fld`, `fsw`, `fsd`, `c.fld`..., `fcsr` |
| `user/fregs.s` | new: the kernel's test |
| `lexer.hob` | `T_FLOAT`, `lex_float`, `float_bits`, big integers |
| `types.hob` | `TY_F64`, `no_float_in_kernel`, a hint for `2` vs `2.0` |
| `emit.hob` | the D instructions |
| `expr.hob` | `float_binop`, `float_compare`, `float_convert`; `-x`; literals |
| `user/tokens.hob` | `float`, and the bits |
| `disk/math.hob`, `disk/mandel.hob` | new |

## Try it

```
make run
hobby> hobc mandel.hob
hobby> mandel
```

Then your own:

```
hobby> edit circle.hob
```

```
import "std";
import "math";

fn main() -> i64 {
    for i: i64 in 1..6 {
        r: f64 = i as f64 * 0.5;
        print("radius ");
        print_float(r, 1);
        print(": area ");
        print_float(PI * r * r, 3);
        print("\n");
    }
    print("0.1 + 0.2 - 0.3 = ");
    print_float((0.1 + 0.2 - 0.3) * 1e17, 1);
    print("e-17\n");
    return 0;
}
```

```
hobby> hobc circle.hob
hobby> circle
radius 0.5: area 0.785
radius 1.0: area 3.142
...
0.1 + 0.2 - 0.3 = 5.6e-17
```

`tokens circle.hob` shows the bits of each literal. Try `0.1`, `0.2` and
`0.3`: the last hex digit of 0.1 is rounded up, and so is 0.2's, so their
sum lands one bit past 0.3.

### Exercises

- **Exact square roots**: add a built-in `sqrt(x: f64) -> f64` (`fsqrt.d`,
  funct7 `0x2d`) like `csr_read` (step 70), and compare with math.hob's.
- **Only what changed**: FS becomes 3, "Dirty", when a program writes a
  floating-point register. Save in `schedule` only then, and set it to
  "Clean" (2). Careful: the trap frame's `sstatus` is what `sret` gives
  back.
- **f32**: `flw`/`fsw`-sized values, `fadd.s`... and `as` between `f32` and
  `f64` (`fcvt.d.s`, `fcvt.s.d`).
- **Real float registers**: keep an expression's float temporaries in
  `ft0`-`ft11` instead of moving every value through an `x` register.
  Measure `mandel` before and after (`csr_read(0xc02)`, step 70).
- **The bits**: a way to see an `f64`'s bits as a `u64` and back, without
  converting (`fmv.x.d`), for a `print_hex(x)`.

## Next

That's the last of the steps planned for Hob, but generics. hobby_os has a
self-hosting compiler for a language that now has enumerations, tagged
unions, `defer`, `try`, methods, function pointers, non-null pointers,
stack traces, tests and floats; and a kernel partly written in it.
