# Step 21: Variables in registers

**Goal:** the second step of the better code generator. A function's most
used local variables live in registers, s1 to s11, instead of in its stack
frame (a slice in two). Each function gets one epilogue instead of one per
`return`. Programs get 7 to 11% smaller, and the compiler 9% faster. And a
profiler shows where the rest of its time goes: looking up names.

**Code:**
[`user/hob/decl.hob`](../user/hob/decl.hob) (choosing the variables:
`scan_body`, `choose_registers`),
[`user/hob/symbols.hob`](../user/hob/symbols.hob) (`reg_assign`,
`local_add`), [`user/hob/expr.hob`](../user/hob/expr.hob) (`var_access`,
`a0_source`, the temporaries), [`user/hob/stmt.hob`](../user/hob/stmt.hob)
(the prologue, the one epilogue, `for`),
[`tests/programs/regvars.hob`](../tests/programs/regvars.hob),
[`tools/profile.py`](../tools/profile.py)

## What you'll see

| Program | Step 20 | Step 21 | |
|---------|--------:|--------:|--:|
| `hello` | 4,348 | 3,964 | −9% |
| `wc` | 4,760 | 4,304 | −10% |
| `edit` | 13,788 | 12,500 | −9% |
| `tokens` | 16,004 | 14,260 | −11% |
| `hobc` | 100,984 | 93,892 | −7% |

