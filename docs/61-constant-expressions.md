# Step 61: constant expressions, and tables

**Goal:** a constant's value can be a calculation, and so can a global's
value and an array's length; a table's length can be counted by the
compiler.

Until now, a constant was one number:

```
const PIPE_PAGES: i64 = 4;
const PIPE_SIZE: i64 = 16384;           // PIPE_PAGES pages
```

The comment says how 16384 was found, and the compiler can't check it:
change `PIPE_PAGES` and `PIPE_SIZE` is silently wrong. Now:

```
const PIPE_SIZE: i64 = PIPE_PAGES * PAGE;
```

And a table's length had to be counted by hand, then updated with each
new element (step 59 did it, adding `try` to hobc's keywords):

```
csr_names: [27][]const u8 = { "sstatus", "sie", ... };
```

Now `[_]` counts it:

```
csr_names: [_][]const u8 = { "sstatus", "sie", ... };
```

## The rules

```
const HALF: i64 = SIZE / 2;             // SIZE is further down: fine
const SIZE: i64 = 1 << 10;
const WORDS: i64 = SIZE / size_of(Pair);
const BIG: bool = SIZE > 1000 && HALF != 0;
const OUT: i64 = STDOUT;                // std's: in a file read later

enum Mode { slow = 1 << 4, fast, turbo = (Mode.fast as i64) * 2 }

buffer: [HALF + 2]u8;
start: i64 = HALF * 3 + 1;
primes: [_]i64 = { 2, 3, 5, 7, 11, 13 };            // [6]i64
squares: [_][2]i64 = { { 1, 1 }, { 2, 4 } };        // [2][2]i64
hello: [_]u8 = "hello";                             // [5]u8
```

- A **constant expression** is any expression whose value is known while
  compiling: numbers, characters, `true`, `false`, `null`, constants,
  enumerations' values, `size_of(T)`, and the operators on them (`+`...
  `>>`, `~`, `!`, comparisons, `&&`, `||`, `as`). No variable, no call,
  no string.
