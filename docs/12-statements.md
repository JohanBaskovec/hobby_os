# Step 12: Statements and functions

**Goal:** Hob programs become real programs: functions that call each other
with parameters and results, local and global variables, constants, `if`,
`while`, `for`, `break`, `continue`, and system calls.

**Code:**
[`user/hobc.s`](../user/hobc.s) (the compiler's main part),
[`user/hob/decl.s`](../user/hob/decl.s) (pass 1: the declarations),
[`user/hob/stmt.s`](../user/hob/stmt.s) (pass 2: functions and statements),
[`user/hob/expr.s`](../user/hob/expr.s) (expressions, now with names and
calls),
[`user/hob/symbols.s`](../user/hob/symbols.s) and
[`user/hob/symbols.inc`](../user/hob/symbols.inc) (the tables of names),
[`user/hob/runtime.s`](../user/hob/runtime.s) (now with `print_int` and
`print_char`),
[`disk/primes.hob`](../disk/primes.hob) and
[`disk/guess.hob`](../disk/guess.hob) (two programs)

> **Since step 19**, the compiler is written only in Hob. The assembly
> compiler this lesson describes was translated into Hob, function for
> function and with the same names, in steps 17 and 18
> ([`user/hob/`](../user/hob)), then removed. Its files are in this step's
> commit (see the README), and until step 18: for example
> `git show 1e6140a:user/hob/expr.s`.

## What you'll see

```
hobby> hobc primes.hob
hobc: wrote primes (952 bytes)
hobby> primes
2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67 71 73 79 83 89 97 101 103 107 109 113 127 131 137 139 149 151 157 163 167 173 179 181 191 193 197 199
[exited with code 46]
hobby> hobc guess.hob
hobc: wrote guess (2040 bytes)
hobby> guess
? 50
lower
? 25
higher
? 37
yes! 3
[exited with code 3]
```

[`primes.hob`](../disk/primes.hob) is:

```
const LIMIT: i64 = 200;

found: i64 = 0;             // how many, so far (a global variable)

// Is n prime? Try every divisor d with d * d <= n.
fn is_prime(n: i64) -> bool {
    if n < 2 {
        return false;
    }
    d: i64 = 2;
    while d * d <= n {
        if n % d == 0 {
            return false;
        }
        d += 1;
    }
    return true;
}

fn main() -> i64 {
    for n: i64 in 0..LIMIT {
        if is_prime(n) {
            print_int(n);
            print_char(' ');
            found += 1;
        }
    }
    print_char('\n');
    return found;
}
```

Everything in it compiles now:

| What | Example |
|------|---------|
| functions, with up to 8 parameters and 8 results | `fn divmod(a: i64, b: i64) -> (i64, i64)` |
| calls, in any order in the file | `is_prime(n)`, `q: i64, r: i64 = divmod(17, 5);` |
| local variables, in blocks | `d: i64 = 2;` (`d: i64;` is 0) |
| global variables, with a constant initial value | `found: i64 = 0;` |
| constants | `const LIMIT: i64 = 200;` |
| assignments | `x = e;` `x += e;` (and `-= *= /= %= &= \|= ^= <<= >>=`) `q, r = divmod(a, b);` |
| `if`, `else if`, `else` | |
| `while`, `for i: i64 in a..b` | |
| `break`, `continue`, `return` | `return;` `return x;` `return q, r;` |
| system calls | `c: i64 = syscall(2, 0, 0, 0);` (getc) |
| printing, for now | `print_int(n)`, `print_char(c)` |

Two types are accepted: `i64` and `bool`. They aren't checked yet (`if 5`
compiles): checking types, `u8`, slices, strings, structures and pointers
are step 13. Until there are strings, `guess.hob` prints its messages one
character at a time.

## Two passes

In step 11 the compiler read the source once, and wrote code as it read.
Now a function can call one defined further down the file:

```
fn main() -> i64 {
    return twice(21);       // twice isn't known yet...
}
fn twice(x: i64) -> i64 {   // ...it's here
    return x * 2;
}
```

When the compiler reaches `twice(21)`, it must know that `twice` is a
function, that it takes one parameter, and that it returns one value. C
solves this by making *you* declare it first (prototypes, header files).
Hob reads the file **twice**:

1. **Pass 1** ([`decl.s`](../user/hob/decl.s)) reads only the
   declarations: each function's name, how many parameters and results it
   has; each constant's value; each global's initial value. A function's
   body is skipped: the pass counts `{` and `}` until they balance.
2. **Pass 2** ([`stmt.s`](../user/hob/stmt.s)) goes back to the start
   (`lex_rewind`) and compiles every body. Every name declared anywhere at
   the top level is now known.

Reading the file twice costs almost nothing: lexing is the fast part.

### The tables of names

Both passes put what they learn into tables
([`symbols.s`](../user/hob/symbols.s)):

- **Globals** (functions, constants, global variables, and the built-ins
  `print_int`, `print_char`, `syscall`): one 64-byte entry each, with the
  name (a pointer into the source and a length), what it is, and a value:
  where a function's code starts, a constant's value, where a global
  variable is.
- **Locals** (parameters and variables): an entry with the name and the
  variable's place in the stack frame. They exist only while their
  function is being compiled, and only inside their block: when a block
  ends, `scope_leave` forgets the variables declared in it.

Looking up a name is a loop over the table, comparing names: fast enough
for a few hundred names. Big compilers use hash tables.

**No shadowing.** Hob doesn't let a name hide another one, so declaring a
local checks that its name doesn't mean anything yet, local *or* global:

```
count: i64 = 0;
fn f() {
    count: i64 = 5;     // error: this name is already used
}
```

Two sibling blocks can still both have an `x`: the first one is forgotten
when its block ends.

## The program's layout

```
0x40000000   [ runtime ]           jal ra, main; exit; panics; print_int...
             [ globals ]           8 bytes each, their initial values
             [ functions' code ]   in the order of the source
```

Pass 1 knows how many globals there are before any code is written, so each
global's address is fixed early. Their initial values are written straight
into the program file: a global costs nothing when the program starts.
That's why a global's value must be a constant (`g: i64 = 1 + 2;` is an
error): there's no code running to compute it.

## The stack frame

Each call to a function needs its own place for its variables: `fib(n)`
calls `fib(n - 1)`, and both have an `n`. That place is the **stack frame**,
on the stack, made when the function starts and dropped when it returns.

The compiler emits this **prologue** at the start of each function:

```
addi sp, sp, -16
sd   ra, 8(sp)          save the return address: our own calls will change ra
sd   s0, 0(sp)          save the caller's s0
addi s0, sp, 0          s0 = our frame
addi sp, sp, -32        room for the locals (here, 32 bytes)
sd   a0, -8(s0)         the parameters arrive in a0, a1...: store them
sd   a1, -16(s0)          as the first locals
```

Then the frame looks like this (higher addresses up):

```
           |  the caller's frame      |
           |  saved ra                |  s0 + 8
  s0 ----> |  saved s0 (the caller's) |  s0 + 0
           |  parameter a             |  s0 - 8
           |  parameter b             |  s0 - 16
           |  local d                 |  s0 - 24
           |  ...                     |
  sp ----> |  values pushed while computing expressions
```

`s0` is the **frame pointer**. While the function runs, `sp` moves (every
binary operator pushes and pops), but `s0` doesn't, so every variable has
a fixed address: `ld a0, -24(s0)` reads `d`, wherever `sp` is.

Each `return` runs the **epilogue**, which undoes the prologue:

```
addi sp, s0, 0          drop the locals, and anything still pushed
ld   ra, 8(sp)
ld   s0, 0(sp)          the caller's frame pointer, back
addi sp, sp, 16
jalr zero, 0(ra)        return to the caller
```

### The frame's size, patched at the end

When the prologue is written, the compiler hasn't read the function's
variables yet, so it doesn't know the frame's size. It writes `addi sp, sp,
0`, remembers where, and when the function's `}` is reached, patches in the
real size (`patch_imm_i`), like the forward jumps of step 11.

Variables in different blocks can share a slot: when a block ends, its
slots become free for the next one. `frame_max` keeps the most ever used
at once. The size is rounded up to 16, because the RISC-V convention keeps
`sp` a multiple of 16.

For now a frame holds at most 2040 bytes of locals (255 variables): the
offset in `ld a0, -24(s0)` is 12 bits, so -2048 at most.