(hobc's own source grew in this step: the code that chooses the variables,
the epilogue... So the step 20 column is that new source compiled by step
20's code generator.)

The loop of `equal`, in `std.hob`, which compares two strings. Every name
the compiler looks up goes through it:

```
for i: i64 in 0..a.len {
    if a[i] != b[i] {
        return false;
    }
}
```

In step 20, one turn of the loop ran 27 instructions, and 12 of them read
or wrote memory: `i`, the hidden end of the loop, `a` and `b` (a slice is two
words, its pointer and its length), all in the frame. Now it's 14
instructions, and only 2 read memory, the two bytes compared:

```
top:
slt  a0, s1, s6            i < the end (s6, a hidden variable)
bnez a0, +8
j    exit
bltu s1, s3, ok1           i < a.len (a: pointer in s2, length in s3)
...                        (the panic, skipped)
ok1:
add  a0, s2, s1            &a[i]
lbu  t3, 0(a0)             a[i]
bltu s1, s5, ok2           i < b.len (b: s4, s5)
...
ok2:
add  a0, s4, s1
lbu  a0, 0(a0)             b[i]
sub  a0, t3, a0            !=
snez a0, a0
bnez a0, ...
j    next
next:
addi s1, s1, 1             i += 1
j    top
```

## Callee-saved registers

A variable in a register is cheap to use, but there's the old problem of
step 20: calls. If `f` keeps `i` in a register and calls `g`, `g` must not
change it, or `i` is lost.

Step 20's temporaries had the opposite problem. t3–t6 are **caller-saved**:
any function may change them, so the caller saves what it needs before a
call. That's fine for a value that waits a few instructions, but a
variable lives through the whole function, through every call in it.
Saving all the variables around every call would cost more than keeping
them in memory.

So RISC-V's calling convention has the other kind too: s0 to s11 are
**callee-saved**. A function may use them, but it must give them back as it
found them. So it saves the ones it uses in its prologue, and loads them
back in its epilogue. A caller never has to worry: after `jal ra, g`, s1
is what it was before. s0 is already hobc's frame pointer (step 12), which
leaves **s1 to s11**, eleven registers.

```
fn f(n: i64) -> i64 {             addi sp, sp, -16      the prologue, as
    ...                           sd   ra, 8(sp)        before
}                                 sd   s0, 0(sp)
                                  addi s0, sp, 0
                                  addi sp, sp, -16
                                  sd   s1, -8(s0)       save s1, s2: f uses
                                  sd   s2, -16(s0)      them
                                  mv   s1, a0           n, in s1
                                  ...
                                  ld   s1, -8(s0)       the epilogue: give
                                  ld   s2, -16(s0)      them back
                                  addi sp, s0, 0
                                  ...
```

A function that uses s1 saves it whether or not its caller cares. That's
the price: two instructions per register per call, against a load or a
store each time the variable is used. In a loop, the registers win easily.

Then using a variable is a move. `var_access`, in
[`expr.hob`](../user/hob/expr.hob), which emitted `ld a0, -24(s0)` or `sd
a0, -24(s0)`, now starts with:

```
if l != null && l.reg != 0 {            // A local in registers
    if mode == MODE_LOAD {
        ...
        emit_i(ADDI, A0, l.reg, 0);     // mv a0, s1
    } else if mode == MODE_STORE {
        emit_mv(l.reg, reg);            // mv s1, a0
    } ...
```

And with step 20's peephole, `emit_mv` retargets the instruction before.
`x = y + 1;` computes `addi a0, ...` and then moves it into s1: it becomes
`addi s1, ..., 1`, one instruction.

## Which variables?

A function can have more than eleven locals. Which ones get a register?
The ones used most, and above all the ones used **in loops**. The compiler
can't know how many times a loop will run, but a loop is usually there
because it runs many times. So it counts:

- each time a name appears, it adds 1;
- inside a loop, 8; in a loop in a loop, 64; and so on.

The eleven names with the highest counts win.

The counting needs the whole function, before its first instruction is
emitted: the prologue saves the registers, and it comes first. My first
try read each function twice in the second pass: once to count, once to
compile, going back to the `(` in between. It worked, and the compiler got
**slower**. Reading the tokens again cost 94 million instructions,
20% of the whole compilation. Lexing is not free.

But the first pass ([`decl.hob`](../user/hob/decl.hob)) already reads
every function's tokens. It records the parameters and results, then
skips the body, token by token, counting braces (`skip_block`). So the
counting moved there: `scan_body` skips a body like `skip_block` did, but
counts names while it does. `choose_registers` then picks the winners and
keeps their names in a table, `reg_pool`, for the second pass. The cost
went from 94 million instructions down to about 12.

The counting is approximate, and that's fine. Two variables with the same
name in two blocks count as one name. A wrong choice only makes the code
slower, never wrong. In the second pass, `local_add` gives a local its
register if its name won and its type fits.

### What can't be in a register

- **`&x`**. A pointer points to memory, and a register has no address. A
  name that appears after `&` stays in the frame. But `a & b` is "and", not
  an address: `ends_value` looks at the token before the `&`. After a
  name, a number or a `)`, it's the operator.
- **Arrays and structures**: they are memory, by definition.
- **Slices** are two words, a pointer and a length, so they take **two
  registers**. The counting knows them: a name declared with `[]` is a
  slice, with `[N]` an array. Of the eleven registers, a slice takes two.

Nothing else in Hob needs a variable's address, so a variable is in memory
only if it has to be (or if the registers ran out).

## Using a register directly

With the variables in registers, the most common pattern became `mv a0,
s1`, followed by something that reads a0: `x + 1` was `mv a0, s1; addi
a0, a0, 1`. But `addi` can read s1 itself. So `a0_source` looks at the last
instruction. If it only copied a variable's register into a0, it takes it
back, and returns the register:

```
fn reg_source(reg: i64) -> i64 {        (a0_source is reg_source(A0))
    ...
    word: i64 = get_word(code_pos - 4);
    if word & 0xfff07fff != (ADDI | reg << 7) { // addi reg, <any>, 0 ?
        return reg;
    }
    from: i64 = (word >> 15) & 31;
    ...                                         // from s1...s11 ?
    code_pos -= 4;
    return from;
}
```

Whatever needs a0's value asks it where the value is: an immediate (`x + 1`
is `addi a0, s1, 1`), a comparison (`i < 10` is `slti a0, s1, 10`), an
index (`a[i]` checks `bltu s1, ...`), a condition (`if done` is `bnez s1,
...`).

