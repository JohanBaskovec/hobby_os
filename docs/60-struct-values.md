# Step 60: structures as values

**Goal:** a structure is a value, like a number: copied with `=`, passed
to a function, returned by one, and written in place.

Until now, a structure could only be passed around by pointer. To move a
word in `words`' sort, every field was copied by hand:

```
text: []const u8 = t.words[i].text;
count: i64 = t.words[i].count;
...
t.words[j].text = t.words[j - 1].text;
t.words[j].count = t.words[j - 1].count;
```

A field added to `Word` and forgotten here would be a silent bug. Now:

```
w: Word = t.words[i];
...
t.words[j] = t.words[j - 1];
```

## The rules

```
struct Point {
    x: i64,
    y: i64,
}

fn add(a: Point, b: Point) -> Point {
    a.x += b.x;                     // a is add's own copy
    a.y += b.y;
    return a;
}

p: Point = Point { x: 1, y: 2 };    // a literal
q: Point = p;                       // a copy
q.x = 10;                           // p.x is still 1
r: Point = add(p, q);               // (11, 4)
z: Point = Point { y: 7 };          // x not given: 0
for pt: Point in points { ... }     // each element, copied
```

- `=` **copies**: in a declaration, an assignment (to a variable, an
  element, a field, `*p`), a literal's field.
- A **parameter** is a copy: the function can change it, the caller's
  stays as it was. That's what a number does too.
- A function can **give one structure**, as its only result (not one of
  several).
- A **literal** names its fields: `Point { x: 1, y: 2 }`. In any order; a
  field not given is zero (0, false, null, an empty slice); a comma after
  the last is fine. A field given twice, or one the structure doesn't
  have, is an error.
- `for x: T in s` over structures copies each one into `x` (step 57 said
  "use a pointer"). `for x: *T in s` still points to them.

What doesn't change:

- **Arrays** still aren't values: an array in a structure is copied with
  it, but `a = b` on arrays, an array parameter, or an array field in a
  literal are still errors. A slice (`a[..]`) is what a function takes.
- `==` doesn't compare structures.
- A **function in assembly** (`fn name(...);` in the kernel) can't take
  or give one: assembly doesn't know the convention below.

## How a structure travels

A structure's value is, as before, **its address**, in `a0`: `p.x` adds
`x`'s offset to it. So copying is a loop over its bytes, from one address
to another: `emit_copy(type, dst, src)`, in `expr.hob`. It goes by the
structure's alignment, 8 bytes at a time for a `Point`, 1 for one made of
`u8`s, so every load and store is aligned:

```
    ld      t0, 0(a1)           # q = p;  (a1: p, a0: q)
    sd      t0, 0(a0)
    ld      t0, 8(a1)
    sd      t0, 8(a0)
```

Beyond 16 of them, a loop (`t1` the offset, `t2` the address).

**A parameter**: the caller passes the address, in a register like any
argument; the function copies the bytes into its frame first thing, in
the prologue. So `add(p, q)` costs two addresses and two copies of 16
bytes.

**A result**: the bytes can't come back in registers (a structure can be
big), so the **caller** makes room in its frame, and passes the address in
`t2`, a register no argument uses. The function keeps it (in its frame:
the copies use `t2`), and `return a;` copies `a` there, and gives the
address back in `a0`:

```
    addi    t2, s0, -56         # the caller: room for the result
    jal     ra, add
    ...                         # a0 = s0 - 56: the result
add:
    ...
    addi    t0, s0, -40         # t2, kept
    sd      t2, 0(t0)
    ...                         # the body
    addi    a1, s0, -40         # return a: the caller's place
    ld      a1, 0(a1)
    ld      t0, 0(a0)           # a, copied there
    sd      t0, 0(a1)
    ...
    mv      a0, a1
```

C compilers do the same for a big structure (on RISC-V, the place's
address is a hidden first argument, in `a0`).

**A literal** is built in a new place in the frame: each field given is
stored at its offset, each field not given is zeroed, and the value is
the place's address.

```
p: Point = Point { x: n, y: 2 };
```

```
    sd      s1, -24(s0)         # x: n (in s1)
    li      a0, 2
    sd      a0, -16(s0)         # y
```

And no copy: a declaration whose value is new (a literal, or a function's
result, just made in a place of its own) makes the variable that place
(`fresh_slot` in `expr.hob`). `r: Point = add(p, q);` has the function
write straight into the new `r`.

## The first pass

`scan_body`, which chooses which variables go in registers, saw `x:` in
`Point { x: 1 }` as a declaration of a variable `x`, and gave it a
register for nothing. Now a `{` after a structure's name opens a literal,
where `name:` is a field.

## Using it

`disk/words.hob`: `add` writes a `Word` literal into the table, and
`sort` moves whole `Word`s.

## Testing

`tests/programs/struct_values.hob`: copies (and that the original
doesn't change), parameters and results, calls inside calls, a literal
with a literal inside, a field of a function's result
(`make_rect(5, 6).max.y`), a field not given, an element of an array, a
copy through a pointer, `for` by value, a structure of `u8`s (copied byte
by byte), one of 40 words (copied by a loop), and one of 2.4 KiB, so far
from `s0` that the addresses need `li` and `add`.

Errors: `lit_twice`, `lit_unknown`, `lit_array`, `lit_type`, `lit_colon`,
`lit_close` (a literal's mistakes); `struct_assign`, `struct_param` (a
structure of another type); `struct_result` (a structure among several
results); `for_each_array` (arrays still aren't copied, replacing step
57's `for_each_struct`). The arrays' errors (`array_assign`, ...) have new
words: "or put it in a structure".

## The cost

| | |
|---|---|
| `expr.hob` | `emit_copy`, `emit_frame_addr`, `compile_literal`, `emit_zero_type`; `t2` before a call |
| `stmt.hob` | copies in declarations, assignments, `for`; the parameters' copies, `t2` kept, `return` |
| `decl.hob` | what can be passed and returned; literals in `scan_body` |
| `words.hob` | using it |

## Try it

```
make run
hobby> edit t.hob
```

```
import "std";
struct Point { x: i64, y: i64, }
fn mid(a: Point, b: Point) -> Point {
    return Point { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
}
fn main() -> i64 {
    m: Point = mid(Point { x: 0, y: 0 }, Point { x: 10, y: 4 });
    print_int(m.x);
    print_char(',');
    print_int(m.y);
    print_char('\n');
    return 0;
}
```

```
hobby> hobc t.hob
hobby> t
```

### Exercises

- **Small structures in registers**: a `Point` is two words: it could
  travel in `a0` and `a1`, like a slice, with no copy at all. RISC-V's C
  convention does that for structures up to 16 bytes. What would change
  in `compile_call`, `compile_function` and `compile_return`?
- **Only the copy needed**: `p = Point { x: 1, y: 2 };` builds the literal
  in a new place, then copies it into `p`. When could it be built in `p`
  directly? (Careful with `p = Point { x: p.y, y: p.x };`.)
- **`==`**: comparing two structures byte by byte looks easy. Why is it
  wrong when a structure has padding, or a slice?

## Next

Step 61: constant expressions, `const HALF: i64 = SIZE / 2;`, and tables
of constants.
