# Step 57: `for x in s`, and loops with names

**Goal:** two small things that loops were missing. Going through a
slice took an index that only served to read the elements:

```
for i: i64 in 0..text.len {
    if text[i] < '0' || text[i] > '9' {
        return false;
    }
}
```

and leaving two loops at once took a flag, checked by the outer loop:

```
found: bool = false;
for y: i64 in 0..h {
    for x: i64 in 0..w {
        if grid[y][x] == '#' {
            found = true;
            break;
        }
    }
    if found {
        break;
    }
}
```

## `for x: T in s`

```
for c: u8 in text {
    if c < '0' || c > '9' {
        return false;
    }
}
```

`s` is a slice or an array, computed once. `c` is each element in turn,
from the first; its type is written, like every variable's, and must be
the elements'. It exists only inside the loop.

To change the elements, or for elements that can't be copied (arrays and
structures: copying one comes later), `x` is a **pointer** to each
instead:

```
for c: *u8 in text {                // lowercase, in place
    if *c >= 'A' && *c <= 'Z' {
        *c += 32;
    }
}
for p: *Point in points {
    p.x += 1;
}
```

What hobc says otherwise:

```
for_each_type.hob:3:12: error: expected the elements' type, u8, or a pointer to one: *u8
for_each_struct.hob:4:12: error: an array or a structure isn't copied: go through them with a pointer, *Point
for_each_const.hob:2:12: error: a []const's elements can't be changed: no pointer to them, x: u8
for_each_number.hob:2:19: error: expected .. (for i: i64 in a..b), or a slice or an array to go through, found a number
```

A `[]const u8`'s elements can't be changed, so no pointer to them: that's
the last one but one.

### Telling the two loops apart

`for i: i64 in a..b` and `for x: T in s` start the same way. hobc compiles
what follows `in`, then looks at the next token: `..` is a range, `{` a
slice. Only then does it check what it got: for a range, an integer `i`;
for a slice, the elements' type. (So `for i: bool in 0..3` is still
reported at the `in`, as before.)

### The code

Two hidden variables, like the end of a range (step 21): where we are,
and where the elements end, both addresses. Nothing else: no index, no
length.

```
fn count_char(text: []const u8, c: u8) -> i64 {
    n: i64 = 0;
    for b: u8 in text {
        if b == c {
            n += 1;
        }
    }
    return n;
}
```

```
    mv      s3, a0              # text.ptr
    mv      s4, a1              # text.len
    mv      s5, a2              # c
    li      s2, 0               # n
    mv      a1, s4
    mv      a0, s3              # text, once
    add     a1, a0, a1          # its end: ptr + len × 1
    mv      s6, a0              # pos
    mv      s7, a1              # end
top:
    bgeu    s6, s7, exit        # pos < end?
    lbu     s1, 0(s6)           # b = *pos
    bne     s1, s5, next        # if b == c
    addi    s2, s2, 1           #     n += 1
next:
    addi    s6, s6, 1           # pos += 1 (the elements' size)
    j       top
exit:
```

The same function with an index, `for i: i64 in 0..text.len`, takes 8
instructions a turn instead of 6: `text[i]` is an address to compute
(`add`), and a bounds check (`bltu`, and a panic if it fails), which can't
fail there, but hobc can't tell. Going through the elements, there's no
index to check: the loop can't leave the slice.

For an array, the length is known: its end is an `addi`. For elements of
8 bytes, the length is shifted (`slli a1, a1, 3`); for a size that isn't
a power of 2, a `mul`.

### The hidden variables in registers

hobc decides which variables go in registers before compiling a function
(step 21), by counting each name's uses, more inside loops. A range's
hidden end has a name no variable can have: dots, one per `for` it's in.
A slice's loop has two: the end's dots, and `#`s for where it is. The
count adds both when a `for`'s header has no `..`, or only inside
brackets (`for c: u8 in line[1..5]`).

When there are more names than registers, they stay in the frame, and
the code loads them, as for a range: a test, `crowded`, has 12 variables
used more than the loop's own.

## Loops with names

```
rows: for y: i64 in 0..grid.len {
    for x: i64 in 0..grid[y].len {
        if grid[y][x] == c {
            fx = x;
            fy = y;
            break rows;
        }
    }
}
```