- It's allowed where a constant was: a constant's value, a global's value
  (and each element of an array's), an enumeration's value, an array's
  length. (A `case` already took any constant expression: step 56.)
- A constant can use constants **declared anywhere**: further down, or in
  a file read later. One that needs itself, even through others, is an
  error.
- The type rules are the same as in code: `WRAP: u8 = TOP + 10` with
  `TOP: u8 = 250` is 4 (a `u8` wraps, as it would when running), and a
  plain number that doesn't fit the constant's type is an error. A plain
  number is computed as an `i64`: for an unsigned division, use a `u64`
  constant (`UTOP / 16`).
- `[_]T`: a table, only for a global with a value. Its length is the
  number of values in its `{ }` (or of bytes, in a string for a `[_]u8`).

## Folding, again

hobc already computes calculations on constants (step 13): `60 * 60`
emits no instructions, `compile_expr` returns "a constant, 3600". So a
constant expression is just an expression, compiled by `compile_expr`,
whose result must be a constant: `const_expr`, in `decl.hob`.

Two things make that safe outside a function. First, `const_mode`: a
variable, a call or a string in it is an error at once ("count isn't a
constant: its value is only known when the program runs"), before any
code for it is written. Second, whatever code is emitted anyway is
dropped: `const_expr` puts `code_pos` back where it was. (`&&`, for
instance, emits its branch before it knows both sides are constants,
then takes it back: its own `code_pos = start`.)

## In any order

Constants were read first, file by file, in order (`decl_first`), so a
constant's value could only be a number: another constant might not be
known yet. Now `decl_const` only remembers where the constant's type and
value are:

```
struct PendingConst {
    g: *Global,                     // the constant
    file: i64,                      // where its type starts
    at: LexState,
    busy: bool,
}
```

and `const_resolve` reads them **when they're first needed**: when
`compile_name` meets a constant whose value isn't known (its `size` is
not 0, the mark), it's read on the spot. The lexer saves where it is
(`lex_save`, from step 58's `defer`), jumps to the constant's file
(`lex_select`) and place (`lex_restore`), compiles the type and the
value, and jumps back. The value can need another constant, which jumps
again: a chain of jumps, back in order.

If `A = B + 1` and `B = A * 2`, reading A reads B, which asks for A: A is
`busy`, an error: "this constant's value needs itself".

Who needs constants, and when:

1. `decl_first` reads the imports, constants' and structures' names, then,
   in a second round, the enumerations: their values can need constants.
2. `decl_layout`: the structures' fields; an array's length can need one.
3. `decl_pass`: functions' types, globals' types and values.
4. `decl_consts`: those nobody needed yet. After the functions: a
   constant calling one gets "five is a function: a constant can't call
   one", not "unknown name".

## Counting a table

`decl_global` sees the `[_]` (only allowed there: `type_counted`, read
and cleared by `parse_type`, so `[2][_]i64` is an error). `count_values`
reads ahead, counting the values at the outermost level of the `{ }`
(one after each `{` or `,` that isn't the `}`), then puts the lexer back;
the type is made with that length, then `parse_init` reads the values as
before.

## Using it

- The kernel: `cache.hob` (`PER_PAGE = 4096 / SECTOR`, `PAGES = SLOTS /
  PER_PAGE`), `file.hob` (`PIPE_SIZE`), `net.hob` (`ETH_MAX`,
  `IP_MAX_DATA`, `PING_SIZE`, `UDP_MAX_DATA`: each from the one it comes
  from).
- `asm.hob`: its tables of registers and of CSRs are `[_]`. `csr_names`
  and `csr_numbers` must have the same length; step 69 checks it.
- `sketch.hob`: its colors.

hobc itself can't yet: the seed doesn't know constant expressions.

## Testing

`tests/programs/const_expr.hob`: constants using constants further
down and in `std.hob`, `size_of`, comparisons and `&&`, a `u8` that
wraps, signed and unsigned division, enumerations' values from
calculations, arrays' lengths and globals' values from calculations, a
structure's values, tables of numbers, strings, arrays and bytes, and a
`switch` on calculations. Errors: `const_loop`, `const_call`,
`const_string`, `const_div_zero`, `const_fits`, `array_len_var`,
`enum_calc`, and `table_local`, `table_no_value`, `table_empty`.
`const_from_name`, `global_calc` and `global_name_calc` are gone: what
they refused is allowed now.

## The cost

| | |
|---|---|
| `decl.hob` | `decl_const` remembers, `const_resolve`, `decl_consts`, `const_expr`, `count_values`; the enumerations in a second round; `parse_const_value` is gone |
| `expr.hob` | `const_mode`; a constant read when needed |
| `types.hob` | `[_]`; an array's length is a `const_expr` |
| `hobc.hob` | `decl_consts` |

## Try it

```
make run
hobby> edit t.hob
```

```
import "std";
const W: i64 = 8;
const H: i64 = W / 2;
const CELLS: i64 = W * H;
board: [CELLS]u8;
digits: [_]u8 = "0123456789";
fn main() -> i64 {
    print_int(board.len);
    print_char(' ');
    print_int(digits.len);
    print_char('\n');
    return 0;
}
```

```
hobby> hobc t.hob
hobby> t
```

### Exercises

- **Untyped numbers**: Go computes its untyped constants exactly, with as
  many bits as needed: `1 << 100 >> 98` is 4. Here, numbers are 64 bits.
  What would exact constants take?
- **A table computed by a function**: a CRC's 256 entries are computed by
  a loop. Zig runs ordinary functions while compiling (`comptime`). What
  would hobc need to run one?
- **`.len` of a table**: `primes.len` is already a constant in code. Can
  it be used in a constant's value? Why, or why not?

## Next

Step 62: tagged unions and `match`: a value that is one of several kinds,
and knows which.
