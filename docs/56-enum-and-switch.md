# Step 56: `enum` and `switch`

**Goal:** give names to a set of values, and choose among them in one
statement. Until now, a kind of thing was a list of constants:

```
const TCP_LISTEN: i64 = 1;
const TCP_SYN_SENT: i64 = 2;
...
state: i64,                 // TCP_LISTEN, TCP_SYN_SENT...
```

and a choice was a chain of `else if`, each comparing again:

```
if c == 'n' {
    return 10, pos + 2;
} else if c == 't' {
    return 9, pos + 2;
} else if c == 'r' {
...
```

Nothing stopped `s.state = 7` (a number with no name), or
`s.state = KEY_UP` (a name from another list), and a chain of 23 `else if`
compares 23 times to find the last case. This is the first step of a new
arc, "Hob grows", where the language gets the features the [design
document](language.md#later) left for later, now that hobc compiles
itself.

## Enumerations

```
enum Color { red, green, blue }             // 0, 1, 2
enum Size: u8 { small = 1, medium, large = 10, huge }   // 1, 2, 10, 11
enum Signed: i8 { minus = -2, zero = 0, plus }

c: Color = Color.red;
if c == Color.green { ... }
if p.size > Size.medium { ... }             // in their numbers' order
n: i64 = Size.large as i64;                 // 10
w: Size = 200 as Size;                      // allowed: a Size with no name
```

An enumeration is a **type of its own**, with values that have names. Each
value is a number: one more than the previous one, from 0, unless given
(`= 10`, a number or a character). The numbers are kept as an integer type,
`i64` unless `: u8` (or any of `i8`...`u64`) says otherwise: a `Size` takes
one byte in a structure, an array, a variable.

What it can do:

- `==`, `!=`, `<`, `<=`, `>`, `>=` between two values of the same
  enumeration. (`<` compares the numbers: `Signed.minus < Signed.zero`, an
  `i8` comparison, signed.)
- `as` turns it into any integer, and any integer into it, cut to its size
  like any `as`. That's the way out, and the way in: `200 as Size` is a
  `Size`, with a number no name has.
- Constants, globals, fields, arrays, parameters, results:
  `const FAVORITE: Color = Color.green;`,
  `palette: [3]Color = { Color.blue, Color.red, FAVORITE };`.

What it can't: arithmetic (`Color.red + 1`), mixing two enumerations,
mixing with a number:

```
enum_add.hob:4:14: error: mismatched types: Color and a number
enum_mismatch.hob:4:18: error: mismatched types: Color and Shape
enum_fit.hob:1:27: error: this value's number doesn't fit in u8
enum_no_dot.hob:3:19: error: an enumeration's value is written Name.value: expected .
```

That's the point: `s.state = KEY_UP` is now an error, and
`fn socket_state(s: *Socket) -> []const u8` can't be called with anything
but a socket.

### In the compiler

An enumeration is declared like a structure: in `decl_first`, the first
round over the files, so any file can use it, in any order. Its name is a
global of kind `Sym.enumeration`, and its values go in the table of
fields, each with its number where a field has its offset. Its type is a
new kind of made type, `TypeKind.enumeration`, whose `elem` points to the
global and whose `count` holds the base type. Two functions do most of the
work:

```
// storage_type: the type a value is kept as: an enumeration's base type,
// or the type itself.
fn storage_type(t: i64) -> i64 {
    if is_enum(t) {
        return type_entry(t).count;
    }
    return t;
}
```

Loading a `Size` from memory takes `lbu`, a `Signed` takes `lb`:
`emit_load` asks `is_signed(storage_type(t))`. A comparison asks the same,
to pick `blt` or `bltu`. Everything else (sizes, alignment, globals'
values) goes through `type_size`, which for an enumeration is its base
type's.

`Color.red` is a constant: `compile_name` finds `Color`, of kind
`Sym.enumeration`, reads the `.` and the value's name, and gives
(the type `Color`, constant, 0). No code: like `RED` when it was a
`const`. The difference is only in the type.

## `switch`

```
switch x {
    case 1, 2 { ... }
    case 3 { ... }
    else { ... }
}
```

- `x` is an integer or an enumeration's value, computed once.
- Each `case` lists **constants**: numbers, characters, constants' names,
  enumerations' values. On an enumeration, `.red` is short for
  `Color.red`.
- **No fall-through**: a case's block runs, then the switch is done. (C's
  `switch` goes on into the next case unless told `break`: the cause of
  many bugs, and of `/* fall through */` comments.) A block can list
  several values instead, `case 1, 2`, which is what fall-through was
  mostly used for.
- `break` and `continue` still mean the loop around the switch: in C,
  `break` inside a `switch` leaves the switch, and a loop needs a `goto`.
