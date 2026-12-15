# Step 169: string constants

**Goal:** a name for a string, as `const` gives one to a number.

```
const ALARMS_FILE: []const u8 = "/alarms.txt";

fd: i64 = open(ALARMS_FILE, OPEN_READ);
```

## Before

A constant was one value: a number, a `bool`, a pointer, an
enumeration's value (step 61). A string is two, its bytes' address and
its length, so it had to be a global: `alarms_file: []const u8 =
"/alarms.txt";` in the Clock (step 160). That works, but a global can
change: nothing says it won't, and it takes 16 bytes of the program's
data, with a pointer into its strings.

## A constant of type []const u8

`const NAME: []const u8 = "text";` is the one slice a constant can be.
Its value must be a string, as written: not a calculation, not another
constant.

The compiler puts its bytes in the program's strings once (`pool_add`,
the pool every `"text"` goes in since step 18) and keeps where, and the
length, in the constant's entry (`Global.value` and `length`). Then each
use:

| where | what's written |
|---|---|
| an expression: `print(NAME)` | `emit_pooled`: the same `auipc`/`addi` and `li` as for `"text"`, to those bytes |
| a global's value: `saved: []const u8 = NAME;` | the bytes' address (a fixup, as for a string) and the length |
| a table's: `{ NAME, "other" }` | the same, for that element |

So `NAME.ptr` is the same address wherever it's used: one copy of the
bytes, however many uses.

Like every constant, it can be declared after its first use, and in
another file (`std.SOMETHING`).

## What it can't be

- In a calculation: `const SIZE: i64 = NAME.len + 1;` is refused. A
  constant's calculation is done by the compiler, and a string's address
  is only known once the program is laid out. (Its `.len` would be
  known, but one rule is easier to remember.)
- A `[]u8`: a constant's bytes can't be written to.
- Anything but a string as its value: `const NAME: []const u8 = 5;`.

## Used

The Clock's `alarms_file` is `const ALARMS_FILE` now.

## The test

`tests/programs/string_consts.hob`: a constant printed, passed, put in
a global and in a table, its length, one copy of its bytes, one declared
after its use. `tests/errors`: a constant's string in a calculation, a
`[]u8` constant, a number for a string's value.

## What's next

Step 170: `return f(x);` in a function that gives several values.
