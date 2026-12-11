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
| Strings end with a zero byte (slow `strlen`, `strcpy` overflows) | Strings are slices of bytes, `[]u8` | core |
| `x & MASK == 0` means `x & (MASK == 0)` | Bitwise operators bind tighter than comparisons | core |
| Declarations like `void (*signal(int, void (*)(int)))(int)` | `name: type`, always written; functions start with `fn` | core |
| Undefined behavior (signed overflow...) | Everything is defined; there's no optimizer to exploit it anyway | core |
| Integer types of unclear size, implicit conversions, `017` is octal | `i8`...`u64`, no implicit conversions, no octal | core |
| `#include` pastes text, macros leak everywhere | `import` compiles another file; no preprocessor | core (simple) |
| `switch` falls through, `if (x = 0)` | Assignment is a statement; `switch` without fall-through | core / later |
| Cleanup with `goto fail` | `defer` | later |
| Errors via `errno` or "return -1 and hope" | Multiple return values | core |
| Null pointers anywhere | Pointers that can't be null, as a separate type | later |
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

fn add(a: i64, b: i64) -> i64 {  // a function
    return a + b;
}
```

- **Order:** types and constants must be declared before they're used.
  Functions can be called before they're defined (the compiler patches the
  calls once it knows the address).
- **Names** are global across all files for now. Namespaces (`io.print`)
  come later.
- Comments start with `//` and go to the end of the line. There are no
  `/* */` comments.
- Statements end with `;`.

### Types

| Type | What it is |
|------|------------|
| `i8` `i16` `i32` `i64` | signed integers of 8, 16, 32, 64 bits |
| `u8` `u16` `u32` `u64` | unsigned integers |
| `bool` | `true` or `false` |
| `*T` | pointer to a `T` (can be `null`) |
| `[N]T` | array of N elements of type T (N is a constant) |
| `[]T` | slice: pointer + length, 16 bytes |
| `struct Name` | a structure, written just `Name` |

