# Step 188: enumerations by name

An enumeration's values have names in the program, `Color.green`, but
not when it runs: hobc turns `Color.green` into 1, and the name is gone.
To print one, a program wrote the names again by hand, as the kernel's
`socket_state` does for TCP's states:

```
switch s.state {
    case .listen { return "LISTEN"; }
    case .syn_sent { return "SYN_SENT"; }
    ...
}
```

Ten names written twice, and an eleventh value added to the enumeration
would print nothing until someone remembers the switch. The compiler
knows every name; now it can give them to the program:

```
enum Color { red, green, blue }

name_of(Color.green)                    "green", a []const u8
values_of(Color)                        red, green, blue: a []const Color
```

and std, with those two, finds a value from its name:

```
c: Color = Color.red;
ok: bool = false;
c, ok = value_named[Color]("blue");     Color.blue, true
```

Other languages do the same in their own way. C can't (a trick, "X
macros", writes the list once and expands it twice). Go has a separate
tool, `stringer`, that writes the switch for you. Rust derives `Debug`,
and Zig has `@tagName`, a built-in like ours.

## name_of: a comparison for each value

`name_of` is a built-in, like `size_of` and `sqrt` (step 84): hobc
compiles it itself, without a call. Its argument must be an
enumeration's value:

```
name_of(3)                              error: name_of takes an enumeration's value, not a number
```

If it's a constant (`name_of(Color.blue)`), hobc looks the name up while
compiling, and the code is the same as for `"blue"`: the string's address
and length, from the pool (step 169). Otherwise the value is compared with
each of the enumeration's:

```
  <x>; mv t2, a0
  li t0, 0; bne t2, t0, 1f              red?
  auipc a0, ...; addi a0, ...; li a1, 3     "red"
  j end
1:li t0, 1; bne t2, t0, 2f              green?
  ...
  li a0, 0; li a1, 0                    none of them: ""
end:
```

Each `bne` jumps over one name, so hobc patches it as soon as the name
is written (`patch_b`). The `j end`s all go to the same place, not
known until the last value: hobc keeps their positions in a list and
patches them all at the end, as a `break` does.

Why not a table, `names[x]`? Because an enumeration's values can be any
numbers: `enum Port: u16 { ssh = 22, http = 80, https = 443 }` would need
a table of 444 names, most of them empty. And a value that's none of the
names, `7 as Color`, has to give something: `""`. The comparisons get
there for free; a table would need a bounds check first.

## values_of: the values, in the pool

`values_of(Color)` takes a type, as `size_of` does. The values are known
while compiling, so they go where the strings go: in the pool, after the
code. `emit_values` writes each value's bytes, as wide as the
enumeration's integer type (8 bytes for Color, 2 for Port), and the
result is a slice of them: the pool's address and how many.

There's a catch: a `[]const Color` must start at a multiple of 8. A load
of 8 bytes from an address that isn't one is slow on some RISC-V
processors, and a trap on others. The pool's offsets are easy: round
`pool_size` up first. But where does the pool start? Right after the
code, and the code is a multiple of 4: an instruction's size. So
`values_of` sets `pool_aligned`, and `data_finish` puts a 4-byte zero
before the pool when the code ends between two multiples of 8. Programs
that don't use `values_of` stay exactly as they were.

## value_named, in std

From a name, its value: go through `values_of(T)`, compare `name_of` of
each with the name.

```
fn value_named[T](name: []const u8) -> (T, bool) {
    values: []const T = values_of(T);
    for i: i64 in 0..values.len {
        if equal(name_of(values[i]), name) {
            return values[i], true;
        }
    }
    return values[0], false;
}
```

It's a generic function (step 78): hobc compiles it again for each `T`
it's used with, and `values_of(T)` and `name_of(values[i])` are then
about that `T`. Called with a structure, it's an error in std.hob,
`values_of takes an enumeration`. `T` only appears in the results, so
the call must say it: `value_named[Color]("blue")`.

A name not found gives the first value and false: an enumeration always
has at least one, so there's always something to give.

## The test

tests/programs/std_enum.hob prints every Color by name, a constant's
name, and `""` for `7 as Color`. It goes through a `u16` enumeration whose
values aren't 0, 1, 2 (each of its 2-byte values read from the pool) and
a `u8` one, prints the name of a field of a structure, and finds a value
with `value_named`, and one that isn't there. tests/errors has
name_of_number.hob and values_of_struct.hob, the two errors.
tests/programs/try.hob had a function called `name_of`: renamed, since
the name is a built-in's now.

## Exercises

1. The kernel's `socket_state` writes TCP's states in capitals. Could it
   use `name_of`? What would it need that the kernel doesn't have?
2. With 50 values, `name_of` makes up to 50 comparisons. Make hobc use a
   table when the values are 0, 1, 2... with no gaps, as most are.
3. Make dbg's `p` print an enumeration's variable by name, `green`, not
   `1`. What would hobc have to put in the debug information (step 154)?
4. `value_named` compares every name. When would a Map (step 185) of names
   be better, and where would it be made?
