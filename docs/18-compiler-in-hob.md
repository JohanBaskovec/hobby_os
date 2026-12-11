# Step 18: The compiler in Hob, part 2: all of it

**Goal:** finish rewriting hobc in Hob: the types, the tables of names, the
declarations, the expressions, the statements, the data and the machine
code. The new compiler is called `hobc1`. The assembly hobc compiles it,
and it must then write **exactly the same bytes** as the assembly hobc, for
every test.

**Code:**
[`user/hobc1.hob`](../user/hobc1.hob) (the main file) and its parts in
[`user/hob/`](../user/hob):
[`emit.hob`](../user/hob/emit.hob), [`runtime.hob`](../user/hob/runtime.hob),
[`symbols.hob`](../user/hob/symbols.hob), [`types.hob`](../user/hob/types.hob),
[`data.hob`](../user/hob/data.hob), [`decl.hob`](../user/hob/decl.hob),
[`expr.hob`](../user/hob/expr.hob), [`stmt.hob`](../user/hob/stmt.hob);
the [`Makefile`](../Makefile) and [`tests/run.py`](../tests/run.py) (the
tests run with both compilers), [`tools/hobbuild.py`](../tools/hobbuild.py),
[`src/proc.s`](../src/proc.s) (a bigger stack)

> **Since step 19**, `hobc1` is called `hobc`, and the assembly compiler is
> gone: hobc compiles itself ([lesson 19](19-self-hosting.md)).

## What you'll see

A second compiler on the disk, written in Hob, and its sources next to it:

```
hobby> hobc1 primes.hob
hobc: wrote primes (5924 bytes)
hobby> primes
2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67 71 73 79 83 89 97 ...
[exited with code 46]
hobby> hobc primes.hob
hobc: wrote primes (5924 bytes)
```

Same size, and the same bytes. It even calls itself "hobc" in its
messages: it is the same compiler, only written in another language.

## The parts, translated

Step 17 translated the lexer. This step does the rest, part by part, in the
order each one needs the others:

| Part | What it does | Assembly | Hob |
|------|--------------|----------|-----|
| `emit` | instructions, bit by bit, into the code | 394 lines | 288 |
| `runtime` | the code at the start of every program | 224 | 355 |
| `symbols` | the tables of names: globals, locals, fields | 509 | 308 |
| `types` | sizes, cutting values, type errors | 880 | 533 |
| `data` | globals' values, strings | 337 | 183 |
| `decl` | pass 1: the declarations | 1,202 | 605 |
| `expr` | expressions | 2,846 | 1,586 |
| `stmt` | pass 2: functions and statements | 1,676 | 854 |
| `hobc` | the main function | 236 | 110 |

About 4,800 lines of Hob, comments included, instead of 8,300 lines of
assembly (and 300 more of `.inc` files). With step 17's lexer, the whole
compiler is 5,375 lines of Hob, for 9,199 lines of assembly. As in step 17, it's a
**translation**: the same functions, with the same names, emitting the same
instructions in the same order, with the same error messages, word for word.
Then any difference in the output is a mistake in the translation.

Most functions translate line by line. A few things in the assembly can't be
written in Hob, or shouldn't be. This is how they changed.

### What a register held becomes a result

In assembly, a function returns whatever it leaves in registers. Each level
of an expression returned **six** values: the type in `a0`, "is it a
constant?" in `a1`, the constant's value in `a2`, and three more for a
**place**, something that can be assigned (`a3` its kind: a variable, an
address, a read-only address; `a4`, `a5` which variable).

In Hob, the levels that only give a value (`compile_expr`, `compile_add`,
`compile_as`...) return three results:

```
fn compile_add() -> (i64, bool, i64) {      // type, constant?, value
```

and the levels that can give a place (`compile_unary_any`,
`compile_postfix`, `compile_index`...) fill a structure, given by pointer:

```
struct Expr {
    type: i64,
    constant: bool,
    value: i64,
    place: i64,             // K_VALUE, K_VAR, K_ADDR, K_CONST_ADDR
    local: *Local,          // a K_VAR: the local variable...
    global: *Global,        // ...or the global one
}
```

The caller owns the structure, in its stack frame, and passes `&e`:

```
fn compile_unary() -> (i64, bool, i64) {
    e: Expr;
    compile_unary_any(&e);
    to_value(&e);
    return e.type, e.constant, e.value;
}
```

### Offsets become structures

A global's entry in the assembly was 256 bytes, read with offsets:
`ld t0, G_RESULTS(a0)`. A structure's entry reused the same bytes under
other names (`S_SIZE` was `G_RESULTS`, `S_DONE` was the first parameter's
type...), to save room. In Hob it's a structure, and a structure's fields
get their own fields:

```
struct Global {
    kind: i64,              // SYM_GLOBAL, SYM_FUNC...
    name: []const u8,
    value: i64,
    params: i64,
    results: i64,
    ...
    // A structure:
    first: i64,             // its first field, in the table of fields
    nfields: i64,
    size: i64,
    align: i64,
    done: bool,             // laid out yet? (decl_layout)
}

globals: [MAX_GLOBALS]Global;
```

