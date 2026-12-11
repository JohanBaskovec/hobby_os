# Step 15: Structures

**Goal:** Hob gets structures: `struct Point { x: i64, y: i64 }`, fields
`p.x`, pointers to structures, arrays and slices of them, and structures
that point to their own kind (a linked list). With them, the language of
[the design](language.md)'s core is complete: what's left is to use it.

**Code:**
[`user/hob/decl.s`](../user/hob/decl.s) (structures' names, then their
layout: a new round of the first pass),
[`user/hob/expr.s`](../user/hob/expr.s) (`s.x` and `p.x`),
[`user/hob/types.s`](../user/hob/types.s) (a structure as a type: size,
alignment, name),
[`user/hob/symbols.s`](../user/hob/symbols.s) (the table of fields),
[`user/hob/stmt.s`](../user/hob/stmt.s) (structures follow the arrays'
rules), [`disk/words.hob`](../disk/words.hob) (a program using them)

> **Since step 19**, the compiler is written only in Hob. The assembly
> compiler this lesson describes was translated into Hob, function for
> function and with the same names, in steps 17 and 18
> ([`user/hob/`](../user/hob)), then removed. Its files are in this step's
> commit (see the README), and until step 18: for example
> `git show 1e6140a:user/hob/expr.s`.

## What you'll see

```
struct Point {
    x: i64,
    y: i64,
}

fn move_by(p: *Point, dx: i64, dy: i64) {
    p.x += dx;
    p.y += dy;
}

fn main() -> i64 {
    a: Point;                   // all zeros
    move_by(&a, 3, 4);
    return a.x + a.y;           // 7
}
```

[`words.hob`](../disk/words.hob) finds the most frequent words of a file.
Each different word is a structure, its text (a slice into the file:
nothing is copied) and a count, in an array of 1000:

```
struct Word {
    text: []const u8,
    count: i64,
}

struct Table {
    words: [MAX_WORDS]Word,
    used: i64,
}
```

```
hobby> hobc words.hob
hobc: wrote words (7444 bytes)
hobby> words hobbyfs.txt
26 the
10 is
10 block
8 file
7 of
...
108 different words
```

## What's new in the language

| What | Example |
|------|---------|
| a structure | `struct Point { x: i64, y: i64, }` (the last `,` is optional) |
| a variable of it | `a: Point;` (all zeros), a global `origin: Point = { 0, 0 };` |
| a field | `a.x = 5;` `a.y += 1;` `&a.x` |
| through a pointer | `p.x` with `p: *Point`: no `->` as in C, the compiler knows |
| arrays, slices | `points: [10]Point;` `points[2].x` `some: []Point = points[1..4];` |
| fields of any type | arrays, slices, other structures, pointers: `next: *Node` |

The rules follow the arrays':

- **A structure isn't copied whole**: no `a = b;`, and it can't be passed
  or returned. Pass a pointer, `&a`: it's 8 bytes, whatever the structure's
  size, and the function can change the original. (Copying comes later.)
- **A local structure starts with zeros** and can't have a value. A global
  can: `{ value, value, ... }`, the fields in order, missing ones 0.
- **`==` doesn't compare structures**: compare the fields you mean.
- **A structure can't contain itself**, even through another one: its
  size would be infinite. It can point to its own kind: `next: *Node`.
- Declarations can come in any order: `struct Line { from: Point, ... }`
  works even if `Point` comes further down, or in another file.

## Laying out a structure

A structure's fields are placed in order, each at the next offset that's
a multiple of its **alignment**: its size for a number (an `i32` at a
multiple of 4), 8 for a pointer or a slice, the element's for an array,
the largest field's for a structure.

```
struct Packet {             offset
    kind: u8,               0
    length: u32,            4     (1 to 3: padding, unused)
    flag: bool,             8
    id: i64,                16    (9 to 15: padding)
    data: [3]u8,            24
}                           size 32, alignment 8
```

The size is rounded up to the alignment too (27 becomes 32), so in a
`[10]Packet`, every element starts at a multiple of 8, and so does every
`id`. This is exactly C's rule. It matters for the processor (a `ld` from
an address that isn't a multiple of 8 is slow, or a fault on some
machines), and for the kernel: the disk's request header and the trap frame
have layouts fixed by someone else, and a structure written with the same
fields in the same order matches them.

Reordering the fields (`id` first, then `length`, then the bytes) would make
`Packet` 24 bytes. C and Hob don't do it for you: the layout is what you
write, which is what the kernel needs.

### When the sizes are known

`struct Line { from: Point, to: Point }` contains two `Point`s: its size
needs `Point`'s. If `Point` comes further down, or in another file, it
isn't known when `Line` is read. So the first pass now has three rounds:

1. **`decl_first`**: imports, constants, and the structures' **names**.
   `struct Point` makes a type at once, with its size still unknown. That's
   enough for `*Point`: a pointer is 8 bytes, whatever it points to.
2. **`decl_layout`**: the fields. It goes round all the files, and lays out
   every structure whose fields' sizes are all known. A structure that
   contains one not laid out yet waits for the next time round. Each time,
   at least one more is done...
3. **`decl_pass`**: functions and globals, using the sizes.

...unless nothing moves. Then the ones left are waiting for each other:

```
struct A { x: i64, b: B, }
struct B { a: A, }
```

An `A` contains a `B`, which contains an `A`, which contains a `B`...
infinitely big. The last round reports it:

```
struct_self.hob:1:23: error: this structure would contain itself, through this field: use a pointer (*T)
```

## A structure in the compiler

Like `*u8` or `[4]i64`, a structure is a made type: an entry in the type
table, of kind `STRUCT`. The entry points to the structure's entry in the
table of names, which holds its size, alignment, and where its fields are
in a new **table of fields** (all the structures' fields, 1024 at most):

```
fields:   name    offset   type
  ...
  12      x       0        i64       Point: S_FIRST = 12, S_FIELDS = 2
  13      y       8        i64       S_SIZE = 16, S_ALIGN = 8
  14      from    0        Point     Line: S_FIRST = 14, ...
  ...
```

Each `struct` makes a new type, even with the same fields: a `Point` and a
`Size { w: i64, h: i64 }` are different types, which is what you want.

## Fields are places

Step 14 made `a[i]` a **place** that can be read, assigned or pointed to.
A field is one too: its address is the structure's, plus the field's
offset. Like an array's, a **structure's value is its address**: nothing
else is ever needed, since it's never copied.

This is `p.y += dx` with `p: *Point`, from `make disasm PROG=...`:

```
ld    a0, -8(s0)        p
bnez  a0, ok            not null...
li    a0, 7             ...or "panic: null pointer, line 7"
jal   ra, rt_null
ok:
addi  a0, a0, 8         &p.y: p + y's offset
                        then as for any place: x += e
addi  sp, sp, -8        keep the address
sd    a0, 0(sp)
ld    t0, 0(sp)
ld    a0, 0(t0)         its value
...                     + dx
ld    t1, 0(sp)         the address, back
addi  sp, sp, 8
sd    a0, 0(t1)         store
```

`p.y` through a pointer is `(*p).y`: the pointer is loaded and checked
first. `a.y` with a local `a` is `addi a0, s0, -16`, its address, then
`addi a0, a0, 8`.

Places compose: `t.words[i].count += 1` is the address of `t.words` (a
field of `*t`), then of element `i` (checked), then of `count`. Each step
adds to the address; only the last one loads or stores. And an element of a
`[]const Point` is read only, so its fields are too: `s[0].x = 1;` is an
error.

## Checking the compiler

```bash
make test
```

```
Running 251 tests...
251/251 passed
```

- [`structs.hob`](../tests/programs/structs.hob): fields through
  pointers, nested structures (`l.to.y`), a structure declared after the
  one containing it, globals with values (`{ { 1, 2 }, { 3, 4 } }`) and
  without, `(*p).x`, `size_of`, the padding of `Packet` checked with the
  fields' addresses, a slice of structures from `alloc`.
- [`list.hob`](../tests/programs/list.hob): a linked list (`next: *Node`),
  `list.first.next.next`, and the null panic through `n.value`.
- [`imports.hob`](../tests/programs/imports.hob): a structure from an
  imported file.
- 18 new mistakes: a structure containing itself, an unknown field, a
  field twice, an empty structure, `a = b`, a structure as a parameter or a
  result, `a == b`, writing into a `[]const Point`, a structure's name as a
  value, too many values...

## Try it

```bash
make run
```

```
hobby> hobc words.hob
hobby> words hobbyfs.txt
hobby> words words.hob
```

- Write `struct Rect { from: Point, to: Point }` and `fn area(r: *Rect)`.
- Swap two fields in `Packet` and watch `size_of(Packet)` change.
- Make `A` contain `B` and `B` contain `A`. Then make one of them a
  pointer.

### Exercises

- **Copying structures:** `a = b;` could copy `size_of` bytes, 8 at a time.
  What should happen to `a = a;`? To `p.next = *p;`?
- **Shorter fields:** `a.y` for a local `a` is two `addi`s. The compiler
  could add the field's offset to the variable's (`ld a0, -8(s0)`): a
  `K_VAR` place with an offset.
- **Sorting faster:** `words` sorts by insertion, fine for 100 words. Write
  a merge sort over a `[]Word`.

## Next

The language is complete enough to write real programs: types, pointers,
arrays, slices, strings, structures, several files. Step 16: **parts of the
OS in Hob**, compiled inside the OS itself.
