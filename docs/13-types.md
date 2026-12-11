# Step 13: Types

**Goal:** Hob gets its types: `i8` to `i64`, `u8` to `u64`, `bool`, and
pointers. The compiler checks that they match, keeps each value the right
size, computes constant expressions itself, and catches null pointers.

**Code:**
[`user/hob/types.s`](../user/hob/types.s) and
[`user/hob/types.inc`](../user/hob/types.inc) (the types: sizes, cutting,
loads and stores, error messages),
[`user/hob/expr.s`](../user/hob/expr.s) (expressions, rewritten: every
level returns a type, and constants),
[`user/hob/stmt.s`](../user/hob/stmt.s) (statements, now checked, and
`*p = e;`),
[`user/hob/decl.s`](../user/hob/decl.s) (pass 1 records types),
[`user/hobc.s`](../user/hobc.s) (a bigger stack for the compiler)

> **Since step 19**, the compiler is written only in Hob. The assembly
> compiler this lesson describes was translated into Hob, function for
> function and with the same names, in steps 17 and 18
> ([`user/hob/`](../user/hob)), then removed. Its files are in this step's
> commit (see the README), and until step 18: for example
> `git show 1e6140a:user/hob/expr.s`.

## What you'll see

```
fn add_u8(a: u8, b: u8) -> u8 {
    return a + b;
}

fn main() -> i64 {
    x: u8 = 200;
    print_int(add_u8(x, 100) as i64);    // 44: 300 wraps around
    return 0;
}
```

And mistakes are caught before the program runs:

```
hobby> hobc bad.hob
bad.hob:4:16: error: mismatched types: u8 and i64
hobby> hobc bad2.hob
bad2.hob:2:13: error: this number doesn't fit in u8
hobby> hobc bad3.hob
bad3.hob:5:8: error: expected bool, found a number
```

The last one is `if 1 { ... }`: conditions are `bool`, so write
`if n != 0`. Step 12 accepted it; it was one of the things waiting for
types.

## What's new in the language

| What | Example |
|------|---------|
| integer types | `i8` `i16` `i32` `i64` `u8` `u16` `u32` `u64` |
| conversions you can see | `x as u8`, `b as i64`, `p as *u8`, `p as u64` |
| pointers | `p: *i64 = &x;` `*p = 6;` `*p += 1;` `**pp = 0;` |
| pointer arithmetic | `p + 1` is the next element: 8 bytes further for a `*i64` |
| `null` | `if p == null { ... }`; using it panics |
| `size_of` | `size_of(u32)` is 4 |