`globals` is 1,024 entries, about 250 KiB. In the assembly, that table was
in the `.bss`, and the assembler wrote every zero of it into hobc's file. In
Hob, a global without a value is in the program's bss (step 14): it takes no
room in the file, and the runtime gets the memory with `sbrk` when the
program starts.

A type made of another, `*T` or `[N]T`, records what it's made of: a type
number, or, for a structure, its entry. A table entry holds one kind of
value, so the entry, a `*Global`, is stored as a number (`g as i64`), and
turned back into a pointer when it's needed (`e.elem as *Global`). That's
one of the few places the compiler needs `as` between pointers and numbers.

### Tables of routines become `if`s

The assembly had tables of addresses of routines. For each operator,
`add_ops` gave its instructions and the routine that computes it when both
sides are constants:

```
    .dword  T_SLASH, DIV, DIVU, fold_div, F_CUT | F_DIVISION
```

`compile_cmp` jumped through a table of six addresses, one per comparison.
Hob has no pointers to functions (yet), so each table became a function made
of `if`s:

```
fn op_instr(op: i64, unsigned: bool) -> i64 {
    if op == T_PLUS {
        return ADD;
    }
    ...
    if op == T_SLASH {
        if unsigned {
            return DIVU;
        }
        return DIV;
    }
```

and `fold`, which computes an operation on two constants:

```
fn fold(op: i64, a: i64, b: i64, unsigned: bool) -> i64 {
    ...
    if unsigned {
        if op == T_SLASH {
            return ((a as u64) / (b as u64)) as i64;
        }
```

The assembly computed `1000 / 7` with a `div` instruction, the one the
program would have used. In Hob, `a / b` on two `i64`s **is** a `div`
instruction: hobc emits one. So the compiler's constant folding still
computes exactly what the program would.

### The stack

The assembly hobc needs a big stack: it's recursive, and each level of
parentheses costs about 700 bytes of stack. The kernel gave every program
16 KiB, so hobc took 256 KiB from the heap and **moved `sp` there**. A Hob
program can't do that: it has no access to `sp`. And a compiler written in
Hob uses even more stack per level: every function has a frame, and every
value goes through the stack (one level of parentheses goes through a dozen
functions, from `compile_expr` down to `compile_primary`).

So the kernel now gives every program a 256 KiB stack: 64 pages instead of
4 ([`src/proc.s`](../src/proc.s)):

```
.equ STACK_PAGES,   64          # 256 KiB (step 18: the compiler, in Hob,
                                # is recursive and needs room)
```

The pages are mapped when the program starts, so this costs 1 MiB of memory
for every 4 programs running: fine on a machine with 128 MiB. One error
message said "(the stack has 16)": it doesn't any more, in both compilers.
A function's variables can still take 12 KiB at most.

`check_stack` stops the compiler with an error before the stack runs out.
The assembly compared `sp` with a limit. In Hob, the address of a local
variable says where the stack is:

```
fn check_stack() {
    here: i64 = 0;
    if (&here as i64) < stack_limit {
        tok_error("this is nested too deeply");
    }
}
```

and `main` sets `stack_limit` to 4 KiB above the stack's bottom, where the
kernel puts it: `0x7ffc0000`.

### Errors don't return

`tok_error` prints the message and exits: it never returns. So in Hob,
some functions end with a `return` that can't run, to give the function
its result:

```
    tok_error("expected a constant: a number, a character, true, false or null");
    return 0, 0;
}
```

Without it, hobc would accept the function anyway, and add its check:
reaching the end of a function that returns values is a panic.

### What the language couldn't say, and how

The language stays frozen, so its limits showed up during the translation:

- **A global's value must be made of literals**, not constants' names. The
  operator of each `op=`, in token order, is a table of numbers with a
  comment:

  ```
  op_assign_ops: [10]i64 = { 67, 68, 69, 70, 71, 72, 73, 74, 79, 80 };
  //                         +   -   *   /   %   &   |   ^   <<  >>
  ```

- **A constant is a number**: an error message used in several places is a
  global, `err_rbrace: []const u8 = "expected } (or ...)";`, not a
  constant.
- **No `switch`**: the statements and operators are chains of
  `if ... else if`.
- **Operator precedence.** In Hob, `&` binds like `*`, and `+` is looser.
  So `size + 7 & -8` is `size + (7 & -8)`, which is `size + 0`! The
  assembly said `addi a0, a0, 7; andi a0, a0, -8`, and the first
  translation said `size + 7 & -8`. It was caught before the first run. It
  must be `(size + 7) & -8`. (C has the opposite trap: there, `&` is
  looser than `==`.)

### The assembly compiler had to grow

The Hob compiler has 572 global names: functions, constants, structures and
globals, those of `std.hob` included. The assembly hobc allowed 256. That
was enough for any program until now, so step 18 started by raising its
limits: 1,024 global names (was 256), and 16,384 calls to patch (was
4,096). Both tables are allocated with `sbrk` when hobc starts: in
its `.bss`, they would have made hobc's file 500 KiB bigger. hobc1 has the
same limits, so the two compilers still accept the same programs.

