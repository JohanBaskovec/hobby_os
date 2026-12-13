# Step 62: tagged unions and `match`

**Goal:** a value that is one of several kinds, and knows which.

The editor's `read_key` returned an `i64`: a character (0 to 255), or one
of the special keys, numbered from 1000 so they couldn't be mistaken for
one (`KEY_LEFT: i64 = 1000`...), or -1 when there was no keyboard. Every
caller had to know the convention: `if key < 0 || handle_key(key)`, and
`if key >= ' ' && key < 256` for "a character I can insert". Nothing
stopped a 1003 from being inserted into the text.

Now a key says what it is:

```
union Key {
    char: u8,
    left,
    right,
    ...
    page_down,
    none,
}

fn read_key() -> Key {
    c: i64 = getc();
    if c < 0 {
        return Key.none;
    }
    ...
    case 'A' { return Key.up; }
    ...
}

match key {
    case .char(c) { return handle_char(c, confirming); }
    case .left { _ = move_left(); }
    ...
    case .none { return true; }
}
```

## The rules

```
union Shape {
    circle: i64,                // a radius
    rect: Point,
    label: []const u8,
    empty,                      // nothing more
}

s: Shape = Shape.circle(2);
t: Shape = Shape.empty;

match s {
    case .circle(r) { ... }     // r: a copy of the i64
    case .rect(p) { ... }       // p: a copy of the Point
    case .label, .empty { ... } // two at once: no value taken
}
```

- `union Name { ... }` declares the **variants**: a name and the type of
  its value, or a name alone. At least one, 256 at most. A value can be
  of any type but an array (put it in a structure).
- `Name.variant(value)` makes one; `Name.variant` for one without a value.
- `match` reads one: each case is `.variant`, `.variant(x)` to take a copy
  of its value into a new variable `x` (`_` to not keep it), or several
  variants without values. Without an `else`, **every variant needs its
  case**: adding one to the union makes the compiler list the `match`es
  to update.
- There's no other way to read a union: `s.circle` is an error.
- A union is a value, like a structure (step 60): copied, passed,
  returned, in arrays, in structures. A local or a global one starts as
  zeros: its first variant, with a zero value. A global can't be given
  another value.
- `switch` stays for integers and enumerations; `match` is for unions.

C has `union` too, without the tag: the program must remember which
member is there, and reading the wrong one silently gives garbage. A
"tagged union" with `match` is what Rust calls an `enum` and ML calls a
"variant type"; Zig has `union(enum)` and `switch`.

## In memory

A tag, a `u8` (the variant's number: 0, 1, 2... in order), then the
value, all values at the same place: there's only one at a time. The
place is the largest alignment of the values, and the union is as big as
the tag and the biggest value:

```
Shape:   | tag | 7 bytes of padding | the value: up to 16 bytes |    24 bytes
Key:     | tag | the u8 |                                            2 bytes
```

To the compiler, a union is a structure (`TypeKind.structure`), with
`is_union` set in its entry: so everything step 60 does for structures,
copies, parameters, results, is done for unions too, for nothing. Its
variants go in the table of fields, as an enumeration's values do: the
name, the value's type (0: none), and the tag where a field has its
offset. `layout_union`, in `decl.hob`, is `layout_struct`'s sibling.

## The code

`Shape.circle(r)` is made like a literal, in a new place in the frame:

```
    sd      s1, -24(s0)         # the value: r, at the place + 8
    sb      zero, -32(s0)       # the tag: 0, circle
    addi    a0, s0, -32         # its address: the union's value
```

`match` is `switch`'s code (step 56): the blocks first, then the code that
chooses, on the tag. Its blocks need the union's address, to take the
value: it's kept in the frame.

```
fn area(s: Shape) -> i64 {
    match s {
        case .circle(r) { return 3 * r * r; }
        case .square(a) { return a * a; }
        case .empty { return 0; }
    }
    return -1;
}
```

```
    addi    a0, s0, -16         # s (the parameter's copy)
    sd      a0, -24(s0)         # its address, kept
    lbu     a0, 0(a0)           # its tag
    j       choose
circle:
    ld      t1, -24(s0)         # r = the value at 8
    ld      a0, 8(t1)
    sd      a0, -32(s0)
    ...                         # 3 * r * r
square:
    ...
empty:
    li      a0, 0
    j       epilogue
choose:
    beqz    a0, circle
    li      t0, 1
    beq     a0, t0, square
    li      t0, 2
    beq     a0, t0, empty
    mv      a1, a0              # none of them: a panic, "no case for
    li      a0, 3               # 7 in this switch, line 3" (a tag that
    jal     rt_switch           # isn't one: memory gone bad)
```

With more variants, the choice is a jump table, like `switch`'s.
`compile_switch` takes `is_match`: the union's address is kept and its tag
loaded, each case reads `.variant` (`variant_case`) rather than a
constant, and `bind_variant` makes the variable, in a scope around the
block. `check_cases`, which lists an enumeration's missing values, lists
a union's missing variants.

## Using it

`user/edit.hob`: `Key`, as above. The special keys' numbers are gone, and
`handle_key` is now a `match`, with the characters in `handle_char`.

## Testing

`tests/programs/unions.hob`: a union of a number, a structure, a slice and
nothing; `match` with values taken, several variants in a case, an
`else`; unions passed, returned, in an array, through a pointer, zeroed;
a union of `u8`s (2 bytes); `_` for a value not kept. Errors:
`match_not_union`, `switch_union`, `match_missing`, `match_unknown`,
`match_bind_none`, `match_bind_two`, `union_field`, `union_literal`,
`variant_unknown`, `variant_paren`, `variant_no_value`, `variant_type`,
`union_array`, `union_init`, `union_empty`, `union_twice`. `tok_union`:
the two keywords.

## The cost

| | |
|---|---|
| `lexer.hob` | `union`, `match` |
| `decl.hob` | `layout_union`; unions in the passes |
| `expr.hob` | `compile_variant`; no fields, no literal |
| `stmt.hob` | `match` in `compile_switch`, `variant_case`, `bind_variant` |
| `edit.hob` | `Key` |

## Try it

```
make run
hobby> edit t.hob
```

```
import "std";
union Answer {
    number: i64,
    word: []const u8,
    nothing,
}
fn ask(i: i64) -> Answer {
    if i == 0 {
        return Answer.nothing;
    }
    if i % 2 == 0 {
        return Answer.word("even");
    }
    return Answer.number(i * 10);
}
fn main() -> i64 {
    for i: i64 in 0..4 {
        match ask(i) {
            case .number(n) { print_int(n); }
            case .word(w) { print(w); }
            case .nothing { print("-"); }
        }
        print_char(' ');
    }
    print_char('\n');
    return 0;
}
```

```
hobby> hobc t.hob
hobby> t
```

### Exercises

- **A pointer to the value**: `case .rect(&p)` could give a `*Point` into
  the union, to change it in place. What does `bind_variant` become? And
  what if the block then puts another variant in the union?
- **`if s is .circle`**: a test without a `match`. What would it compile
  to?
- **The value in a register**: `r` is copied into the frame, then read
  from there each time. The register choice (step 21) doesn't see it: why
  not, and what would it take?

## Next

Step 63: function pointers: a function as a value, for tables like the
shell's commands.