**No floating point in the core.** Nothing we'll write first (the compiler,
the editor, the file system) needs fractions, and floats would roughly
double the work in the compiler. The kernel isn't ready for them either: it
doesn't save the floating-point registers when it switches programs. They
can come later (see [Later](#later)). Until then, fractions can be integers
scaled by a fixed factor: `12.5` stored as `12500` thousandths, the way
DOS-era 3D games did it.

### Integers

- **Computation is done on 64 bits**, then cut to the type's size: a `u8`
  that goes past 255 wraps around to 0. Signed overflow wraps too. Nothing is
  undefined.
- **No implicit conversions.** Both sides of `+` or `==` must have the same
  type. To convert, write `x as u8` (cut to 8 bits) or `c as i64` (extend).
- **Number literals take the type they're used as**: in `b: u8 = 65;`,
  `65` is a `u8`. If it doesn't fit (`b: u8 = 300;`), it's a compile
  error. With nothing to say otherwise (`print_int(2 * 3)` takes an `i64`
  anyway, but `2 * 3 == 6` alone says nothing), a number is an `i64`.
- **Literals:** `42`, `0x2a` (hex), `0b101010` (binary), `1_000_000` (the
  `_` is ignored). Characters: `'a'`, with escapes `'\n'` `'\t'` `'\r'`
  `'\0'` `'\\'` `'\''` `'\x41'`. No octal.
- **Shifts** use the low 6 bits of the amount, as the processor does.
  `>>` on a signed type copies the sign bit; on an unsigned one it brings in
  zeros.
- **Division by zero stops the program** with a message. The processor
  wouldn't (it returns -1), but a silent wrong answer is worse.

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
  slice, or a pointer. Either bound can be left out.
- **Every index is checked.** `s[i]` with `i` outside `0 .. s.len - 1` stops
  the program with a message giving the line number. The check costs one
  instruction: compared as unsigned numbers, a negative `i` looks huge, so
  `bgeu i, len, fail` catches both cases.
- A string literal like `"hi\n"` is a `[]u8`.

### Pointers

```
x: i64 = 5;
p: *i64 = &x;         // address of x
*p = 6;               // x is now 6
q: *i64 = p + 1;      // the next i64 in memory (8 bytes further)
if p != null { ... }
```

Pointers are the **raw, unchecked** tool: arithmetic, conversion to and from
integers (`p as u64`), conversion between pointer types (`p as *u8`). Slices
are the safe tool, and the one to use for buffers. The kernel's code needs
pointers (device registers are at fixed addresses); most programs shouldn't.

**There's no `void *`.** In C, a `void *` turns into any other pointer type
without a word, so a mistake compiles silently. Hob uses `*u8`, "a pointer to
raw bytes", for memory whose type isn't known yet (what `alloc` returns, what
a copy function takes), and turning it into another pointer type always takes
an `as` that you can see:

```
p: *Point = alloc(size_of(Point)) as *Point;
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
the kernel needs (the trap frame, the disk's request header). In the core,
structures are passed around by pointer; copying a whole structure with `=`
comes later.

Arrays and slices of structures work like any others:

```
points: [10]Point;              // 10 × 16 bytes, all zeros
some: []Point = points[2..5];   // 3 elements
some[0].x = 7;                  // checked index, then the field
p: *Point = &some[1];           // a pointer to one element
many: []Point = (alloc(100 * size_of(Point)) as *Point)[0..100];
```

`some[i]` is at `some.ptr + i * size_of(Point)`: the compiler multiplies the
index by the element's size (a shift when the size is a power of two).
Because copying a structure comes later, the core doesn't allow
`q: Point = some[0];`: use `&some[0]` or the fields.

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
- A function without `->` returns nothing.

### Statements

```
x = 5;                  // assignment: a statement, not an expression
x += 1;                 // also -= *= /= %= &= |= ^= <<= >>=
if x > 3 { ... } else if x == 3 { ... } else { ... }
while x < 10 { ... }
for i: i64 in 0..n { ... }   // i = 0, 1, ..., n - 1
break;  continue;  return x;
f(x);                   // a call, ignoring its result
```

- **Braces are mandatory.** No `if (c) one_statement;`, so no dangling
  `else`, and no Apple-style `goto fail` bug (an extra line that looked
  conditional but wasn't).
- **Conditions must be `bool`.** Write `if n != 0`, not `if n`.
- **Assignment isn't an expression**, so `if x = 0` can't be written. There's
  no `++` or `--`: use `x += 1`.
- `for i: i64 in a..b`: `b` is computed once, and `i` exists only inside the
  loop. Its type is written too, like any variable's.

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
decides).

Only five levels of binary operators, where C has ten: the parser gets
shorter, too.

### Built-in functions

| Function | Does |
|----------|------|
| `size_of(T)` | the size of type T in bytes |
| `syscall(n, a, b, c)` | a system call: `ecall` with `a7 = n` (returns an `i64`) |

### Running a program

The compiler adds a small start-up routine. It turns the arguments string
the kernel gives into a `[]u8`, calls `main(args)`, and exits with what
`main` returns. Runtime errors (an index out of bounds, a division by zero)
print the error and the line number, and exit with code 255:

```
panic: index 12 out of bounds (length 10), line 27
```

### The standard library

`std` is written in the language, on top of `syscall`:

```
fn print(s: []u8) {
    syscall(1, s.ptr as i64, s.len, 0);
}
```

In the core:

| Function | Does |
|----------|------|
| `print(s: []u8)` | write text |
| `print_int(n: i64)` | write a number |
| `getc() -> i64` | read a key |
| `read_file(name: []u8) -> ([]u8, i64)` | read a whole file: contents, error |
| `write_file(name: []u8, data: []u8) -> i64` | write a file: error |
| `alloc(n: i64) -> *u8` | n bytes of memory (zeroed, never freed) |
| `equal(a: []u8, b: []u8) -> bool` | compare two slices |
| `exit(code: i64)` | stop the program |

`alloc` only ever grows the heap (with `sbrk`), and memory is never given
back. That sounds crude, but it's how many compilers manage memory: they run
for a moment, then exit, and the kernel takes everything back.

## Later

Once the compiler compiles itself, in roughly this order:

- **`switch`** without fall-through: `case 'a', 'b': { ... }`.
- **Constant expressions**: `const HALF: i64 = BUF_SIZE / 2;` (the core only
  takes a number).
- **Copying structures** with `=`, and structure values written in place.
- **Function pointers**, for tables like the shell's commands.
- **Enumerations**, and **tagged unions** (a value that is one of several
  kinds, and knows which).
- **`defer`** for cleanup.
- **Non-null pointers**: `*T` can't be null, and `?*T` can, with a check
  required before use.
- **Namespaces**: `import "io";` then `io.print(...)`.
- **Floating point**: `f32` and `f64`, literals like `3.14`, and `as` to
  convert to and from integers (never implicitly). What it takes:
  - **The kernel** turns the floating-point unit on (the `FS` field of
    `sstatus`) and saves `f0`-`f31` and `fcsr` for each process (264 bytes).
    `FS` says whether a program changed those registers since they were last
    saved ("dirty"), so only programs that really use floats cost anything.
    Programs get assembled for the F and D extensions.
  - **The compiler** gets a second set of registers to manage, their own
    instructions (`fld`, `fadd.d`, `fcvt`...), and arguments in
    `fa0`-`fa7`.
  - **Reading and printing** floats exactly is famously hard: most decimals
    have no exact binary form, and printing `0.1` as `0.1` takes algorithms
    like Ryū (2018). A simple, slightly inexact version will do at first.
  - **A choice to make:** dividing an integer by zero stops the program,
    but IEEE 754, the standard the processor follows, says `1.0 / 0.0` is
    infinity and `0.0 / 0.0` is NaN ("not a number", not even equal to
    itself). Following the standard, as the processor does, is the likely
    answer.
- For the kernel: a way to read and write control registers, and to write
  trap entry code.

## Decided

- **File names and the kernel.** The kernel's `read_file` and `write_file`
  take a name as an address and a length, like a `[]u8`, so the library
  passes `name.ptr` and `name.len` straight through. (They used to take
  zero-terminated names, the C way; the assembly programs were updated.)

## How the compiler will work

Steps 10 to 13 build the compiler in stages, each one tested before the
next:

1. **The lexer** cuts the source text into **tokens**: `fn`, `main`, `(`,
   `args`, `:`, `[`, `]`, `u8`... Numbers become values, names become
   symbols.
2. **Expressions**: the parser reads `a + b * 2` with the right precedence,
   and generates the machine instructions that compute it.
3. **Statements and functions**: variables, `if`, `while`, `for`, calls,
   `return`.
4. **Types**: structures, slices, pointers, checking that types match.

To stay small, the compiler works in **one pass**: it generates machine code
while it reads, without first building a full tree of the program in memory.
Small-C (a C compiler from 1980) and Turbo Pascal worked like this, on
machines with less memory than one hobby_os program gets. The price is that it can't optimize
much, which doesn't matter for us.