## Reading and writing variables

A **local** is at a fixed offset from `s0`:

```
ld   a0, -24(s0)        a0 = d
sd   a0, -24(s0)        d = a0
```

A **constant** isn't stored anywhere: its value goes into the code, with
the same `li` as a number.

A **global** is in the program's data, at a known distance from the
instruction that reads it. RISC-V has an instruction for exactly that:
`auipc` ("add upper immediate to pc") adds a number times 4096 to its own
address. With the `ld` after it, it reaches anything within ±2 GiB:

```
auipc t1, hi            t1 = this instruction's address + hi * 4096
ld    a0, lo(t1)        a0 = the 8 bytes at t1 + lo
```

The compiler splits the distance into `hi * 4096 + lo`. `lo` is the 12-bit
offset of `ld`, and it's *signed*: -2048 to 2047. So `hi` is rounded to the
nearest multiple, not cut:

```
distance = -5000
hi = (distance + 2048) >> 12  = -2952 >> 12 = -1      (arithmetic shift)
lo = distance - hi * 4096     = -5000 + 4096 = -904
```

This is exactly what the assembler does for `la` and `lla`, which we've
used since step 1. Like the runtime, the program works at any address.

## Calls

The RISC-V convention: arguments in `a0` to `a7`, results in `a0`, `a1`...
For `f(x, y + 1)`:

```
ld   a0, -8(s0)         x
addi sp, sp, -8         push it
sd   a0, 0(sp)
<y + 1>                 a0 = y + 1
addi sp, sp, -8         push it
sd   a0, 0(sp)
ld   a0, 8(sp)          a0 = x        (the first pushed is the deepest)
ld   a1, 0(sp)          a1 = y + 1
addi sp, sp, 16
jal  ra, f
```

Why not compute `x` straight into `a0`? Because computing `y + 1` uses
`a0` too, and an argument can itself be a call (`f(g(1), g(2))`) that
overwrites every `a` register. The stack keeps them safe until the call.

It's also why calls inside expressions just work: `1 + f(2)` pushes the 1
before the call, and the callee gives `sp` back exactly as it found it.
Everything the compiler's code keeps across a call is on the stack, or in
`s0`, which the callee saves.

### Calling a function that isn't compiled yet

`main` is usually above the functions it calls, so when `jal ra, f` is
written, `f`'s position isn't known. The `jal` is written with offset 0,
and its position goes in a list. When every function is compiled,
`resolve_calls` patches each one. The runtime's first instruction, `jal ra,
main`, is patched the same way.

`print_int` and `print_char` are routines of the runtime, at a known
position, so they're called like any other function. They're temporary:
once Hob has strings and slices (step 13), they'll be written in Hob.

### Several results

```
fn divmod(a: i64, b: i64) -> (i64, i64) {
    return a / b, a % b;
}
...
q: i64, r: i64 = divmod(17, 5);
```

`return a / b, a % b;` computes and pushes each value, then loads them into
`a0`, `a1`, like a call's arguments. The caller finds them there, and
stores `a0` in `q`, `a1` in `r`. `_` throws a value away:
`_: i64, r: i64 = divmod(9, 4);`.

**Results can't be dropped silently:** `divmod(1, 2);` alone is an error,
`_ = divmod(1, 2);` says it's on purpose. This will matter for functions
that return error codes.

### `syscall`

```
c: i64 = syscall(2, 0, 0, 0);       // getc: a key
```

`syscall` isn't a call: the compiler puts the system call inline. The
arguments are pushed and loaded into `a0`-`a3`, then moved to where the
kernel expects them:

```
addi a7, a0, 0          the system call's number
addi a0, a1, 0          its arguments
addi a1, a2, 0
addi a2, a3, 0
ecall
```

## Statements

### `if`, and long jumps

```
if c { A } else { B }

    <c>                       a0 = 0 or 1
    bne  a0, zero, +8         true: skip the next instruction
    jal  zero, else           false: jump to the else part
    <A>
    jal  zero, end
else:
    <B>
end:
```

In step 11, the jumps were branches (`beq`, `bne`), which reach 4 KiB. A
function's body can be longer than that, so a condition now jumps with a
branch over a `jal`, which reaches 1 MiB. (It was one of step 11's
exercises.) `else if` is an `if` inside the `else` part.

### `while`

```
while c { A }

