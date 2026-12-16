# Hob: the design of our language (draft)

hobby_os will get its own programming language, **Hob**: based on C, small
and close to the machine like C, but with the mistakes C is famous for fixed.
Its compiler will run inside hobby_os, and will one day compile itself.

The name comes from hobby_os, and a hob is the top of a stove: home cooking.
Hob source files end in `.hob`.

## The constraint that shapes everything

The first compiler is written **by hand, in RISC-V assembly**. Every feature
costs hundreds of lines of it. So we build in two stages:

1. **The core.** The assembly compiler only understands a small core: just
   enough to write a comfortable compiler in it.
2. **Growing.** We rewrite the compiler in the language itself (that's
   "self-hosting"). From then on, a new feature costs a few dozen lines of the
   language instead of hundreds of assembly, and the language can grow, in
   itself.

Everything below is marked **core** (stage 1) or **later**.

A second constraint: there's no assembler or linker inside hobby_os. So the
compiler produces **machine code directly**: a program file in the same
format as our current programs (raw bytes loaded at `0x40000000`). It
compiles a whole program at once: the program and the files it imports.

## A taste

```
import "std";

fn main(args: []u8) -> i64 {
    print("Hello from Hob!\n");
    return 0;
}
```

The `wc` program, which we wrote in assembly in step 7:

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

    lines: i64 = 0;
    words: i64 = 0;
    in_word: bool = false;
    for i: i64 in 0..text.len {
        c: u8 = text[i];
        if c == '\n' {
            lines += 1;
        }
        if c <= ' ' {
            in_word = false;
        } else if !in_word {
            words += 1;
            in_word = true;
        }
    }

    print_int(lines);
    print(" lines, ");
    print_int(words);
    print(" words, ");
    print_int(text.len);
    print(" bytes\n");
    return 0;
}
```

Things to notice:

- `args` and `text` are **slices**: a pointer and a length together.
  `text.len` is always there, and `text[i]` is checked against it.
- **Every variable states its type**, after its name: `lines: i64 = 0;`.
  The compiler never guesses a type, so you never have to either: reading a
  line tells you everything about it. Parameters and structure fields are
  written the same way.
- `read_file` returns **two values**: the contents and an error code.
- `if` and `for` need no parentheses, but always need braces.

## The changes from C, and why

The starting point was a list of things to change in C if it could be
redesigned. Here is what we keep from it, and how.

| C's problem | Our answer | When |
|-------------|------------|------|
| Arrays turn into bare pointers and lose their length | Slices `[]T`, with a length; indexing is bounds-checked | core |
| Strings end with a zero byte (slow `strlen`, `strcpy` overflows) | Strings are slices of bytes, `[]u8`; read-only ones are `[]const u8` | core |
| `x & MASK == 0` means `x & (MASK == 0)` | Bitwise operators bind tighter than comparisons | core |
| Declarations like `void (*signal(int, void (*)(int)))(int)` | `name: type`, always written; functions start with `fn` | core |
| Undefined behavior (signed overflow...) | Everything is defined, except what raw pointers do (see [Pointers](#pointers)) | core |
| Integer types of unclear size, implicit conversions, `017` is octal | `i8`...`u64`, no implicit conversions, no octal | core |
| `#include` pastes text, macros leak everywhere | `import` compiles another file; no preprocessor | core (simple) |
| `switch` falls through, `if (x = 0)` | Assignment is a statement; `switch` without fall-through | core / step 56 |
| Cleanup with `goto fail` | `defer` | step 58 |
| Errors via `errno` or "return -1 and hope" | Multiple return values; `try` to pass an error on | core / step 59 |
| Null pointers anywhere | Pointers that can't be null; `?*T` for one that can | step 66 |
| `gets`, `strtok`... | Our own small library, taking slices | core |

Several of these make the **compiler simpler**, not just the language
better. C's declarations are the hardest part of parsing C: in `a * b;`, you
can't tell whether it multiplies or declares a pointer without knowing
whether `a` is a type name. In Hob, a declaration starts with a keyword
(`fn`, `struct`, `const`, `import`) or with a name followed by `:`, so the
parser always knows from the first two words what comes next.

## The core language

### Files and declarations

A program is one or more files. At the top level there are only these
declarations:

```
import "std";                    // compile std too (once)

const BUF_SIZE: i64 = 512;       // a named constant

struct Point {                   // a structure
    x: i64,
    y: i64,
}

counter: i64 = 0;                // a global variable
primes: [_]i64 = { 2, 3, 5, 7, 11 };            // a table: [5]i64
words: [3][]const u8 = { "fn", "struct", "if" };

fn add(a: i64, b: i64) -> i64 {  // a function
    return a + b;
}
```