And the temporaries of step 20. In `x + y`, x waits while y is computed.
x is in s1, and it will still be there when the `+` comes: nothing in an
expression can change a variable in a register. Hob has no assignment
inside an expression, a call gives the s registers back, and `&x` would
have kept x in memory. So the push takes back the `mv a0, s1`, and the
temporary *is* s1. `x + y` is `add a0, s1, s2`, one instruction. And a
call made while it waits has nothing to save for it.

The same two traps as step 20's peephole:

**No jump may land after the mv.** In `if a > 0 || flag`, when `a > 0`
the `||` jumps over the right side, with a0 = 1:

```
...                    a > 0
bnez a0, end           true: jump, with a0 = 1
mv   a0, s1            flag
end:
bnez a0, then          the if
```

Testing s1 instead of a0 would read `flag` even when the jump came from `a
> 0`. So `a0_source` also checks `label_pos`, the place where the last
jump landed.

**Taking back a push.** When the right side of a `+` turns out to be a
constant, step 20 takes the push back. If the push took back a `mv a0,
s1`, the mv must come back too. It's still in the buffer, so it's enough to
move `code_pos` forward over it... unless something was written there in
between. In `flag == (true || false)`, the right side emits code, finds out
it's a constant, and takes its code back. But it was written over the mv.
So the push keeps the mv's bytes, and `tmp_unpush` writes them again.

## for loops

`for i: i64 in 0..n` has a hidden variable: the end, computed once, compared
at each turn. It's read as often as `i`, so it deserves a register too. It
gets a name, so that the counting can count it: dots, one per `for` it's
in (`.`, `..`, `...`). No variable can have that name, and two loops
inside each other get different ones.

When the end is a constant small enough for an immediate (`for i: i64 in
0..10`), there's no hidden variable at all: the test is `slti a0, s1, 10`.
And `i += 1` at the end of each turn is `addi s1, s1, 1`.

One detail. In memory, a `u8` variable is stored with `sb`, which keeps
8 bits: 255 + 1 becomes 0. A register keeps all 64 bits: 255 + 1 is 256.
A loop can change its own variable (`if i == 252 { i = 255; }`), and then
the next `i += 1` must give 0, as before. So for a variable in a
register, the compiler cuts the result to its type (`andi s1, s1, 255`).
`regvars.hob` checks it.

## One epilogue

The first version made the compiler **bigger**: 96,312 bytes, against
90,596 in step 20. Each `return` had its own copy of the epilogue, five
instructions plus a `ld` for each s register. A function with 11 variables
in registers and 10 returns had 160 instructions of epilogues.

Now each function has its epilogue once, at its end, and `return` jumps
there:

```
return x;           mv   a0, s1
                    j    epilogue
```

The jumps are patched when the function ends, like `break` (step 12). A
`return` that is the function's last statement doesn't jump: the
epilogue is right after it. And a function whose end can't be reached (the
last instruction is a jump, and no jump lands after it) doesn't get the
"function ended without a return" panic either.

(A function with more than 256 returns? The table of jumps is full: the
others get their own epilogue, as before. `many_returns.hob` has 300.)

The shared epilogue alone took 5,500 bytes off hobc.

## Checking it

- **The tests**, now 289. The new `regvars.hob` has more locals than
  registers, recursion (registers that must survive a call), `&x`, slices,
  the same name for an `i64`, a slice and a structure in three blocks,
  loops inside loops, and a `u8` loop variable that wraps around.