## Building it

`hobc1.hob` imports every part:

```
import "std";
import "lexer";
import "emit";
...
import "stmt";
```

Imports aren't a tree, they're a set: every file is read once, and all the
global names end up in one table. So `types.hob` can use `find_global`
from `symbols.hob`, and `symbols.hob` can use `type_size` from
`types.hob`. Each part imports what it uses, even when that makes a
circle.

In the [`Makefile`](../Makefile), hobc1 is one more Hob program, built
inside hobby_os by the assembly hobc, with the parts as its imports:

```
HOB_PROGS  := hello upper wc cp spin ticker edit tokens hobc1
HOB_PARTS  := $(addprefix user/hob/,lexer.hob emit.hob runtime.hob ...)

$(BUILD)/user/hobc1: $(HOB_PARTS)
```

```
    hobc: wrote hobc1 (121140 bytes)
```

That's 5,555 lines of Hob, `std.hob` included, read and compiled by the
assembly hobc in less than half a second, inside hobby_os.

## Checking it

`make test` now runs every test **twice**: with hobc, then with hobc1. Both
must pass, and every program they compiled must be the same, byte for byte:

```
test: $(KERNEL) $(BUILD)/user/hobc $(BUILD)/user/hobc1 $(BUILD)/user/tokens
	rm -rf $(BUILD)/tests
	python3 tests/run.py --save $(BUILD)/tests/hobc $(TESTS)
	python3 tests/run.py --hobc $(BUILD)/user/hobc1 --save $(BUILD)/tests/hobc1 $(TESTS)
	diff -r $(BUILD)/tests/hobc $(BUILD)/tests/hobc1
	@echo "hobc and hobc1 wrote the same programs."
```

Two options in [`tests/run.py`](../tests/run.py) do it: `--hobc FILE`
puts another file on the disks under the name `hobc`, and `--save DIR`
copies every program compiled out of the disk, into a folder. `diff -r`
compares the two folders: it prints nothing if every file is the same.

```bash
make test
```

```
Running 280 tests...
280/280 passed
Running 280 tests...
280/280 passed
diff -r build/tests/hobc build/tests/hobc1
hobc and hobc1 wrote the same programs.
```

The error tests check the error messages: both compilers report the same
error, at the same line and column. The 147 programs that compile are
identical, and so are the programs of the disk: `hello`, `edit`, `tokens`...
compiled by hobc1 ([`tools/hobbuild.py`](../tools/hobbuild.py) has a
`--hobc` option too):

```bash
python3 tools/hobbuild.py --hobc build/user/hobc1 user/edit.hob /tmp/edit
cmp build/user/edit /tmp/edit
```

One more check, with a throwaway script: take the tests, break each one at
random (delete a token, repeat one, insert a `)`, cut the file short...), and
compile each broken file with both compilers. 1,600 broken files gave 1,600
identical error messages. Then the same with only numbers changed, which
often still compile (`300` in a `u8`, `0x8000_0000`, `2048` as an
offset...): 600 more cases, identical messages, and the 503 that compiled
gave identical bytes. That's the advantage of having
two compilers that must agree: the tests don't need expected outputs.

### Slower and bigger

Compiling `hobc1.hob` and its imports, 5,555 lines, inside hobby_os:

| | time | its code |
|-|------|----------|
| hobc (assembly) | 0.4 s | 30 KiB |
| hobc1 (Hob) | 1.0 s | 121 KiB |

The same algorithms, but the Hob version is 2.5 times slower and its code
4 times bigger. That's the price of a simple code generator: every value
goes through `a0`, every operand is pushed on the stack and popped back,
every index is checked, every variable is loaded from memory each time it's
used. The assembly was written by hand, with values kept in registers.

Making hobc generate better code is what optimizing compilers do, and it's
for later. A good sign: an optimization written in Hob makes **every**
program faster, the compiler itself included.

## Try it

```bash
make run
```

```
hobby> hobc1 primes.hob
hobby> primes
hobby> hobc1 calc.hob
hobby> edit expr.hob
hobby> hobc1 hobc1.hob
```

The last one makes the compiler compile itself. It works, and writes a new
`hobc1`. Is it the same file? That's step 19.

- Make a mistake in a program, and compare the error messages of `hobc` and
  `hobc1`.
- Change a message in `stmt.hob`, rebuild with `hobc hobc1.hob`, and see
  it when hobc1 compiles a program with that mistake.

### Exercises

- **Count**: add a line to hobc1's output, "hobc: N functions, M calls",
  with the number of functions and of calls it compiled. Which global
  variables already hold them?
- **A smaller program**: `emit_nop` emits `addi zero, zero, 0` when a
  function's frame is small. Find a way for compile_function not to emit it
  (hint: the frame's size is known only at the end; what if the body were
  moved back by 4 bytes?). Then the two compilers no longer agree: why is
  that a problem for checking, and how would you check the change instead?

## Next

Step 19: the compiler compiles itself. hobc1 compiles `hobc1.hob` into a
second compiler; if it's the same file, byte for byte, the compiler is
**self-hosting**, and the 9,500 lines of assembly can go.
