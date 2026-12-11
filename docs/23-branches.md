# Step 23: Compare and branch

**Goal:** the last step of the better code generator. A condition is no
longer computed as a value, 0 or 1, and then tested: it's compiled into
**branches** that compare and jump in one instruction. `if a < b` was
`slt`, `bnez`, `j`. Now it's one `bge`. `&&` and `||` become jumps too.
Programs get 4 to 8% smaller, and hobc 10% faster.

**Code:** [`user/hob/stmt.hob`](../user/hob/stmt.hob) (the end:
"Conditions"; `compile_function_twice`, `compile_if`, `compile_while`,
`compile_for`), [`user/hob/lexer.hob`](../user/hob/lexer.hob) (`lex_mark`,
`lex_back`), [`tests/programs/conditions.hob`](../tests/programs/conditions.hob),
[`tests/programs/far_branch.hob`](../tests/programs/far_branch.hob),
[`tests/fuzz.py`](../tests/fuzz.py)

## What you'll see

The same source compiled by step 22's code generator, and by this one:

| Program | Step 22 | Step 23 | |
|---------|--------:|--------:|--:|
| `hello` | 3,964 | 3,800 | −4% |
| `wc` | 4,304 | 4,096 | −5% |
| `tokens` | 15,920 | 15,036 | −6% |
| `edit` | 12,500 | 11,556 | −8% |
| `hobc` | 99,860 | 93,668 | −6% |

hobc compiling itself (the instructions counted by QEMU, as in step 22):
122 million with step 22's code generator, 110 million with this one.

The loop of `equal` (in `std.hob`), which compares two strings:

```
for i: i64 in 0..a.len {
    if a[i] != b[i] {
        return false;
    }
}
```

One turn of it ran 14 instructions. Now 10:

```
Step 22                              Step 23

top:                                 top:
slt  a0, s1, s6      i < the end?    bge  s1, s6, exit
bnez a0, +8
j    exit
bltu s1, s3, ok1     (a[i]: is i     bltu s1, s3, ok1
...                  < a.len?)       ...
ok1:                                 ok1:
add  a0, s2, s1                      add  a0, s2, s1
lbu  t3, 0(a0)                       lbu  t3, 0(a0)
bltu s1, s5, ok2                     bltu s1, s5, ok2
...                                  ...
ok2:                                 ok2:
add  a0, s4, s1                      add  a0, s4, s1
lbu  a0, 0(a0)                       lbu  a0, 0(a0)
sub  a0, t3, a0      a[i] != b[i]?   beq  t3, a0, next
snez a0, a0
bnez a0, +8
j    next
li   a0, 0           return false    li   a0, 0
j    epilogue                        j    epilogue
next:                                next:
addi s1, s1, 1                       addi s1, s1, 1
j    top                             j    top
```

The bounds checks (`bltu s1, s3, ok1`) already were single branches: the
code generator wrote them itself, without going through a value. Now every
condition is like them.

## Six branches

RISC-V has six instructions that compare two registers and jump:

| | jumps if |
|---|---|
| `beq rs1, rs2, target` | rs1 == rs2 |
| `bne rs1, rs2, target` | rs1 != rs2 |
| `blt rs1, rs2, target` | rs1 < rs2 (signed) |
| `bge rs1, rs2, target` | rs1 >= rs2 (signed) |
| `bltu rs1, rs2, target` | rs1 < rs2 (unsigned) |
| `bgeu rs1, rs2, target` | rs1 >= rs2 (unsigned) |

No `bgt` or `ble`: `a > b` is `b < a`, so `blt b, a`. The assembler accepts
`bgt` and writes `blt` with the registers swapped. And no comparison with a
constant, except zero (the register `zero`): `x < 10` needs 10 in a
register first, `li t0, 10; blt s1, t0, target`.

The six come in pairs of opposites: `beq`/`bne`, `blt`/`bge`,
`bltu`/`bgeu`. In each pair, the two encodings differ by one bit, bit 12
(the low bit of the field `funct3`). An `if` jumps to its `else` when the
condition is **false**, so it needs the opposite branch: for `if a < b`,
that's `bge a, b, else`. One XOR: `op ^ 0x1000`.

## Taking the comparison back

The comparison code in `expr.hob` (`compile_cmp`) stays as it is: it
computes a value. It's used for `r: bool = a < b`, and the function
returns that value. What changes is what an `if` or a `while` does with
it. `cond_set`, in `stmt.hob`, looks at the last instructions just
emitted. If they only turned a comparison into 0 or 1, it takes them back
and keeps what they compared:

| The condition | Its value, as `compile_cmp` writes it | The branch, when true |
|---|---|---|
| `s1 < s2` | `slt a0, s1, s2` | `blt s1, s2` |
| `s1 >= s2` | `slt a0, s1, s2; xori a0, a0, 1` | `bge s1, s2` |
| `s1 == s2` | `sub a0, s1, s2; seqz a0, a0` | `beq s1, s2` |
| `s1 != 0` | `snez a0, s1` | `bne s1, zero` |
| `s1 < 10` | `slti a0, s1, 10` | `li t0, 10; blt s1, t0` |
| `s1 < 0` | `slti a0, s1, 0` | `blt s1, zero` |
| `flag` | `mv a0, s3` | `bne s3, zero` |
| `!flag` | `mv a0, s3; xori a0, a0, 1` | `beq s3, zero` |
| `f(x)` | `jal ra, f` | `bne a0, zero` |

`xori a0, a0, 1` is "not": it flips the branch to its opposite, and the
search goes on before it. Anything else stays as it is, and the branch
tests a0: `bne a0, zero`. That always works.

The condition isn't emitted yet: it waits in three variables, `cond_op`,
`cond_rs1` and `cond_rs2`, until the code knows which way it jumps.

This is a **peephole** again, like `a0_source` in step 21, with the same
rule: an instruction can be taken back only if no jump lands right after
it (`label_pos`). In `if (x || a == b)`, the parentheses make the `||` a
value: when `x` is true, a jump lands after the comparison, with a0 = 1.
Taking back `seqz` and `sub` there would make that path test `a == b`
instead. Without the rule, the tests still all passed. The random programs
didn't: 38 out of 100 printed something else. `conditions.hob` has that
case now.

## && and || are jumps

In `a && b`, when `a` is false, the whole is false: no need to look at
`b`. As a value, step 22 wrote that as a branch over `b`'s code, with 0 or
1 left in a0, and then tested a0. As a condition, `a`'s branch can go
straight to where the false ones go:

```
if a < b && c != 0 || d { ... } else { ... }

    bge  s1, s2, next      a < b false: the && is false, so try after ||
    bne  s3, zero, then    c != 0 true: the && is true, so all is true
next:
    beq  s4, zero, else    d false: all false
then:
    <the block>
    j    end
else:
    <the else block>
end:
```