The rules (also in [the language's design](language.md)):

- **Both sides of an operator have the same type.** `a + b` with an `u8`
  and an `i64` is an error: write `a as i64 + b`. No silent conversions,
  so no surprises like C's `-1 < 1u` being false.
- **A number takes the type it meets**, if it fits: in `x + 1` with `x: u8`,
  `1` is a `u8`; `x + 300` is an error.
- **Each value keeps its type's size.** A `u8` that goes past 255 wraps
  around to 0, an `i8` past 127 to -128.
- **Unsigned types use unsigned instructions.** For a `u64`, `-1` (all
  ones) is the largest number: `/`, `%`, `>>`, `<` treat it so.
- `&&`, `||`, `!` and conditions take `bool`. `==` and `!=` compare
  integers, bools and pointers of the same type; `<` and the others,
  integers only.

## How a type is represented

Inside the compiler, a type is a number ([`types.inc`](../user/hob/types.inc)):

```
1-4   i8 i16 i32 i64
5-8   u8 u16 u32 u64
9     bool
10    "a number": a literal that hasn't met a type yet
11    null, before it meets a pointer type
16+   made types: *i64, **u8...
```

A made type is an entry in a table: "a pointer to type 4" for `*i64`.
`pointer_to` looks for the entry before making one, so `*i64` always gets
the same number, and **two types are the same when their numbers are
equal**. Comparing types is one instruction. (Steps 14 and 15 add arrays,
slices and structures to the same table.)

Every variable, parameter, function result, constant and global now
records its type: a field in its entry in the tables of names.

## Every expression returns three things

In step 12, compiling an expression only emitted code. Now each level of
the parser also returns, while compiling:

```
a0 = the expression's type
a1 = 1 if it's a constant: its value is known now, and NO code was emitted
a2 = the constant's value
```

Three things follow from that.

### 1. Type checking

Each operator checks its sides. For `a + b`, `unify` finds the common
type: the same type on both sides, or a number becoming the other side's
type. Anything else is an error, reported at the operator:

```
c: i64 = a + b;     (a: u8, b: i64)
           ^ error: mismatched types: u8 and i64
```

Where a value goes somewhere with a type (a variable, an argument, a
result, a condition), `check_implicit` checks it can: the same type, a
number that fits, or `null` for a pointer. The error is reported where the
expression starts: `expected u8, found i64`.

### 2. Constant folding

When both sides are constants, the compiler doesn't emit `li`, `li`,
`add`: it computes the result itself, and the result is a constant too.
`60 * 60 * 24` becomes `86400` while compiling, and `calc.hob`'s whole
expression becomes one instruction:

```
fn main() -> i64 {
    return (3 * 4 + 10 / 3 == 15) as i64;
}

main:  ...prologue...
       li   a0, 1
       ...epilogue...
```

The compiler computes with the very instructions the program would use
(`div`, `divu`, `sra`, `srl`...), since it runs on the same processor. So
a folded result is exactly what the program would have computed.

A consequence: `1 / 0` is now a compile error, even where it would never
run (`false && 1 / 0 == 0`). Go does the same.

### 3. Better code with constants

When only one side is a constant, it goes straight into `t0`:

```
x + 5                   x + y
  ld   a0, -8(s0)         ld   a0, -8(s0)
  li   t0, 5              addi sp, sp, -8
  add  a0, a0, t0         sd   a0, 0(sp)
                          ld   a0, -16(s0)
                          ld   t0, 0(sp)
                          addi sp, sp, 8
                          add  a0, t0, a0
```

There's a small trick: the left side is pushed *before* the compiler
knows what the right side is. If the right side turns out to be a constant,
nothing was emitted after the push, so the compiler simply takes the push
back (`code_pos` moves back 8 bytes). A division by a constant also skips
the zero check: the compiler knows it isn't 0.

## Keeping values the right size

The processor only computes on 64 bits. So the compiler keeps a promise
about every value in a register:

- a **`u8`** is always a number from 0 to 255: its upper 56 bits are 0
  (**zero-extended**);
- an **`i8`** is always from -128 to 127: its upper bits are copies of
  its sign bit (**sign-extended**). -1 is all ones.

The same for the other sizes. With that promise, comparing, dividing or
shifting the full 64-bit registers gives the right answer for the small
type.

**Loads** keep the promise: `lbu` (load byte unsigned) for a `u8`, `lb`
(sign-extending) for an `i8`, `lhu`/`lh`, `lwu`/`lw`, `ld` for the others.

**Operations** can break it: 200 + 100 in a `u8` makes 300. So after an
operation that can go out of range, the compiler **cuts** the result back
(`emit_cut`):

```
u8     andi  a0, a0, 255
u16    slli  a0, a0, 48;  srli a0, a0, 48   up to the top, back down with zeros
i8     slli  a0, a0, 56;  srai a0, a0, 56   ...back down copying the sign
i32    addiw a0, a0, 0                      the "w" instructions compute on
                                            32 bits, then sign-extend
```

300 is `0x12c`; `andi a0, a0, 255` keeps `0x2c`: 44. That's the
wrap-around the language promises, for one instruction. The 64-bit types
need nothing: the processor wraps them itself.

Not every operation needs a cut. `&`, `|` and `^` of two values in range
stay in range, and so do `%` and `>>`. `+`, `-`, `*`, `<<` and `/`
(-128 / -1 is 128 in an `i8`) get one.

**`as` is a cut too.** `300 as u8` is 44. An `i8` -1 `as u8` is 255: the
cut keeps the low 8 bits, all ones. A `u8` 255 `as i8` is -1: the
sign-extending cut copies bit 7. And converting to a bigger type needs
nothing at all: the value is already right in 64 bits.

### Signed and unsigned instructions

For each operator, the table in [`expr.s`](../user/hob/expr.s) has two
instructions:

| | signed | unsigned |
|---|---|---|
| `/` | `div` | `divu` |
| `%` | `rem` | `remu` |
| `>>` | `sra` (copies the sign bit in) | `srl` (zeros in) |
| `<` and co. | `slt` | `sltu` |

With `h: u64 = 0; h -= 1;`, `h` is all ones. `h / 2` with `divu` is
9223372036854775807; with `div` it would be 0 (-1 / 2). `h > 1` with
`sltu` is true; with `slt` it would be false. The type decides.

## Pointers

```
x: i64 = 5;
p: *i64 = &x;           // addi a0, s0, -8: x's address
*p = 6;                 // writes x
```

`&x` is the variable's address: for a local, `s0` plus its offset (`addi
a0, s0, -8`); for a global, `auipc` + `addi` (as for reading it, but
keeping the address). Variables live in memory, in their stack slot or the
program's data, so they all have one.

`*p` is a load from the address in `p`, of the right size for the type it
points to: `lbu a0, 0(a0)` for a `*u8`. And `*p = e;` is a store:

```
<p>                     a0 = the address
<the null check>
push                    keep it
<e>                     a0 = the value
pop t1                  t1 = the address
sd   a0, 0(t1)          (sb for a *u8...)
```

`p + n` moves by `n` *elements*: the compiler shifts `n` left by 0, 1, 2
or 3 (times 1, 2, 4 or 8, the size of what `p` points to). It's what makes
`*(b + 3)` the fourth byte when `b: *u8`, and the fourth `i64` when
`b: *i64`.

### The null check

`null` is address 0. Every use of a pointer (`*p` reading or writing) is
checked first:

```
bnez a0, ok              not null: go on (one instruction, normally)
li   a0, <line>
jal  ra, rt_null         "panic: null pointer, line 12"
ok:
```

Without it, reading address 0 is a page fault (nothing is mapped there),
and the kernel kills the program with a message about addresses. The check
turns that into the line in your source. What can't be checked is a
pointer that points to the wrong place: those are unchecked, as the design
says.

## A bigger stack for the compiler

The kernel gives each program a 16 KiB stack. With typed expressions, each
level of parentheses costs the compiler about 640 bytes of its own stack
(one frame per precedence level), so 30 nested parentheses would no longer
fit.

A stack is just memory that `sp` points into. So `hobc` now starts by
taking 256 KiB from the heap with `sbrk`, and moves `sp` to the top of it.
When it's done, it puts the old `sp` back. `check_stack` reads where the
new stack ends from `stack_limit`. Programs keep the kernel's 16 KiB: a
better fix (in the kernel) is on the list for later.

## Checking the compiler

The compiler's tests are now in the repository, in `tests/`, and run with:

```bash
make test
```

```
Running 197 tests...
197/197 passed
```

[`tests/run.py`](../tests/run.py) runs on your computer. It puts hobc and
the tests on a small disk, boots hobby_os in QEMU, types `hobc NAME.hob`
then `NAME` in the shell for each test, and compares what was printed with
the test's `.expect` file. Several QEMUs run at once: it takes seconds.
[`tests/README.md`](../tests/README.md) says how to add a test.

- **The expression suite, twice** ([`tests/exprs.py`](../tests/exprs.py)).
  Each expression from step 11 (updated for the types: `1 && 0` is now
  `true && false`) is compiled as written, which the compiler now folds
  into one constant, and again with every literal passed through a
  function (`n(17) / n(5)`), which forces the code to compute it at run
  time. Both must give the expected value, so the folding and the
  generated code agree: 121 programs.
- **Every integer type** at its limits
  ([`ints.hob`](../tests/programs/ints.hob)): `u8` 200 + 100, `i8`
  127 + 1, -128 / -1, `u16` 65535 + 1, `i32` overflow, `u32` 0 - 1, `u64`
  division, `>>` on signed and unsigned, unsigned comparisons, every kind
  of `as`, globals of small types, `size_of`, `~` and `-` on a `u8`.
- **Pointers** ([`ptrs.hob`](../tests/programs/ptrs.hob)): through calls
  (`inc(&x)`, `swap(&a, &b)`), to globals, to pointers (`**pp = 42`), the
  bytes of a `u64` through a `*u8` and a `*u16`, pointer to number and
  back, `null`, the null panic reading and writing.
- **63 mistakes** in [`tests/errors`](../tests/errors), 32 of them about
  types, each reported with the right message at the right place, and
  step 12's programs again.

## Try it

```bash
make run
```

- Write a function `fn wrap(x: u8) -> u8 { return x + 1; }` and call it
  with 255. Then with `x: i8` and 127.
- Make the errors: `x: u8 = 256;`, `if 1 { }`, `a + b` with two types,
  `print_int(c)` with `c: u8`.
- Pointers: write `swap(a: *i64, b: *i64)`, and call it with `&x, &y`.
- `make disasm PROG=calc`: `main` is now just `li a0, 1` between the
  prologue and the epilogue.

### Exercises

- **More folding:** `x * 1`, `x + 0`, `x * 8` (a shift) can be simplified
  even when `x` isn't a constant.
- **Immediates:** `x + 5` can be `addi a0, a0, 5`, without `t0`.
- **`p - q`:** the number of elements between two pointers of the same
  type (subtract, then shift right).

## Next

Step 14: **arrays, slices and strings**. `[64]u8`, `[]u8` with bounds
checks, string literals, `main(args)`, and the small standard library
(`print`, `read_file`...) written in Hob itself.