- **The fixed point**: hobc compiles itself into itself.
- **[`make fuzz`](../tests/fuzz.py)**: random programs, compiled by this
  compiler and by `seed/hobc` (still step 19's), must print the same
  things. Their `work` function has 4 parameters (one a slice) and 16
  locals (one whose address is taken), more than there are registers,
  loops inside loops, and statements that change them all. 1,000
  programs: the same.

Then I broke the compiler on purpose, one piece at a time, to see if the
tests notice. They did when I removed the cut of the `u8` loop variable,
the saving of the s registers, and their restoring. They did NOT when I
removed the `label_pos` check from `a0_source`, nor the writing back of a
mv taken back. Neither case was in any test: hobc's own code never
does `if a > 0 || flag` with a variable in a register on the right. Both
are in `regvars.hob` now, and each one fails without its fix. A test that
has never failed hasn't been tested yet.

## Faster, and where the time goes

As in step 20, the instructions are counted (QEMU's `-icount`), with a hobc
that prints `uptime()` around its work. The same source, compiled by each
code generator:

| Compiling | Step 20's code generator | Step 21's | |
|-----------|-------------------------:|----------:|--:|
| `hobc.hob` | 430 million | 391 million | −9% |
| `edit.hob` | 37 million | 33 million | −11% |

Less than step 20's 25%. Why? `equal` runs twice as fast now, so it isn't
`equal`. Where does hobc spend its time? Guessing is how programmers waste
their time, so I measured, with a **profiler**:
[`tools/profile.py`](../tools/profile.py).

```bash
python3 tools/profile.py user/hobc.hob "hobc hobc.hob" user/hobc.hob user/hob/*.hob
```

It boots hobby_os and types the command. While it runs, it stops QEMU
again and again through its **monitor** (QEMU's own command line, on a
socket), and asks where `pc` is: which instruction is running. Each answer
is a sample. A function that takes 20% of the time is where `pc` is in
about 20% of the samples. Every function hobc writes starts with the same
four instructions, and hobc writes them in order, so `pc` can be turned
into a function's name.

```
hobc: wrote hobc (93892 bytes)
425 samples
 34.8%  (the kernel)
 21.4%  equal
 14.4%  read_token
  9.6%  find_global
  3.5%  starts_with
  ...
```

(The numbers move by a few percent from one run to the next: the samples
are taken by your computer's clock, not by the virtual machine's.)

The kernel's part is reading and writing the files. The rest is nearly all
**looking up names**. `find_global` looks for a name by comparing it with
the global names, one after another, with `equal`, until it finds it. hobc
has about 630 (functions, constants, structures, globals), and a new
local's name is compared with all of them, to check it's free. The lexer looks up each name among the 16 keywords the same
way, and each symbol among the 43 symbols with `starts_with`. That's half
of hobc's own time, in comparisons that almost all fail.

A better code generator makes each comparison faster. It doesn't make
there be fewer of them. That needs a better **algorithm**: a hash table,
which finds a name in a few comparisons instead of hundreds. That's a
change to the compiler's source, not to the code it writes, so every
program gains from this step, but hobc needs the next one.

## Try it

```bash
make
```

```bash
make newdisk
```

```bash
make run
```

```
hobby> hobc primes.hob
```

Then on your computer:

```bash
make disasm PROG=primes
```

Look for `s1`, `s2`...: the variables. Their `sd` at the start of each
function, their `ld` at its end, just before `ret`.

Where does hobc spend its time compiling the editor?

```bash
python3 tools/profile.py user/hobc.hob "hobc edit.hob" user/edit.hob
```

### Exercises

- **Branches**: `if a < b` is still `slt a0, s1, s2; bnez a0, +8; j else`.
  RISC-V has `bge s1, s2, else`: compare and jump, one instruction (if
  `else` is near: 4 KiB at most). This is now the most common waste in
  every loop.
- **Fewer saves**: a function that never calls another doesn't need its
  variables to survive calls. It could use t0–t6 or a1–a7 instead of s
  registers, with nothing to save. Which functions are like that, and how
  would the first pass know?
- **The counts**: a variable used once in a long function still gets a
  register if there are some left, and costs a `sd` and a `ld`. Is it
  worth it? Try giving registers only to names counted at least 3 times,
  and compare the sizes.
- **A hash table**: make `find_global` fast. Hash the name (for example,
  multiply by 31 and add each byte), use the hash's low bits as an index
  into a table of 2,048 entries, and go to the next entry while it holds
  another name. Then measure with `tools/profile.py`.

## Next

The variables are in registers, the temporaries too. What remains is
mostly control flow: comparisons that compute 0 or 1 and then test it,
jumps over jumps. And for the compiler itself, a hash table for its names.