start:
    <c>
    bne  a0, zero, +8
    jal  zero, end
    <A>
    jal  zero, start          back to the test
end:
```

### `for`

```
for i: i64 in a..b { A }

    <a>;  sd a0, i            i is a new variable...
    <b>;  sd a0, end          ...and so is end, hidden: b is computed once
top:
    ld   a0, i
    ld   t0, end
    slt  a0, a0, t0           i < end ?
    bne  a0, zero, +8
    jal  zero, exit
    <A>
next:
    ld a0, i; addi a0, a0, 1; sd a0, i
    jal  zero, top
exit:
```

`i` and the hidden `end` exist only inside the loop.

### `break` and `continue`

`break` jumps to the loop's end, `continue` to where the next turn starts
(the test for `while`, `next` for `for`). When the compiler meets them, it
doesn't know those positions yet. Like calls, the `jal` is written with
offset 0 and remembered in a list; when the loop ends, `loop_leave`
patches the jumps added since the loop started. A loop inside a loop
patches its own jumps first, so each `break` leaves the innermost loop.

### Statements that start with a name

`x: i64 = 1;`, `x = 1;`, `x += 1;`, `q, r = f();` and `f(x);` all start
with a name. The compiler tells them apart by the token *after* the name
(`:`, `=`, `+=`, `,` or `(`). That needs **lookahead**: `lex_peek` reads the
next token and keeps it, and the following `lex_next` hands it over
instead of reading again.

### Falling off the end

```
fn sign(x: i64) -> i64 {
    if x > 0 { return 1; }
    if x < 0 { return -1; }
}                               // sign(0) gets here
```

A function with results that reaches its `}` has nothing to return. Real
compilers analyze every path to make this an error. Ours does what's
simple and safe: the end of such a function is a panic.

```
panic: the function ended without a return, line 4
[exited with code 255]
```

## Checking the compiler

- The 62 expressions of step 11, again.
- Programs comparing their output with what's expected: recursion (`fib`,
  and a sum 300 calls deep), nested loops with `break` and `continue`,
  empty and negative ranges, `else if` chains, every `op=`, several results into
  locals and globals, `_`, 8 parameters and 8 results, uninitialized
  locals (0), sibling blocks with the same variable name, `syscall`.
- A 41 KB program: `if` and `while` bodies longer than 4 KiB, and a global
  read from every distance up to 41 KB (every case of the `hi`/`lo`
  rounding).
- 32 errors, each at the right line and column: shadowing, a duplicate
  parameter, using a variable in its own declaration, dropped results,
  wrong argument counts, `break` outside a loop, wrong `return`s, assigning
  a constant or a function, a missing `main`, a duplicate function, 9
  parameters, a function with no result used as a value...

## Try it

```bash
make run
```

- `hobc primes.hob`, `primes`. Then `edit primes.hob`: change `LIMIT`.
- `hobc guess.hob`, `guess`. Ctrl-C quits.
- Write `fib.hob`, recursive: `fib(n - 1) + fib(n - 2)`. How deep can it
  go? (The stack is 16 KiB; each call uses at least 32 bytes.)
- Errors: call a function with too few arguments; declare a local with the
  same name as a global; `break;` outside a loop; drop a result.
- After quitting: `make disasm PROG=primes`, and find `is_prime`'s prologue
  (`addi sp,sp,-16`) and the `auipc` that reads `found`.

### Exercises

- **Dead code:** after `return`, `break` or `continue`, the rest of the
  block can't run. Report it as an error, or skip emitting it.
- **Missing return as an error:** track whether every path through a
  function ends with a `return`, and make the panic a compile error.
- **Leaf functions:** a function that calls nothing doesn't need to save
  `ra`. Can it skip the frame pointer too?
- **Faster `for`:** keep `i` in a register while the loop runs (which?).

## Next

Step 13: **types**. `u8` and the other sizes, with their wrap-around;
checks that `if` gets a `bool` and that both sides of `+` match; slices and
strings, with bounds checks; structures, pointers and arrays. Then
`print_int` and the rest of the small library can be written in Hob.