Each side of `&&` jumps to "false" when it's false. Each side of `||`
jumps to "true" when it's true. The last one jumps to "false" when it's
false, and true falls through into the block. (This is how Niklaus Wirth's
compilers do it, Oberon's included.)

When the jumps are emitted, their targets aren't known yet. So the
compiler keeps two lists of jumps to patch: `true_jumps`, patched at the
end of the condition (the block starts there), and `false_jumps`, patched
when the block is compiled (or at the `||`, for the jumps of the `&&`
before it: "false" for them means "try the next term"). Each list works
like a stack: an `if` inside the block adds its own jumps after its
parent's, and patches them before the parent's block ends.

Errors had to stay the same: `if x && 5 {` must still say "expected bool"
at the `&&`, as `logical_chain` (the value version) reports it. So
`compile_condition` checks each side's type at the same place.

**Constants** don't make a branch at all. `while true` used to be `li a0,
1; bnez a0, +8; j end`, three instructions run at each turn for nothing.
Now it's no instruction: `cond_op` is `COND_ALWAYS`, and the jump when
false is never. `if false` makes a `j` over the block.

**for loops** don't need the peephole: they build their condition
directly, `blt i, end` (`bltu` for an unsigned type), and jump out with
the opposite. With a constant end, `li t0, 10; bge s1, t0, exit`.

## 4 KiB

A branch's offset has 13 bits: it reaches −4096 to +4094 bytes. A `jal`'s
has 21 bits: ±1 MiB. Before this step, every condition was a branch over
a jal, so it could jump over any block. Now a block longer than 4 KiB (a
thousand instructions) would be out of reach.

It's rare. In all of hobc, the longest jump of a condition is 1.7 KB. But
rare isn't never, and the compiler doesn't know how far the jump goes when
it emits it, before the block. It only knows when it patches the jump,
after the block.

Real assemblers solve this with **branch relaxation**: emit short
branches, and if one doesn't reach, make it long (a branch over a jal) and
move all the code after it by 4 bytes. That can push other branches out
of reach, so it's repeated until nothing changes. Moving code means
fixing every address that points into it: jumps, calls, strings...

hobc does something simpler. It compiles a function with short branches.
If one can't reach (`patch_jump` finds it too far, and sets
`far_branch`), it goes back to the start of the function and compiles it
again, with `long_branches`: each branch is then the opposite one, over a
jal.

```
blt  s1, s2, +8        (the opposite of bge s1, s2, else)
j    else
```

Going back means undoing what the first try did: the code (`code_pos`),
the lexer's position (`lex_mark`, `lex_back`: the tokens are read again),
and three lists the function added to: the strings and their fix-ups, and
the calls to patch. That's `compile_function_twice`. The other tables
(types, globals) only get things that would be added again anyway.

[`far_branch.hob`](../tests/programs/far_branch.hob) has an `if` and a
`while` with blocks of about 6 KiB. In the program, `big_if` and
`big_while` have their long branches, and the small function after them
has short ones again:

```
big_while:
    blt  s2, s3, +8        i < n
    j    exit              (6 KiB below)
    bnez s1, +8            y != 0
    j    exit
    ...
small:
    bge  s1, t0, +12       a < 10
```

## Checking it

- **The tests**, now 291:
  - [`conditions.hob`](../tests/programs/conditions.hob) compares, for
    12 values from −2⁶² to 2⁶² and the 6 comparisons, a condition with
    the same comparison as a value. It does that with variables in
    registers, in memory, and unsigned. Then come constants (0, 7,
    2048, −2049, on the right and on the left), `u8`, bools with `!`,
    `&&`, `||` and parentheses, pointers against `null`, and loops. Its
    expected output was computed twice: by a Python model of the
    program, and by the program compiled by step 22's code generator.
  - [`far_branch.hob`](../tests/programs/far_branch.hob): blocks out of
    a branch's reach.
- **The fixed point**: hobc compiles itself into itself.
- **[`make fuzz`](../tests/fuzz.py)**: 700 random programs, the same.

The fuzzer needed a change first. It wrote every condition in
parentheses: `if (a < b && c) {`. That's a value in parentheses, so the
new code saw only a value, already computed, and tested a0. The new jump
code for `&&` and `||` was never used. Now the conditions are written the
way people write them, `a < b && c != 0 || !d`, and the comparisons are
signed and unsigned, with constants and without.

Then I broke the compiler on purpose, one piece at a time:

| Broken | Tests | Random programs (100) |
|---|---|---|
| no opposite for "jump when false" | binary garbage | 100 differ |
| `slt`'s two sides swapped | 23 fail | 100 differ |
| `!` doesn't flip the branch | 5 fail | 57 differ |
| `beq l, r` becomes `beq l, zero` | 7 fail | 7 differ |
| no `label_pos` rule | all pass (then fixed) | 38 differ |
| unsigned compared as signed | 1 or 2 fail | none differ |

The random programs compare only `u8`s as unsigned values: below 2⁶³,
signed and unsigned order agree. The tests have `u64`s with the top bit
set, and pointers. Each net catches what the other misses.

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
hobby> hobc hobc.hob
```

On your computer, see the branches of a program:

```bash
make disasm PROG=primes
```

### Exercises

- **Rotated loops**: a `while` runs, at each turn, its branch at the top
  and a `j` back at the bottom. With the condition at the bottom instead
  (`j cond` once, then `top: <block>; cond: <c>; blt ..., top`), each
  turn runs one branch and no `j`. The condition's code then comes after
  the block, but its tokens come before. `lex_mark` and `lex_back` can
  read them twice.
- **Comparing with a constant**: `x == 5` is `addi a0, s1, -5; beqz a0,
  target`. It could be `li t0, 5; beq s1, t0, target`: the same size. And
  in a loop, both run at every turn. How could the 5 be put in a register
  once, before the loop?
- **Relaxation**: instead of compiling the whole function again, find the
  branch that doesn't reach, make it long, and move the code after it.
  What must be fixed after the move?
- **Dead jumps**: in `if c { return x; } else { ... }`, the `j end` after
  the return never runs. When can the compiler leave it out?

## Next

That's the end of the code generator series. Since step 19, programs got
about a third smaller: `hello` 5,668 bytes then, 3,800 now; `edit`
18,400, 11,556 now. And hobc compiles itself more than 4 times faster
than in step 21: 468 million instructions then, on the same files, 110
million now, mostly thanks to the hash table.

What remains is the end goal: a hobby_os that rebuilds itself with nothing
but itself. The compiler is done. The kernel is still assembled on your
computer.
