# Step 14: Arrays, slices and strings

**Goal:** Hob gets its arrays (`[64]u8`), its slices (`[]u8`, a pointer
and a length together, with every index checked) and its strings. Programs
get their arguments with `main(args)`, read files, and `import` other files.
And the first library written in Hob itself: [`std.hob`](../disk/std.hob),
with `print`, `print_int`, `read_file`, `alloc`...

**Code:**
[`disk/std.hob`](../disk/std.hob) (the standard library, in Hob),
[`user/hob/expr.s`](../user/hob/expr.s) (places, indexing, slicing,
strings, calls with slices),
[`user/hob/data.s`](../user/hob/data.s) (new: globals' values, the bss,
the strings' pool),
[`user/hob/stmt.s`](../user/hob/stmt.s) (assigning places, arrays, big
frames, compiling several files),
[`user/hob/decl.s`](../user/hob/decl.s) (`import`, globals' values),
[`user/hob/types.s`](../user/hob/types.s) (`[N]T`, `[]T`, `[]const T`),
[`user/hob/runtime.s`](../user/hob/runtime.s) (`main(args)`, the bss,
the new panics),
[`user/hob/lexer.s`](../user/hob/lexer.s) (several files)

> **Since step 19**, the compiler is written only in Hob. The assembly
> compiler this lesson describes was translated into Hob, function for
> function and with the same names, in steps 17 and 18
> ([`user/hob/`](../user/hob)), then removed. Its files are in this step's
> commit (see the README), and until step 18: for example
> `git show 1e6140a:user/hob/expr.s`.

## What you'll see

`wc` counts the lines, words and bytes of a file. It was written in step 10
as an example of the language to come; now it compiles as it was:

```
import "std";

fn main(args: []u8) -> i64 {
    if args.len == 0 {
        print("Usage: wc <file>\n");
        return 1;
    }
    text: []u8, err: i64 = read_file(args);
    if err != 0 {
        print("wc: can't read that file\n");
        return 2;
    }
    ...
    for i: i64 in 0..text.len {
        c: u8 = text[i];
        ...
```

```
hobby> hobc wc.hob
hobc: wrote wc (4792 bytes)
hobby> wc hello.txt
1 lines, 10 words, 67 bytes
hobby> wc nothing.txt
wc: can't read that file
[exited with code 2]
```

A wrong index doesn't read some other variable, or crash later somewhere
else: it stops the program, at the line where it happened.

```
a: [3]i64;
i: i64 = 3;
a[i] = 1;
```

```
panic: index 3 out of bounds (length 3), line 7
[exited with code 255]
```

## What's new in the language

| What | Example |
|------|---------|
| arrays | `buf: [64]u8;` (all zeros) `a[i] = 5;` `a.len` (a constant) |
| slices | `s: []u8 = buf[2..10];` `buf[..n]` `s[i..]` `s.len` `s.ptr` |
| read-only slices | `[]const u8`: the elements can be read, not changed |
| strings | `"hello\n"` is a `[]const u8` |
| globals with values | `primes: [5]i64 = { 2, 3, 5, 7, 11 };` `name: []const u8 = "hob";` |
| arguments | `fn main(args: []u8) -> i64` |
| imports | `import "std";` compiles `std.hob` too (once) |
| `syscall` | 5 arguments now: `syscall(n, a, b, c, d)` |

The rules, also in [the language's design](language.md):

- **Every index is checked**, and every slice's bounds: `0 <= i < s.len`,
  `0 <= i <= j <= s.len`. Out of bounds, the program stops with a panic.
  A constant index into an array is checked by the compiler.
- **An array is never copied.** It can't be assigned whole, passed or
  returned: pass a slice of it, `a[..]`. A slice is two numbers, so passing
  one costs the same whatever its length.
- **A local array starts with zeros**, like every variable. It can't have
  a value: `a: [3]i64 = ...;` is an error; set the elements.
- **A string can't be changed**: it's a `[]const u8`. `s: []u8 = "hi";` is
  an error. A `[]u8` becomes a `[]const u8` on its own (it only loses the
  right to write), never the other way.
- **A pointer has no length**: `p[i]` is an error. Make a slice first,
  `p[0..n]`, and that slice is checked.
- `print_int` and `print_char` aren't built in any more: they're in
  `std.hob`, written in Hob.

## The standard library, in Hob

[`std.hob`](../disk/std.hob) is an ordinary Hob file, on the disk with the
programs. `import "std";` adds it to the compilation, as if it were part of
the program. Every function is a few lines over `syscall`:

```
fn print(text: []const u8) {
    _ = syscall(SYS_WRITE, text.ptr as i64, text.len, 0, 0);
}
```

| Function | Does |
|----------|------|
| `print(text: []const u8)` | write text |
| `print_int(n: i64)`, `print_char(c: u8)` | write a number, a character |
| `getc() -> i64` | wait for a key (-1: Ctrl-C) |
| `read_file(name: []const u8) -> ([]u8, i64)` | a whole file, and 0 (or an error code) |
| `write_file(name: []const u8, data: []const u8) -> i64` | write a file: 0, or an error code |
| `alloc(size: i64) -> []u8` | new bytes, all 0 (never given back) |
| `copy(to: []u8, from: []const u8)`, `equal(a, b) -> bool` | copy, compare bytes |
| `exit(code: i64)`, `uptime() -> i64`, `sleep(ms: i64)` | the rest of the kernel's calls |

`print_int` is a good read: it shows an array, a slice of it, and a trick.
The digits come out last first (1234 % 10 is 4), so they're written from
the end of a buffer backwards, then printed as one slice:

```
fn print_int(n: i64) {
    buf: [20]u8;
    i: i64 = buf.len;
    m: i64 = n;
    if m > 0 {
        m = -m;
    }
    while true {
        i -= 1;
        buf[i] = ('0' - m % 10) as u8;     // m % 10 is between -9 and 0
        m /= 10;
        if m == 0 {
            break;
        }
    }
    if n < 0 {
        i -= 1;
        buf[i] = '-';
    }
    print(buf[i..]);
}
```

The trick: the number is made *negative*, not positive. The smallest
`i64`, -9223372036854775808, has no positive twin (the largest is ...807),
so `-n` would overflow. Every positive number has a negative twin.

`read_file` asks the kernel twice: once for the size (with a buffer of 0
bytes), then, with `alloc`, for the bytes.

There's a price: a program compiles all of `std`, even the functions it
doesn't call. `hello` is 4 KB, where `calc` (no import) is under 1 KB.
Leaving out what's never called is an exercise below.

## How a type is made

`[N]T`, `[]T` and `[]const T` go into the table of made types, next to the
pointers of step 13 ([`types.inc`](../user/hob/types.inc)). An entry has a
kind, the type it's made of, and for an array its length:

```
*u8          kind POINTER,     of u8
[20]u8       kind ARRAY,       of u8, 20 elements: 20 bytes
[]u8         kind SLICE,       of u8: 16 bytes (pointer, length)
[]const u8   kind CONST_SLICE, of u8: 16 bytes
[3][4]i32    kind ARRAY,       of [4]i32 (itself an entry), 3 elements: 48 bytes
```

As before, the same type always gets the same number, so comparing types
is still one instruction.

## A slice takes two registers

Until now, every value fit in `a0`. A slice is a pointer *and* a length: it
travels as `a0` (the pointer) and `a1` (the length), and is pushed as two
words. Calls count registers, not parameters:

```
fn total(a: []const u8, b: []const u8, c: []const u8, d: i64, e: i64) -> i64
//        a0, a1         a2, a3         a4, a5         a6      a7
```

That's 8 registers' worth, the most. Results work the same way: `read_file`
returns its `[]u8` in `a0, a1` and its error in `a2`.

## Places

`a[i]` can be read, assigned (`a[i] = 5;`), changed (`a[i] += 1;`) and
pointed to (`&a[i]`). So compiling `a[i]` can't just load the element: what
happens next depends on what comes after it. It returns a **place** instead,
and its caller decides. `compile_unary_any` returns one more thing than in
step 13: `a3`, the kind of what it compiled.

| Kind | What | Emitted so far |
|------|------|----------------|
| `K_VALUE` | just a value: `3`, `f(x)`, `a + b` | the value, in `a0` |
| `K_VAR` | a variable, `x` | nothing |
| `K_ADDR` | a place in memory: `a[i]`, `*p` | its address, in `a0` |
| `K_CONST_ADDR` | the same, in a `[]const`: read only | its address, in `a0` |

Then:

- **To read it**, `to_value` emits a load: `ld a0, -16(s0)` for a
  variable, `ld a0, 0(a0)` for an address (`lbu` for a `u8`...). A slice
  takes two loads.
- **To assign it**: a variable takes one store. Another place keeps its
  address on the stack while the value is computed:

  ```
  <the address of a[i]>      a0 = &a[i]
  addi sp, sp, -8            push it
  sd   a0, 0(sp)
  <the value>                a0 = the value
  ld   t1, 0(sp)             the address, back
  addi sp, sp, 8
  sd   a0, 0(t1)             store
  ```

- **`&`** takes the address: `addi a0, s0, -16` for a variable; an address
  is already there.

Assigning `*p = e` used to be a special case in `stmt.s`; now it's one
place among others, and `(*p)[2] = 9;` works too.

## Indexing, checked

This is `s[i]` with `s: []const u8`, from a real program
(`make disasm` shows it):

```
ld    a1, -8(s0)        s: its length...
ld    a0, -16(s0)       ...and its pointer
addi  sp, sp, -16       push both
sd    a0, 8(sp)
sd    a1, 0(sp)
ld    a0, -24(s0)       a0 = i
ld    t1, 0(sp)         t1 = the length
bltu  a0, t1, ok        i < length? Then it's fine.
mv    a2, t1            Otherwise: panic, with i, the length,
mv    a1, a0            and the line
li    a0, 2
jal   ra, rt_index      "panic: index 3 out of bounds (length 3), line 2"
ok:
ld    t0, 8(sp)         the pointer
addi  sp, sp, 16
add   a0, t0, a0        the element's address: pointer + i * 1
lbu   a0, 0(a0)         the element (a u8)
```

One comparison checks both ends: `bltu` compares as **unsigned** numbers,
and a negative `i` is a huge unsigned number. -1 is 0xffff...ffff, never
below a length.

The element's address is the pointer plus `i` times the element's size:
a shift for 2, 4, 8 bytes (`slli a0, a0, 3` for an `i64`), a `mul` for
other sizes.

For an array, the length is known: `li t1, 20`. With a constant index,
`a[2]`, the push is taken back, and for an array, the check happens in the
compiler: `a[3]` on a `[3]i64` is an error before the program runs.

A slice `s[i..j]` checks `j <= length` and `i <= j` (two branches, so
`rt_slice` can say which bounds were wrong), then computes the new slice:
pointer + i * size, length j - i. Nothing is copied: the new slice
points into the same memory.

## Arrays

An array's **value is its address**. `a[i]` and `a[i..j]` only need that,
and an array is never copied (that's why it can't be assigned whole), so
it's all the code ever needs. `.len` is a constant: no code at all.

A local array **starts with zeros**. Small ones get one `sd zero` per
8 bytes:

```
addi  a0, s0, -32       a: [4]i64, at -32
sd    zero, 0(a0)
sd    zero, 8(a0)
sd    zero, 16(a0)
sd    zero, 24(a0)
```

Arrays over 64 bytes get a loop.

### Bigger frames

A function's frame can now be big: `big: [1000]i64;` is 8000 bytes. Two
instructions had assumed small numbers:

- **The prologue's `addi sp, sp, -SIZE`.** An `addi` reaches 2047 at most.
  The frame's size is only known at the end of the function, so the
  prologue now keeps two instructions for it, filled in at the end:
  `addi sp, sp, -SIZE` and a `nop` (an instruction that does nothing:
  `addi zero, zero, 0`) for a small frame, or `lui t0, SIZE >> 12` and
  `sub sp, sp, t0` for a big one (rounded up to 4096).
- **`ld a0, -2400(s0)`**: an offset beyond -2048 doesn't fit either. The
  address is computed first: `li t1, -2400; add t1, s0, t1; ld a0, 0(t1)`.

A frame can be 12 KiB at most: the stack is 16 KiB. Bigger tables belong
in a global, or in `alloc`'s memory.

## Strings

A string is a `[]const u8` pointing into the program itself. The lexer
already decoded `"tab:\t"` into its bytes (step 10); the compiler copies
them into a **pool**, which is appended after the code at the very end.

While the code is compiled, the pool's address isn't known yet (the code
isn't finished), so each string is emitted with a placeholder and
remembered, like the calls of step 12:

```
auipc a0, 0             a0 = the string's address (fixed up at the end:
addi  a0, a0, 0         pc + the distance to it)
li    a1, 3             a1 = its length
```

`data_finish`, at the very end, writes the distances in (`make disasm`
shows something like `auipc a0, 0x0; addi a0, a0, 116`). Like everything
in the code, it works wherever the program is loaded.

## Globals: data and bss

A program is now laid out like this:

```
0x40000000
[ runtime ][ data ][ code ][ strings ]       the file
                                        [ bss ]    allocated at start
```

- **Data**: the globals with a value. `primes: [5]i64 = { 2, 3, 5, 7, 11 };`
  is written into the file, byte by byte, by the first pass. A table costs
  nothing when the program starts: it's already there. The code reaches it
  with `auipc`, like before.
- **BSS**: the globals without a value, `buf: [4096]u8;`. They're all
  zeros, and writing zeros into the file would be a waste. Instead, the
  start-up routine asks the kernel for that much memory (`sbrk`, whose
  pages come zeroed), and keeps its address in the register **`gp`**,
  the "global pointer", which nothing else uses. A global of the bss is
  `ld a0, 24(gp)`: one instruction. (The name comes from 1950s assemblers:
  "Block Started by Symbol".)

This is how ELF files and Linux programs work too: `.data` and `.bss` are
the sections' real names.

## main(args)

The kernel leaves the command line's arguments at the top of the stack, as
a zero-terminated string, with `a0` pointing to it (step 7). The start-up
routine counts its bytes (the length goes in `a1`) and calls `main` with
them: `args` is a `[]u8`. `main` can also take nothing:
`fn main() -> i64` still works.

## import

`import "std";` reads `std.hob` and adds it to a table of files (16 at
most). A file imported twice is read once. The first pass now goes in two
rounds:

1. **Imports and constants**, file after file. The table of files grows
   while it's read: `std` is read after the main file, and an import
   inside `std` would add a third one. Constants come first because an
   array's length can be a constant: `buf: [SIZE]u8;`.
2. **Functions and globals**, file after file. Their types can now use
   every constant, from every file.

The second pass compiles every file's functions. Each error says which file
it's in: `std.hob:28:4: error: ...`.

**Names are shared by all the files**: your program calls `print`, not
`std.print` (namespaces come later). So declaring your own `print` is an
error, which says where the first one is:

```
std.hob:28:4: error: this name is already declared in mine.hob
```

There's one exception. Hob doesn't let a name hide another, but a
**local can hide a global of another file**. `std.hob`'s
`read_file(name: []const u8)` must work in a program with a global called
`name`: inside `read_file`, `name` is its parameter. Without this, adding
a global to your program could break the library.

## Checking the compiler

```bash
make test
```

```
Running 232 tests...
232/232 passed
```

The test disks now carry `std.hob`. The old tests `import "std";` (their
line numbers moved by one, nothing else), and the new ones cover:

- **arrays** ([`arrays.hob`](../tests/programs/arrays.hob)): zeroed, set
  in a loop, `+=` on an element, a slice of a global table, a `[3][4]i32`,
  an 8000-byte array in a frame, `&a[2]`;
- **slices** ([`slices.hob`](../tests/programs/slices.hob)): returned,
  two at once, slices of slices writing into an array, empty, from
  `alloc`, from a pointer;
- **strings and globals** ([`strings.hob`](../tests/programs/strings.hob),
  [`globals.hob`](../tests/programs/globals.hob)): an array of strings,
  `[8]u8 = "hob"`, globals far from `gp` and from the code;
- **the panics** for an index and a slice; **`main(args)`**, with a new
  `// args: one two` line telling the runner what to type; **`import`**,
  with a library [`lib_math.hob`](../tests/programs/lib_math.hob) that the
  runner puts on the disk without running it;
- **24 new mistakes**: a string into a `[]u8`, writing into a `[]const`,
  `p[i]`, an array assigned whole, an index out of a constant array's
  bounds, `s == t` on slices, a missing import, a frame over 12 KiB...

## Try it

```bash
make run
```

```
hobby> hobc wc.hob
hobby> wc hello.txt
hobby> hobc guess.hob
hobby> guess
```

`guess` used to print its messages one `print_char` at a time; now it has
strings. `primes` imports `std` for `print_int`.

- Write `upper.hob`: read a file named in `args`, make its letters
  uppercase in place (`text[i] -= 32;`), and `write_file` it back.
- Index out of bounds on purpose, with a variable, then with a constant.
- Read [`std.hob`](../disk/std.hob): every function is a few lines.
  `make disasm PROG=hello` shows them compiled, after the runtime.

### Exercises

- **Dead functions:** compile only the functions that are called, starting
  from `main` (the calls are all known after the second pass... or are they
  needed earlier?). `hello` would shrink to a few hundred bytes.
- **Constant indexes:** `a[2] = 7;` with a local array computes
  `addi a0, s0, -32; addi a0, a0, 16`, pushes it, and stores through it.
  It could be one `sd a0, -16(s0)`.
- **`parse_int(s: []const u8) -> (i64, bool)`** in `std.hob`, then a
  `calc` that adds the numbers given as arguments.

## Next

Step 15: **structures**. `struct Point { x: i64, y: i64 }`, `p.x`, arrays
and slices of structures, and pointers to them: the last piece before Hob
can be used to write parts of the OS, and its own compiler.