A name, a colon, then a `while` or a `for`: that loop has a name, and a
`break` or `continue` can say which loop it means. Without a name, it's
the innermost loop, as before. `continue rows` goes to the next `y`.

It looks like a declaration (`rows: i64 = 0;`), and hobc reads it as one
until the token after the colon: a type, or `while` or `for`. Which is
why it costs nothing to the parser: `compile_declaration` checks that
token before reading a type.

```
loop_name_unknown.hob:3:15: error: no loop around here has this name
loop_name_twice.hob:3:16: error: a loop around this one already has this name
loop_name_under.hob:2:8: error: a loop's name can't be _
```

Two loops one after the other can have the same name; one inside the
other can't.

### Patching the jumps

A `break`'s target isn't known when it's compiled: hobc writes a `j` to
nowhere and keeps it in a list, and the loop's end patches its jumps
(step 12). With names, a jump in an inner loop can be for an outer one.
So each jump remembers the depth of its loop, and each loop, at its end,
patches only the jumps of its own depth. The others stay in the list, for
the loop they're for, which ends later:

```
fn loop_leave(saved: i64, to_continue: i64, to_break: i64) {
    kept: i64 = saved;
    for i: i64 in saved..jumps_count {
        j: *Jump = &jumps[i];
        if j.depth != loop_depth {          // An outer loop's: kept.
            jumps[kept].at = j.at;
            ...
            kept += 1;
        } else if j.kind == JumpKind.to_break {
            patch_j(j.at, to_break);
        } else {
            patch_j(j.at, to_continue);
        }
    }
    jumps_count = kept;
    loop_depth -= 1;
}
```

Each loop's name is in a table, by depth: `break rows` looks for it from
the innermost loop out.

Why not `goto`? It can do this, and anything else: jump into a loop, over
a declaration, backward to anywhere. A named `break` can only leave loops
it's in, which is what it's for (Java, Rust, Go and Zig chose the same).

## Using them

The programs compiled by the new hobc can use them (not hobc itself, nor
`std.hob`, which hobc imports: `seed/hobc`, which compiles them, doesn't
know them). Eight loops became `for x in s`: in `words.hob` (lowercase,
through pointers), `gfx.hob` (filling a line of pixels), `net.hob`,
`virtio.hob`, `asm.hob` (its names' hash), `rally.hob` and `tokens.hob`.

## Testing

`tests/programs/for_each.hob`: slices and arrays (global, local), empty
slices, strings, slices of slices, `i8` and `u16` elements (signed, two
bytes), pointers to change `i64`s and structures, `break` and `continue`,
loops inside each other, and `crowded`, whose hidden variables stay in
the frame. `tests/programs/loop_names.hob`: `break` and `continue` naming
the outer loop of two or of three, a named `while`, a `switch` inside
(its `break` is the loop's), and the same name used again after its loop.
And 8 errors: the 4 above about `for`, the 3 about names, and the
element's variable used after its loop.

## The cost

| | |
|---|---|
| `stmt.hob` | `compile_for_each`; `compile_for` tells the loops apart; names: `compile_named_loop`, `find_loop`, `Jump.depth`, `loop_leave` |
| `decl.hob` | the counting: a slice's two hidden variables; a loop's name isn't a variable |
| programs | 8 loops |

## Try it

```
make run
hobby> edit e.hob
```

```
import "std";
names: [3][]const u8 = { "ada", "bob", "cy" };
fn main() -> i64 {
    outer: for a: []const u8 in names {
        for b: []const u8 in names {
            if b.len < a.len {
                continue outer;
            }
            print(a);
            print(b);
            print_char(' ');
        }
    }
    print_char('\n');
    return 0;
}
```

```
hobby> hobc e.hob
hobby> e
hobby> hobc words.hob
hobby> words hobbyfs.txt
```

### Exercises

- **An index too**: `for i: i64, x: T in s` would give both. What
  hidden variables would it take? (Hint: one more, or compute it from
  `pos`.)
- **Backwards**: a loop from the last element to the first. Which
  instructions change?
- **The bounds check**: in `for i: i64 in 0..s.len { ... s[i] ... }`,
  `s[i]` can't be out of bounds either, if the loop doesn't change `s`.
  What would hobc need to know to skip the check?
- **Named blocks**: Zig lets `break` leave any named block, not only a
  loop, with a value. What would that take here?

## Next

Step 58: `defer`, code that runs when a block ends, however it ends.