- A value appears in **one** case only. `else`, if any, comes last.
- On an **enumeration**, without `else`: every value must have its case.

```
enum Color { red, green, blue }
fn f(c: Color) {
    switch c {
        case .red { }
        case .blue { }
    }
}
switch_missing.hob:3:5: error: this switch has no case for Color.green (and no else)
```

So adding a value to an enumeration finds every `switch` that forgot it.
And when a value has no case and there's no `else`: on an integer, nothing
happens. On an enumeration, the value has no name (`200 as Size`), which
is a bug somewhere: the program stops.

```
panic: no case for 9 in this switch, line 7
```

### Choosing the case: compares, or a table

The cases' blocks come first in the code, and the code that chooses after
them: a switch doesn't know its values until it has read them all, and
by then the blocks are compiled. hobc emits `j choose` before the blocks,
and patches it once `choose` is there. The jumps from `choose` to the
blocks go backward, to known places.

`choose` is one of two things. With few values, or values far apart, a
compare for each:

```
fn kind(c: u8) -> i64 {
    switch c {
        case 'a', 'e', 'i' { return 1; }
        case ' ' { return 2; }
        else { return 0; }
    }
}
```

```
    mv      s1, a0              # c (a register variable)
    j       choose
a:  li      a0, 1               # case 'a', 'e', 'i'
    j       end
b:  li      a0, 2               # case ' '
    j       end
e:  li      a0, 0               # else
    j       end
choose:
    li      t0, 97              # 'a'
    beq     s1, t0, a
    li      t0, 101             # 'e'
    beq     s1, t0, a
    li      t0, 105             # 'i'
    beq     s1, t0, a
    li      t0, 32              # ' '
    beq     s1, t0, b
    j       e
```

With 4 values or more, close together (spanning at most 3 times their
number, and 512 at most), a **jump table**: one `j` for each number from
the lowest to the highest, found by computing its address.

```
enum Day: u8 { mon, tue, wed, thu, fri, sat, sun }

fn hours(d: Day) -> i64 {
    switch d {
        case .sat, .sun { return 0; }
        case .fri { return 6; }
        case .mon, .tue, .wed, .thu { return 8; }
    }
}
```

```
    mv      s1, a0
    j       choose
we: li      a0, 0               # case .sat, .sun
    j       end
fr: li      a0, 6               # case .fri
    j       end
wd: li      a0, 8               # case .mon...
    j       end
choose:
    li      t1, 7               # 7 numbers: 0...6
    bgeu    s1, t1, none        # (unsigned: a negative is huge)
    slli    t0, s1, 2           # 4 bytes a jump
    auipc   t1, 0               # here
    add     t1, t1, t0
    jr      12(t1)              # here + 12: the table
    j       wd                  # 0 mon
    j       wd                  # 1 tue
    j       wd                  # 2 wed
    j       wd                  # 3 thu
    j       fr                  # 4 fri
    j       we                  # 5 sat
    j       we                  # 6 sun
none:
    mv      a1, s1              # panic: no case for ... in this switch
    li      a0, 4               # line 4
    jal     hob_panic
```

That's 7 instructions to reach any case, however many there are. When the
lowest value isn't 0, an `addi t0, s1, -low` first (`error_text`'s go from
-23 to -1). A number in the table with no case jumps to the `else`, or to
the end of the switch, or to the panic. The table is `jal zero`s, not
addresses: no data in the code, and the same `patch_j` as every other
jump.

Why 3 times? A table costs 4 bytes for each number in its span, a compare
8 bytes for each value. With values spread a lot (1, 100, 10000), the
table would be mostly holes, and big: compares win. C compilers make the
same choice, with their own numbers.

### Where things are kept

A switch's values are only known at its end, so hobc keeps lists while it
reads one: each value and its case, each case's position, each jump to
the end. They're on the heap, made at the first switch (programs without
one don't pay), and shared by switches inside each other: each switch
remembers where its part of the lists starts, and gives the space back at
its end. 1024 values and 512 cases, at once, at most.

One more detail: after a case's block, `j end`, unless the block already
ends with a jump nothing else reaches, like a `return`. In both examples,
every case returns: the `j end` would never run. `ends_with_jump` checks
the last instruction, and that nothing jumps to the position after it
(`label_pos`, the peepholes' guard since step 20).

## Using them

With the compiler understanding them, its own source can use them. That
takes two commits, as in step 19: the compiler with the new features,
built from a source that doesn't use them yet (so that the old
`seed/hobc` can compile it), becomes the new `seed/hobc`. Then the source
changes. `tools/seedcheck.py` checks the chain: each seed is what the
previous one builds from its commit's source.

Then:

| Where | Before | After |
|---|---|---|
| `symbols.hob` | `SYM_NONE`...`SYM_STRUCT`, 7 constants | `enum Sym` (8 values) |
| `types.hob` | `TK_POINTER`...`TK_STRUCT` | `enum TypeKind` |
| `expr.hob` | `K_VALUE`..., `MODE_LOAD`..., `CMP_EQ`..., `LEVEL_ADD` | `enum Place`, `Access`, `Cmp`, `Level` |
| `stmt.hob` | `JUMP_BREAK`, `JUMP_CONTINUE` | `enum JumpKind` |
| the compiler | chains of `else if` | 24 `switch`es |
| `net.hob` | `TCP_LISTEN`...`TCP_CLOSED`, `state: i64` | `enum Tcp`, `state: Tcp` |
| `std.hob` | `error_text`: 23 `else if` | a jump table |
| `screen.hob`, `edit.hob` | the escape sequences, the keys | `switch` |

The lexer's `read_escape`:

```
switch c {
    case 'n' { return 10, pos + 2; }
    case 't' { return 9, pos + 2; }
    case 'r' { return 13, pos + 2; }
    case '0' { return 0, pos + 2; }
    case '\\', '\'', '"' { return c as i64, pos + 2; }
    case 'x' { ... }
}
```

And the compiler's `compile_statement`, the first word of a statement:

```
switch tok.kind {
    case T_NAME { compile_name_statement(); }
    case T_IF { compile_if(); }
    case T_WHILE { compile_while(); }
    ...
}
```

Token kinds are small numbers, close together: tables, mostly. Compiling
the compiler (`time hobc hobc.hob`, on one hart, the median of 15) went
from 0.209 s to 0.201 s: 4% faster, for 136 more bytes (120 804). The
compiler it writes is the same, byte for byte.

## The lexer

Three new keywords: `enum`, `switch`, `case`. They're numbered 32 to 34
(`T_LAST_KEYWORD` moves), in the table of keywords' texts and its hash
table (step 22). A name that was one of them before is now an error: no
program used them.

## Testing

`tests/programs/enums.hob`: values numbered from 0, given, after a given
one; base types `u8` and `i8` (a signed comparison); in constants, global
arrays, a structure (its size: the fields' sizes); `as` both ways; a value
with no name. `tests/programs/switch.hob`: compares and tables, negative
values, values far apart, several values a case, `.value` on an
enumeration, switches inside switches and inside loops (`break` leaves
the loop), the `else`, and, last, the panic: `no case for 9 in this
switch, line 7`.

The errors, 15 new tests: a case missing, a value twice, a case that isn't
a constant or doesn't fit, `else` before a case, a switch on a slice;
arithmetic on an enumeration, two enumerations mixed, a number where
an enumeration goes, a value it doesn't have (`Color.blue`), two values
with the same name, a number that doesn't fit the base type, a base type that isn't an integer, an empty enumeration, `Color red`
without its dot. And `tok_keywords56`: the three new keywords, and names
that start like them.

## The cost

| | |
|---|---|
| `lexer.hob` | `enum`, `switch`, `case` |
| `types.hob` | `TypeKind.enumeration`, `storage_type` |
| `decl.hob` | `decl_enum`: the values, checked; `Name.value` in a constant |
| `expr.hob` | `Name.value`; comparisons and `as` with enumerations |
| `stmt.hob` | `compile_switch`, `choose_case`, `check_cases` |
| `runtime.hob`, `hobrt.s` | the panic "no case for N in this switch" |
| `seed/hobc` | the compiler that understands them |
| `net.hob`, `std.hob`, `screen.hob`, `edit.hob`, the compiler | using them |

## Try it

```
make run
hobby> edit e.hob
```

and write:

```
import "std";
enum Fruit: u8 { apple, pear, plum }
fn price(f: Fruit) -> i64 {
    switch f {
        case .apple { return 3; }
        case .pear, .plum { return 5; }
    }
    return 0;
}
fn main() -> i64 {
    print_int(price(Fruit.pear));
    print_char('\n');
    print_int(price(7 as Fruit));
    return 0;
}
```

```
hobby> hobc e.hob
hobby> e
```

Remove `.plum` from its case, and compile again.

### Exercises

- **Its name**: `print(Color.red)` can't print `red`: the names are only in
  the compiler. Write the function a switch gives, then think about what a
  `name_of(c)` built into the compiler would take (the names in the
  program's strings, a table of slices).
- **Dense or not**: change 3 in `choose_case` to 1, then 10. Compile the
  compiler; how big is it? How long does it take to compile itself?
- **Ranges**: `case 'a'..'z'` would be handy in the lexer. What would the
  table do with it? And the compares (two of them)?
- **The missing return**: `hours` above returns in every case, and every
  value has its case; yet hobc writes the "this function didn't return"
  panic after the switch. When could it know better?

## Next

Step 57: `for x in slice`, and `break` and `continue` that name the loop
they leave.