- **Order doesn't matter.** A function can call one defined further down,
  a structure can use one declared later. The compiler reads all the
  declarations first (see [How the compiler will work](#how-the-compiler-will-work)).
- **A global's initial value is a constant**: a number, a character, a
  string, `true`, `false`, `null`, a constant's name (since step 19), a
  calculation on them (step 61: `SIZE * 2 + 1`, `size_of(Point) * 4`), or
  for an array, a list of them in braces:
  `stores: [4]i64 = { SB, SH, SW, SD };`. The compiler writes these values
  straight into the program file, so tables cost nothing when the program
  starts. (Since step 88, they're on pages of their own, apart from the
  code, which is read-only: a program with any pays for up to 4 KiB of
  zeros in its file.) Missing elements are zero: `{ 1, 2 }` for a `[5]i64` gives
  `1, 2, 0, 0, 0`. Too many is an error. With `[_]`, the length is the
  number of values: `primes: [_]i64 = { 2, 3, 5 };` is a `[3]i64`.
- **A constant's value is a calculation too** (step 61):
  `const HALF: i64 = SIZE / 2;`, with `+ - * / % & | ^ << >> ~ !`,
  comparisons, `&&`, `||`, `as`, `size_of(T)`, other constants and
  enumerations' values, but no variables and no calls. The constants it
  uses can be anywhere: further down, in another file. One that needs
  itself (`A = B + 1`, `B = A * 2`) is an error.
- **A constant can be a string** (step 169): `const NAME: []const u8 =
  "text";`. Its bytes are in the program once, wherever it's used: in
  an expression, a global's value, a table's. Not in a calculation (its
  address is only known when the program runs), and only a `[]const u8`.
- **Names** belong to their file (step 76). Two files can declare the
  same name; `io.print` is io.hob's (the file's name without its folder
  and `.hob`, as imported). A plain name is the current file's, or else
  that of the one file it imports that has it (step 171: a library that
  imports std gets std's `print`, whatever the program has), or else the
  only other file's that has it; if several have it, say which. A
  variable or a global of the same name as a file wins: `p.x` is a field
  even with a `p.hob`. A local (a parameter, a variable) can hide a global
  of *another* file: a library's `fn f(name: ...)` keeps working in a
  program with a global called `name`. A program's `main` is its main
  file's.
- **A name that starts with `_` is its file's own** (step 82): `fn
  _helper()`, `_count: i64`, `struct _Node`, a method `fn Point._norm`.
  Other files don't see it, and can't say `io._helper`; two files can
  each have their own `_helper`.
- **`import "lexer" as lx;`** (step 82): in this file, `lx.read_token()`
  is lexer.hob's. The file's own name works too.
- **A function nothing reaches from `main` isn't in the program** (step
  83): it is still checked, then its code is left out. `import "std";`
  costs only the functions the program uses.
- Comments start with `//` and go to the end of the line. There are no
  `/* */` comments.
- Statements end with `;`.

### Types

| Type | What it is |
|------|------------|
| `i8` `i16` `i32` `i64` | signed integers of 8, 16, 32, 64 bits |
| `u8` `u16` `u32` `u64` | unsigned integers |
| `bool` | `true` or `false` |
| `f64` | a 64-bit floating-point number (step 72) |
| `f32` | a 32-bit floating-point number (step 77) |
| `*T` | pointer to a `T`: never `null` (since step 66) |
| `?*T` | pointer to a `T` that can be `null`: checked before it's followed |
| `[N]T` | array of N elements of type T (N is a constant) |
| `[]T` | slice: pointer + length, 16 bytes |
| `[]const T` | read-only slice: its elements can be read, not changed |
| `struct Name` | a structure, written just `Name` |

**Floating point came late** (step 72). Nothing written first (the
compiler, the editor, the file system) needed fractions, and the kernel
didn't save the floating-point registers when it switched programs. Until
then, fractions were integers scaled by a fixed factor: `12.5` stored as
`12500` thousandths, the way DOS-era 3D games did it. See
[Floats](#floats).

### Integers

- **Overflow wraps around**, for every type: a `u8` that goes past 255
  starts again at 0, an `i64` past the largest value becomes the most
  negative. Nothing about integers is undefined.
- **The result of every operation has the operation's type.** With
  `a: u8 = 200` and `b: u8 = 100`, `a + b` is a `u8`: 44 (300 - 256), and
  `(a + b) / 2` is 22, not 150. The processor computes on 64 bits, so the
  compiler adds an instruction or two after each operation on a smaller
  type to cut the result back to size. Unsigned types use the unsigned
  instructions (`divu`, `remu`, `sltu`, `srl`): for a `u64`, `-1` is the
  largest number, not a negative one.
- **No implicit conversions.** Both sides of `+` or `==` must have the same
  type. To convert, write `x as u8` (cut to 8 bits) or `c as i64` (extend).
- **Number literals take the type they're used as**: in `b: u8 = 65;`,
  `65` is a `u8`. If it doesn't fit (`b: u8 = 300;`), it's a compile
  error. With nothing to say otherwise (`print_int(2 * 3)` takes an `i64`
  anyway, but `2 * 3 == 6` alone says nothing), a number is an `i64`.
- **Calculations on constants are done by the compiler**: `60 * 60 * 24`
  becomes `86400` in the program. So `1 / 0` is a compile error, not a
  panic. Numbers are 64-bit: for the 64-bit types, any 64-bit number fits
  (`0xffff_ffff_ffff_ffff` is -1 as an `i64`, the largest `u64` as a
  `u64`). For the smaller ones, the range is checked.
- **`as` converts** between integer types (cutting or extending: `300 as
  u8` is 44, an `i8` -1 `as u8` is 255), from `bool` to an integer (0 or 1;
  the other way is `x != 0`), between pointer types, and between pointers
  and `i64`/`u64`.
- **Literals:** `42`, `0x2a` (hex), `0b101010` (binary), `1_000_000` (the
  `_` is ignored). Characters: `'a'`, with escapes `'\n'` `'\t'` `'\r'`
  `'\0'` `'\\'` `'\''` `'\x41'`. No octal.
- **Shifts** use the low 6 bits of the amount, as the processor does. The
  amount can be any integer type; the result has the left side's type.
  `>>` on a signed type copies the sign bit; on an unsigned one it brings in
  zeros.
- **Division rounds toward zero**: `-17 / 5` is -3, and `-17 % 5` is -2 (the
  remainder has the sign of the number divided). The most negative number
  divided by -1 wraps around to itself.
- **Division by zero stops the program** with a message. The processor
  wouldn't (it returns -1), but a silent wrong answer is worse.

### Floats

`f64` is a 64-bit floating-point number, IEEE 754's binary64 (step 72).

- **Literals** have a point with digits on both sides, or an exponent:
  `3.14`, `0.5`, `6.02e23`, `1e-9`, `1_000.25`. Each is the f64 nearest to
  the decimal, exactly. `0.5..1.5` is two floats and a `..`.
- **`+ - * /` and the comparisons**, between two `f64`s. No `%`, bitwise
  operators or shifts.
- **No implicit conversions**: `x * 2` is an error, write `x * 2.0`, or `n
  as f64` for a variable. `x as i64` (or `u8`...) rounds toward zero, then
  cuts to the type; past the `i64` range, or NaN, it's the largest `i64`.
- **Division by zero doesn't stop the program**: `1.0 / 0.0` is infinity,
  `0.0 / 0.0` is NaN, which is equal to nothing (`x != x` is true only for
  NaN). The processor and IEEE 754 say so.
- **Constants are literals**: `const PI: f64 = 3.14159;` or `-2.5`. The
  compiler computes nothing with floats: `1.5 * 2.0` is computed by the
  program, never folded, so `const TAU: f64 = PI * 2.0;` is an error.
- An `f64` can be a field, an element, a global, a parameter or a
  result, like an `i64`. Not in a `switch`, a `for` range, nor in a part of
  the kernel (`hobc -k`): the floating-point registers are the programs'.
- **`f32`** (step 77) is IEEE 754's binary32, in 4 bytes: 24 bits of
  precision (about 7 digits), up to 3.4e38. It does what an `f64` does,
  between two `f32`s. A constant `f64` (a literal, a constant's name)
  becomes the nearest `f32` where one is expected: `x: f32 = 0.1;`,
  `x * 2.0`. A variable needs `as`: `d as f32` (the nearest), `x as f64`
  (exact).
- `disk/math.hob` (`import "math"`) prints them and has a few functions:
  see [The standard library](#the-standard-library).

### Variables

```
x: i64 = 5;          // name, type, value
y: i64 = x * 2;
buf: [512]u8;        // no value: all zeros
```

- **The type is always written.** There's no type inference: `y = x * 2;`
  with no `y` declared is an error, not a new variable. It's more to type,
  but every declaration reads the same way, and a typo in a name can't
  silently create a new variable.
- **Every variable starts initialized**: with its value, or with zeros.
  Reading garbage from an uninitialized variable is impossible.
- Variables are visible in the block where they're declared.
- **No shadowing:** a block can't declare a name that's already visible
  from an outer block (or a parameter, or a global of the same file). In
  C, an inner `x` silently hiding an outer one is a classic source of
  bugs: here it's a compile error, and you pick another name.
- A local array can't be given a value: `a: [3]i64;` starts with zeros,
  then set its elements.

### Slices and arrays

```
buf: [64]u8;                   // an array: 64 bytes, right here
s: []u8 = buf[0..10];          // a slice of its first 10 bytes
s[3] = 'x';                    // checked: 3 < s.len
rest: []u8 = buf[10..];        // from 10 to the end
all: []u8 = buf[..];           // the whole array
n: i64 = s.len;                // the length
p: *u8 = s.ptr;                // the pointer
```

- `a[i..j]` makes a slice of elements `i` to `j - 1`, from an array, a
  slice, or a pointer. Either bound can be left out. From an array or a
  slice, it's checked: `0 <= i <= j <= a.len`, or the program stops. (From a
  pointer, nothing can be checked: a pointer doesn't know any length.)
- **Every index is checked.** `s[i]` with `i` outside `0 .. s.len - 1` stops
  the program with a message giving the line number. The check costs one
  instruction: compared as unsigned numbers, a negative `i` looks huge, so
  `bgeu i, len, fail` catches both cases.
- A string literal like `"hi\n"` is a `[]const u8` (see below).
- **An array is never copied**: it can't be assigned whole, passed or
  returned. Pass a slice of it, `a[..]`. An array's length `N` is a number
  or an integer constant, a calculation too: `buf: [SIZE * 2]u8;`. `a.len`
  is a constant.
- **A pointer has no length**, so `p[i]` is an error: make a slice first,
  `p[0..n]`, and index it (`p[i..]` is an error too: give the end).

#### Read-only slices

A string literal is one piece of data in the program, used again each time
its line runs. If it could be changed, the change would stay:

```
fn greet() {
    s: []u8 = "hello";      // error: a literal is a []const u8
    print(s);
    s[0] = 'j';             // otherwise, the next greet() would print "jello"
}
```

So there are two kinds of slices:

- `[]u8`: the elements can be read and changed.
- `[]const u8`: they can only be read. `s[0] = 'j'` is a compile error.

A `[]u8` can be given wherever a `[]const u8` is expected: it only loses a
permission, so it's safe, and it's the one conversion Hob makes on its own.
The other way is refused. That's why the library's functions that only read
text take `[]const u8`: `print` accepts a literal and a buffer alike.

To have a string you can change, copy it into an array:

```
buf: [5]u8;
copy(buf[..], "hello");     // buf is yours: buf[0] = 'j' is fine
```

(As always, `s.ptr` gives a raw pointer, which can write anywhere. The
protection covers code that uses slices.)

### Pointers

```
x: i64 = 5;
p: *i64 = &x;         // address of x
*p = 6;               // x is now 6
q: *i64 = p + 1;      // the next i64 in memory (8 bytes further)
```

Pointers are the **raw, unchecked** tool: arithmetic, conversion to and from
integers (`p as u64`), conversion between pointer types (`p as *u8`). Slices
are the safe tool, and the one to use for buffers. The kernel's code needs
pointers (device registers are at fixed addresses); most programs shouldn't.

**`*T` is never null; `?*T` can be (step 66).** `null` (or `0 as *T`)
can't be a `*T`, and a `?*T` can't be followed (`*p`, `p.x`, `p.m()`)
until the code has checked it:

```
next: ?*Node = n.next;
if next != null {
    print_int(next.value);          // next is a *Node in here
}
```

A local `?*T` is known not to be null (it **narrows** to a `*T`):

- in `if p != null { here }`, and the `else` of `if p == null`;
- after `if p == null { return; }` (or `break`, `continue`, a call to a
  function that never returns, `-> !`), and after `if p == null { p =
  &x; }`;
- in `while p != null { here }`;
- on the right of `p != null && ...` and `p == null || ...`;
- after it's given a `*T`: `p = &x;`, `p: ?*T = &x;`.

Until it's given a `?*T` again, or `&p` is taken, or (in a loop) the loop
assigns it. Only local variables and parameters narrow: copy a field or
a global into a local first. `p as *T` converts without a test of the
code's own: it's checked when the program runs (a panic if `p` is null).
A `*T` converts to a `?*T` by itself.

**What Hob checks when the program runs:** a `*T` can still be 0 where
memory was never set (a global without a value, fresh memory from
`alloc`). Using one stops the program with `panic: null pointer, line N`.
That costs one instruction per use.

**What it can't check**, as in C (or in Rust's `unsafe` code): a pointer
moved past its object by arithmetic, a pointer made from an integer, or a
pointer to a variable that no longer exists:

```
fn bad() -> *i64 {
    x: i64 = 5;
    return &x;      // x's place on the stack is reused once bad() returns
}
```

Writing through such a pointer corrupts memory, with the same hard-to-find
consequences as in C. This is the one place where Hob doesn't protect you:
pointers are what make a language able to write an OS. Prefer slices, and
keep pointers to the code that needs them.

**There's no `void *`.** In C, a `void *` turns into any other pointer type
without a word, so a mistake compiles silently. Hob uses `*u8`, "a pointer to
raw bytes", for memory whose type isn't known yet (the `.ptr` of what
`alloc` returns, what a copy function takes), and turning it into another
pointer type always takes an `as` that you can see:

```
p: *Point = alloc(size_of(Point)).ptr as *Point;
```

There's no `void` return type either: a function without `->` returns
nothing.

A pointer to a structure reaches its fields directly: `p.x`, no `->` (the
compiler knows `p` is a pointer).

### Structures

```
struct Point {
    x: i64,
    y: i64,
}

fn move_by(p: *Point, dx: i64, dy: i64) {
    p.x += dx;
    p.y += dy;
}

fn main(args: []u8) -> i64 {
    a: Point;                // all zeros
    move_by(&a, 3, 4);
    print_int(a.x);          // 3
    return 0;
}
```

Fields are laid out in order, each aligned to its size, as in C. The size
of the structure is rounded up to its largest field's alignment, so that in
an array, every element's fields stay aligned too. That's predictable, which
the kernel needs (the trap frame, the disk's request header).

A field can be of any type: a number, a pointer (`next: *Node`, even to its
own structure), an array, a slice, another structure. A structure can't
contain itself, directly or through another one: its size would be
infinite. Structures can be declared in any order, and in any file.

Since step 60, a structure is a value, like a number (an array still isn't):

```
fn add(a: Point, b: Point) -> Point {      // a and b are copies
    return Point { x: a.x + b.x, y: a.y + b.y };
}

p: Point = Point { x: 1, y: 2 };    // a literal: fields by name
q: Point = p;                       // a copy: changing q leaves p alone
z: Point = Point { y: 7 };          // a field not given is 0
p = add(p, q);
```

- `=` copies the whole structure, byte for byte (`ld`/`sd`, or a loop for
  a big one);
- a parameter is a copy: the function changes its own, not the caller's.
  (Its address goes in a register; the function copies it into its frame);
- a function can give one structure as its only result: the caller gives
  it a place (its address in `t2`), and the function copies its value
  there;
- `for p: Point in points` copies each element in turn;
- a local structure without `=` starts with zeros; a global one can have a
  value, its fields in order: `origin: Point = { 0, 0 };`;
- `==` doesn't compare them: compare the fields. A function in assembly
  can't take or give one: give it a pointer.

A copy has a cost, proportional to the size: for a big structure, `*Point`
is still the way, and changes the original.

Arrays and slices of structures work like any others:

```
points: [10]Point;              // 10 × 16 bytes, all zeros
some: []Point = points[2..5];   // 3 elements
some[0].x = 7;                  // checked index, then the field
p: *Point = &some[1];           // a pointer to one element
many: []Point = (alloc(100 * size_of(Point)).ptr as *Point)[0..100];
```

`some[i]` is at `some.ptr + i * size_of(Point)`: the compiler multiplies the
index by the element's size (a shift when the size is a power of two).
`q: Point = some[0];` copies the element; `p: *Point = &some[0];` points
to it.

### Enumerations (step 56)

```
enum Color { red, green, blue }                 // 0, 1, 2
enum Size: u8 { small = 1, medium, large = 10 } // 1, 2, 10; kept as a u8

c: Color = Color.green;
if c != Color.red && p.size >= Size.medium { ... }
n: i64 = c as i64;                              // 1
c = 2 as Color;                                 // Color.blue
```

A type of its own, whose values have names, written `Name.value`. Each is
a number: the previous one plus 1, from 0, unless given (`= 10`). It's
kept as an integer type, `i64` unless given. Enumerations compare with
`==`...`>=` (their numbers' order), and convert with `as`; no arithmetic,
no mixing with numbers or with another enumeration.

### Unions (step 62)

```
union Shape {
    circle: i64,                // a radius
    rect: Point,
    empty,                      // no value
}

s: Shape = Shape.rect(Point { x: 3, y: 4 });
match s {
    case .circle(r) { print_int(3 * r * r); }
    case .rect(p) { print_int(p.x * p.y); }
    case .empty { }
}
```

A value that is **one of several variants, and knows which**: a tag (a
`u8`), then the variant's value. `Name.variant(value)` makes one
(`Name.variant` for one without a value); `match` is the only way to read
it: each `case .variant(x)` gets a copy of the value in `x`. Without an
`else`, every variant needs its case. Several variants can share a case
(`case .a, .b`), without taking a value. A union is copied, passed and
returned like a structure; zeros are its first variant, with a zero value.

C's `union` has no tag: reading the wrong member is silently wrong.
Here, the wrong variant can't be read.

### Functions

```
fn divmod(a: i64, b: i64) -> (i64, i64) {
    return a / b, a % b;
}

q: i64, r: i64 = divmod(17, 5);    // q = 3, r = 2
q, r = divmod(20, 6);               // assign existing variables
_: i64, rem: i64 = divmod(9, 4);    // _ throws a value away
```

- Arguments go in registers `a0`...`a7`, results come back in `a0`, `a1`...
  (A slice takes two registers.) It's the RISC-V convention, extended to
  several results.
- **8 registers' worth** of parameters go in `a0`-`a7`, and of results: 8
  numbers, or 4 slices, or a mix. Past that (step 65), the rest go through
  memory, a slot of the caller's frame: the arguments' address in `t1`,
  the results' in `t2`. At most 16 parameters and 16 results. A function in
  assembly (in the kernel) takes and gives 8 registers' worth at most.
- **`return f(x);`** passes on all of a call's results, when `f` gives
  as many as this function, of the same types (step 170): no locals to
  catch them in first.
- A function without `->` returns nothing. One with `-> !` never returns
  (step 66): it ends with a loop or a call to another such function
  (`exit`, an error that stops the compiler), and a call to it ends a
  branch, like a `return`.
- **Results can't be dropped silently.** `read_file(name);` alone would
  throw away the error code without anyone noticing: it's a compile error.
  To drop the results on purpose, say so: `_ = read_file(name);`.

#### Functions as values (step 63)

```
fn add(a: i64, b: i64) -> i64 { return a + b; }

op: fn(i64, i64) -> i64 = add;      // a function's name alone: its address
print_int(op(3, 4));                // 7: called through it

struct Builtin {
    name: []const u8,
    run: fn([]const u8) -> i64,
}
builtins: [_]Builtin = { { "cd", cd }, { "kill", kill_all } };
```

A function type is written `fn(T, ...) -> R` (`-> (R, S)` for several
results, nothing for none; not `-> !`). Any value of that type can be
called: a variable, `ops[i](x)`, `cmd.run(args)`, `pick(c)(a, b)`. It can
be `null`, and compared with `==` and `!=`; calling a `null` one is a
panic.
Functions are values in globals' values too, for tables. A function in
assembly (in the kernel) can't be one.

#### Methods (step 64)

```
fn Point.move_by(p: *Point, dx: i64, dy: i64) {
    p.x += dx;
    p.y += dy;
}

p.move_by(1, 2);                    // Point.move_by(&p, 1, 2)
```

A method is a function named `Type.name`, for a structure, a union or an
enumeration. Its first parameter is the receiver: a `Type` or a `*Type`
(an enumeration: a `Type`). `x.name(a, b)` passes `x`, or its address if
the method takes a pointer; `x` can also be a pointer to a `Type` (a
`?*Type` once checked). A method can't have a field's name. `Type.name` is the method as a
plain function: called, or taken as a value.

#### Generic functions (step 78)

```
fn max[T](a: T, b: T) -> T {
    if a > b {
        return a;
    }
    return b;
}

fn sort[T](xs: []T, less: fn(T, T) -> bool) { ... }

max[i64](x, 7)                      // the types said
max(1.5, y)                         // or found from the arguments: f64
sort(words[..], longer)             // T = []const u8
f: fn(i64, i64) -> i64 = max[i64];  // an instance, as a value
```

A function with type parameters, `[T, U]` (4 at most), after its name.
Each use with types gets its own copy, compiled for them: `max[i64]`,
`max[f64]`, an *instance*. Its body is checked for each: `max` on a
structure is an error there, "(in max[Point], used at ...)". The types
are found from the arguments' types, matched with the parameters' (`[]T`
and a `[]u8`: `T` is `u8`; a number alone: `i64`); a type no argument
tells must be said: `size[u8]()`. Not methods, not in a part of the
kernel.

#### Generic structures (step 81)

```
struct List[T] {
    items: []T,
    count: i64,
}

fn List[T].push(l: *List[T], x: T) { ... }

numbers: List[i64];                 // a type: List and its types
numbers.push(7);                    // List[i64].push
p: Pair[u8, i64] = Pair[u8, i64] { first: 'x', second: 1 };
fn sum[T](l: *List[T]) -> T { ... } // sum(&numbers): T is i64
```

A structure with type parameters. Each set of types written, `List[i64]`,
is a structure of its own (an instance), laid out with `T` standing for
`i64`: its size and its fields' offsets are its own. `List` alone isn't a
type. Its methods, `fn List[T].name`, name as many type parameters as the
structure; each instance of the structure gets its own copy of a method
the first time it's called. A generic function's `T` is found from a
`List[T]` parameter too. Not unions, not in a part of the kernel.

### Statements

```
x = 5;                  // assignment: a statement, not an expression
x += 1;                 // also -= *= /= %= &= |= ^= <<= >>=
if x > 3 { ... } else if x == 3 { ... } else { ... }
while x < 10 { ... }
for i: i64 in 0..n { ... }   // i = 0, 1, ..., n - 1
break;  continue;  return x;
f(x);                   // a call to a function that returns nothing
_ = g(x);               // a call, dropping its results on purpose
```

- **Braces are mandatory.** No `if (c) one_statement;`, so no dangling
  `else`, and no Apple-style `goto fail` bug (an extra line that looked
  conditional but wasn't).
- **Conditions must be `bool`.** Write `if n != 0`, not `if n`.
- **Assignment isn't an expression**, so `if x = 0` can't be written. There's
  no `++` or `--`: use `x += 1`.
- `for i: i64 in a..b`: `b` is computed once, and `i` exists only inside the
  loop. Its type is written too, like any variable's.
- `for x: T in s` (step 57): each element of a slice or an array `s`,
  computed once. `T` is the elements' type, or a pointer to it (`*T`), to
  change them or for elements that can't be copied:
  `for p: *Point in points { p.x += 1; }`.
- A loop can have a name (step 57), for `break` and `continue` to say which
  loop they mean, from inside another one:

  ```
  rows: for y: i64 in 0..h {
      for x: i64 in 0..w {
          if grid[y][x] == '#' {
              break rows;
          }
      }
  }
  ```

#### `try` (step 59)

```
f: *File = try file_open_file(t, path, mode);
n: i64 = n * 10 + try parse_digit(c);
r: *File, w: *File = try file_pipe(t);
```

A function's error is its last result: a signed integer (an error when
negative) or a `[]const u8` (an error when not empty). `try f(...)` gives
the results before it (a lone integer result: itself), or, on an error,
returns it from the function we're in, whose last result must be of the
same type (its other results: zeros). The defers run.
([lesson 59](59-try.md))

#### `defer` (step 58)

```
f: i64 = open(name);
defer _ = close(f);         // when this block ends, however it ends
```

The statement (a simple one, or a block) runs when its block is left: at
its `}`, a `return` (after the values are computed), a `break` or a
`continue` that leaves it. Several run the last one first. It sees the
variables as they are then, but only the names declared before it, and
it can't leave on its own: no `return`, no `break` out of it, no `defer`
inside. ([lesson 58](58-defer.md))

#### `switch` (step 56)

```
switch x {
    case 1, 2 { ... }       // x == 1 or x == 2
    case LIMIT { ... }      // any constant: a number, a character, a
    else { ... }            // constant's name, an enumeration's value
}
```

- `x`: an integer or an enumeration's value, computed once.
- **No fall-through**: one block runs, then the switch is done. A case
  lists several values instead. `break` and `continue` are the loop's.
- Each value in one case only; `else`, if any, last.
- On an enumeration, `case .red` means `case Color.red`, and without
  `else` every value must have its case (a compile error says which one
  is missing). A value with no name and no case stops the program:
  `panic: no case for 9 in this switch, line 7`.
- The compiler picks compares, or a jump table when there are 4 values or
  more, close together ([lesson 56](56-enum-and-switch.md)).

### Operators

From the tightest binding to the loosest:

| Level | Operators |
|-------|-----------|
| postfix | `f(x)` `a[i]` `a[i..j]` `s.field` |
| prefix | `-x` `!b` (not) `~x` (bitwise not) `*p` `&x` |
| conversion | `x as T` |
| multiplication | `*` `/` `%` `<<` `>>` `&` |
| addition | `+` `-` <code>&#124;</code> `^` |
| comparison | `==` `!=` `<` `<=` `>` `>=` |
| and | `&&` |
| or | <code>&#124;&#124;</code> |

This is Go's table. The bitwise operators bind like arithmetic (`&` like
`*`, `|` like `+`), so `x & MASK == 0` means `(x & MASK) == 0`, as it looks.
Comparisons can't be chained: `a < b < c` is an error. `&&` and `||` only
work on `bool`, and stop early (the right side isn't computed if the left
decides). `==` and `!=` compare numbers, booleans and pointers; slices and
structures can't be compared with them (`equal(a, b)` compares the contents
of two slices).

Only five levels of binary operators, where C has ten: the parser gets
shorter, too.

### Built-in functions

| Function | Does |
|----------|------|
| `size_of(T)` | the size of type T in bytes |
| `syscall(n, a, b, c, d)` | a system call: `ecall` with `a7 = n` and `a0`-`a3` = `a`-`d` (returns an `i64`) |
| `csr_read(N)` | a control register (step 70): `csrr`; `N`, its number, a constant 0 to `0xfff` (returns an `i64`) |
| `csr_write(N, v)`, `csr_set(N, bits)`, `csr_clear(N, bits)` | `csrw`, `csrs`, `csrc`. A program can only read the counters (`cycle`, `time`, `instret`: `0xc00`-`0xc02`); the rest are the kernel's |
| `expect(condition)` | in a test, with `hobc -t` only (step 71): if the condition is false, the test fails, with this line |
| `sqrt(x)` | the square root of an `f64` or an `f32`, of the same type (step 84): `fsqrt.d` or `fsqrt.s`, exact |

### Compile errors

An error shows where it is, the line, and a `^` under the column (step
67):

```
t.hob:4:24: error: expected []const u8, found a number
    name: []const u8 = 42;
                       ^
```

An error in the types (a value that doesn't fit, a `?*T` not checked...)
doesn't stop the compiler: it reports the others too, one per line, 20
at most, and writes no program. An error in the grammar (`expected ;`, an
unknown name) stops it there.

### Checks at compile time

`static_assert(condition, "message");` is checked by the compiler (step
69), between the declarations or as a statement. The condition must be a
constant `bool`: numbers, constants, `size_of`, an array's `.len`. False:
an error, `static_assert: message`. True: no code at all.

```
names: [_][]const u8 = { "zero", "one", "two" };
values: [_]i64 = { 0, 1, 2 };
static_assert(names.len == values.len, "a name without its value");
```

### Tests

A file can hold tests (step 71): a text saying what it checks, and a body,
like a function without parameters or results.

```
test "max takes the larger" {
    expect(max(2, 3) == 3);
    expect(max(-5, -9) == -5);
}
```

`hobc NAME.hob` skips them, unchecked. `hobc -t NAME.hob` compiles the
main file's tests into `NAME_test`, which runs them in order and prints
`ok   max takes the larger` or `FAIL max takes the larger: expect, line
8` for each, then `N/M tests passed`; its exit code is 1 if one failed.
`NAME_test text` runs only the tests whose name has `text` in it. What a
test does when it runs is in [`disk/testing.hob`](../disk/testing.hob),
which the tests' program imports.

### Parts of the kernel

`hobc -k NAME.hob` compiles a file of functions for the kernel, without
`main` or a runtime, into `NAME.s` (step 30); a function declared without
a body (`fn page_alloc() -> i64;`) is one of the kernel's. It writes
`NAME.inc` too (step 69): the size of each structure the file declares
(`.equ Cache.SIZE, 71728`) and its fields' offsets (`.equ Cache.hits,
71704`), for the assembly to `.include`.

### Running a program

The compiler adds a small start-up routine. It turns the arguments string
the kernel gives into a `[]u8`, calls `main(args)`, and exits with what
`main` returns. (`fn main() -> i64`, without arguments, works too.) Runtime errors (an index or a slice out of bounds, a
division by zero, a null pointer) print the error and the line number, then
the calls that led there (step 68: each function, its file and line, 20 at
most), and exit with code 255:

```
panic: index 12 out of bounds (length 10), line 27
  at last, t.hob:27
  at main, t.hob:40
```

For that, the compiler adds a table at the end of the program: 8 bytes per
call.

### The standard library

`std` is written in the language, on top of `syscall`:

```
fn print(text: []const u8) {
    _ = syscall(SYS_WRITE, text.ptr as i64, text.len, 0, 0);
}
```

It's [`disk/std.hob`](../disk/std.hob):

| Function | Does |
|----------|------|
| `print(s: []const u8)` | write text |
| `print_int(n: i64)` | write a number |
| `format_int(to: []u8, n: i64) -> i64` | write a number's digits into `to`: how many |
| `print_char(c: u8)` | write a character |
| `getc() -> i64` | read a key (-1: Ctrl-C) |
| `getc_timeout(ms: i64) -> i64` | the same, waiting `ms` at most (-2: no key) |
| `read_file(name: []const u8) -> ([]u8, i64)` | read a whole file: contents, error |
| `write_file(name: []const u8, data: []const u8) -> i64` | write a file: error |
| `alloc(n: i64) -> []u8` | n bytes of memory (zeroed) |
| `try_alloc(n: i64) -> []u8` | the same, but no bytes when out of memory, instead of stopping |
| `free(bytes: []const u8)` | give back what `alloc` gave: the next `alloc` can use it (step 133) |
| `resize(bytes: []u8, n: i64) -> []u8` | the same bytes, n long: in place if there's room, else moved (step 133) |
| `heap_used() -> i64`, `heap_size() -> i64` | the bytes alloc gave and not given back; the heap's bytes |
| `split_word(s: []const u8) -> ([]const u8, []const u8)` | the first word of `s`, and the rest |
| `equal(a: []const u8, b: []const u8) -> bool` | compare two slices |
| `copy(to: []u8, from: []const u8)` | copy bytes (`to` must be long enough: it's checked) |
| `exit(code: i64)` | stop the program |
| `uptime() -> i64`, `sleep(ms: i64)` | the time since boot, a pause (milliseconds) |
| `poll(fds: []i64, ms: i64) -> i64` | wait until one of the descriptors can be read without waiting, `ms` at most (-1: for ever): a bit for each that can (step 85) |
| `shutdown(fd: i64) -> i64` | a TCP connection: we have nothing more to send (FIN), but still read (step 86) |
| `fork() -> i64` | a copy of this program, running: 0 in the copy (the child), its PID here, for `wait` (step 87) |

`math.hob` (`import "math"`, step 72) is for floats:

| Function | Does |
|----------|------|
| `print_float(x: f64, decimals: i64)` | write a float: `3.1416`, `nan`, `inf`, `1.50e20` |
| `format_float(to: []u8, x: f64, decimals: i64) -> i64` | the same into `to`: how many bytes |
| `floor(x: f64) -> f64`, `abs(x: f64) -> f64` | (`sqrt(x)` is built in since step 84: `fsqrt.d`, exact; for an f32 too) |
| `is_nan(x: f64) -> bool` | is it NaN? |
| `PI`, `E` | constants |

`order.hob` (`import "order"`, step 80) sorts anything, with generics:

| Function | Does |
|----------|------|
| `order.sort[T](xs: []T, before: fn(T, T) -> bool)` | put `xs` in order: `before(a, b)` says if `a` comes first. A merge sort, stable (what's neither before nor after keeps its order) |
| `order.is_sorted[T](xs: []T, before: fn(T, T) -> bool) -> bool` | is `xs` in that order? |

`Map[K, V]`, in std (step 185), finds a value from a key: a hash table.

| Method | Does |
|----------|------|
| `m.init(hash: fn(K) -> i64, same: fn(K, K) -> bool)` | empty, keys hashed and compared with these: `hash_text` and `same_text`, `hash_int` and `same_int`, or the program's own |
| `m.put(key: K, value: V)` | key's value is value now |
| `m.get(key: K) -> (V, bool)` | its value and true, or a zero and false |
| `m.has(key: K) -> bool`, `m.remove(key: K) -> bool` | is it there? Gone (false: it wasn't there) |
| `m.next(at: i64) -> i64` | the first used slot from `at` on, or -1: `m.keys[i]`, `m.values[i]` |
| `m.free()` | its memory given back; `m.count`: how many keys |
| `text_copy(text: []const u8) -> []u8` | a copy that stays: a map keeps a text key's slice, not a copy |

`Format`, in std (step 186), fills a template's holes in order, after
what a Builder has: `f: Format = b.format("Ln {}, Col {}");`. A hole:
`{}`, `{5}` (right-aligned in 5), `{-5}` (left), `{05}` (zeros in front),
`{x}` (hexadecimal), `{08x}`. `{{` and `}}` are `{` and `}`.

| Method | Does |
|----------|------|
| `f.int(n: i64)`, `f.str(text: []const u8)`, `f.char(c: u8)` | the value in the next hole, then the template up to the hole after |
| `f.done() -> bool` | every hole filled, every value had one, every hole readable |

`List[T]`, in std (step 187), is a list that grows: `l: List[i64];` is
empty, with no memory yet. An index out of the list is a panic, as in a
slice.

| Method | Does |
|----------|------|
| `l.push(x: T)`, `l.append(xs: []const T)` | at the end; the room doubles when it's full |
| `l.pop() -> T` | the last one, taken off |
| `l.get(i: i64) -> T`, `l.set(i: i64, x: T)` | the item at i |
| `l.insert(i: i64, x: T)`, `l.remove(i: i64) -> T` | at i, the ones after it moved |
| `l.all() -> []T` | the items, as a slice (until the next push); `l.count`: how many |
| `l.clear()`, `l.free()` | empty, its room kept; empty, its memory given back |

An enumeration's values by name (step 188): `name_of(x)`, a built-in, is
the name of x's value, a `[]const u8` (`""` if it's none of them);
`values_of(T)`, a built-in too, is all of T's values, a `[]const T`, in
the order they're written; `value_named[T](name: []const u8) -> (T, bool)`,
in std, is the value with that name, and true.

Until step 133, `alloc` only ever grew the heap (with `sbrk`), and memory
was never given back. That's how many compilers manage memory: they run
for a moment, then exit, and the kernel takes everything back. A program
that runs for hours (desk, a window) can now `free` what it no longer
needs: [docs/133-free.md](133-free.md).

## Later

Once the compiler compiles itself, in roughly this order:

- **Namespaces** (done: step 76; see
  [docs/76-namespaces.md](76-namespaces.md)): `import "io";` then
  `io.print(...)`. Each file has its own names; a plain name that several
  other files have is an error. A file sees every file's names, not only
  those it imports. Step 82 added private names (`_helper`) and `import
  ... as` (see [docs/82-private-names.md](82-private-names.md)).
- **Floating point** (done: step 72, `f64`; see
  [docs/72-floats.md](72-floats.md)). How it went, against the plan:
  - **The kernel** turns the floating-point unit on (the `FS` field of
    `sstatus`) and saves `f0`-`f31` and `fcsr` for each process (264
    bytes), when it switches programs. Saving only a "dirty" unit is left
    as an exercise.
  - **The compiler** kept an `f64` in an integer register, as its bits,
    and used the floating-point registers only to compute. Since step 84
    a float variable lives in `fs1`-`fs11`, and the operations take their
    operands from there and keep intermediate results in `ft2`-`ft5`
    ([docs/84-float-registers.md](84-float-registers.md)).
  - **Printing** is simple and slightly inexact (`math.hob`); literals are
    read exactly, with big integers.
  - **Division by zero** follows IEEE 754, as the processor does:
    infinity, or NaN.
  - `f32` came in step 77 ([docs/77-f32.md](77-f32.md)).
- **Generics** (done: step 78, generic functions; see
  [docs/78-generics.md](78-generics.md)): one copy per set of types, the
  types found from the arguments; and step 81, generic structures, see
  [docs/81-generic-structures.md](81-generic-structures.md).
- For the kernel: a way to read and write control registers (done: step
  70, `csr_read`...), and to write trap entry code (the handler is Hob
  since step 70; the entry itself stays assembly: see
  [docs/70-control-registers.md](70-control-registers.md)).
- In the OS rather than the language: **stacks that grow** (done: step
  73; see [docs/73-stacks-that-grow.md](73-stacks-that-grow.md)). A
  program's stack was 256 KiB since step 18 (16 KiB before), all of it
  mapped when the program started, and running out was a page fault, with
  no clear message. Now the kernel maps its pages when they're touched, up
  to 8 MiB, and stops the program with "stack overflow" past that. A
  function's variables can take 1 MiB (12 KiB before).

## Decided

- **File names and the kernel.** The kernel's `read_file` and `write_file`
  take a name as an address and a length, like a `[]u8`, so the library
  passes `name.ptr` and `name.len` straight through. (They used to take
  zero-terminated names, the C way; the assembly programs were updated.)

## How the compiler will work

Steps 10 to 15 build the compiler in stages, each one tested before the
next:

1. **The lexer** cuts the source text into **tokens**: `fn`, `main`, `(`,
   `args`, `:`, `[`, `]`, `u8`... Numbers become values, names become
   symbols.
2. **Expressions**: the parser reads `a + b * 2` with the right precedence,
   and generates the machine instructions that compute it.
3. **Statements and functions**: variables, `if`, `while`, `for`, calls,
   `return`.
4. **Types**: integer sizes, checking that types match, pointers.
5. **Arrays, slices and strings**, and the small standard library,
   written in Hob.
6. **Structures**: fields, their layout, pointers to them.

To stay small, the compiler generates machine code **while it reads**,
without first building a full tree of the program in memory. Small-C (a C
compiler from 1980) and Turbo Pascal worked like this, on machines with less
memory than one hobby_os program gets. The price is that it can't optimize
much, which doesn't matter for us.

It does read the source **twice**, though:

1. **The declarations.** A quick first pass records every function's
   parameters and results, every structure, constant and global, and skips
   the bodies of the functions (counting `{` and `}`).
2. **The code.** The real pass compiles everything, already knowing every
   declaration.

Without the first pass, `x: i64 = f(3);` couldn't be compiled when `f` comes
later in the file: does `f` return an `i64` or a slice? Should `3` be a `u8`?
C solves this with prototypes, declarations you write by hand before any
call. Hob's compiler finds them itself: the lexer is fast, and reading the
source again costs a fraction of a second.
