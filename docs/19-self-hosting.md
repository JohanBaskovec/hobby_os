# Step 19: The compiler compiles itself

**Goal:** hobc, the Hob compiler written in Hob, becomes **the** compiler.
It compiles its own source into exactly itself, the assembly compiler is
removed, and the language grows a feature that the compiler then uses in
its own source.

**Code:**
[`user/hobc.hob`](../user/hobc.hob) (step 18's `hobc1.hob`, renamed),
[`seed/hobc`](../seed) (the compiler that builds the compiler),
the [`Makefile`](../Makefile) (building hobc in three stages, `make seed`),
[`user/hob/decl.hob`](../user/hob/decl.hob) (constants' names in globals'
values), [`user/cmp.hob`](../user/cmp.hob) (a new program: compare two
files), [`tools/seedcheck.py`](../tools/seedcheck.py) (where the seed comes
from)

## What you'll see

```
hobby> cp hobc hobc.old
122008 bytes copied.
hobby> hobc hobc.hob
hobc: wrote hobc (122008 bytes)
hobby> cmp hobc hobc.old
the same (122008 bytes)
```

The compiler reads its 5,500 lines of source, from the disk, and writes a
new compiler over itself in under a second. It's the same file, byte for
byte. You can do it again and again: it stays the same.

## A fixed point

Call the compiler's source **S**, and write **C(S)** for "compiler C
compiles S". A compiler that compiles itself into itself is a **fixed
point**:

```
hobc(hobc.hob) = hobc
```

Why does that have to hold? `hobc.hob` describes a compiler: what it does
with any source. Two different compilers can turn it into different
machine code, but both of those programs do what `hobc.hob` says. So both
produce the **same output** for any input, `hobc.hob` included, and that
output is the machine code `hobc.hob` says to write for itself. So after
two rounds:

```
any compiler X:       X(hobc.hob)         = A    (some compiler that does what hobc.hob says)
then:                 A(hobc.hob)         = B    (what hobc.hob says to write for itself)
and again:            B(hobc.hob)         = B    (B also does what hobc.hob says)
```

So `make` builds hobc in **three stages**, and compares the last two:

```
stage 1:  seed/hobc compiles hobc.hob    -> build/stage1/hobc
stage 2:  stage 1 compiles hobc.hob      -> build/user/hobc     (it goes on the disk)
stage 3:  stage 2 compiles hobc.hob      -> build/stage3/hobc   (must equal stage 2)
```

```
    hobc: wrote hobc (122008 bytes)
    hobc: wrote hobc (122008 bytes)
    hobc: wrote hobc (122008 bytes)
cmp build/user/hobc build/stage3/hobc
    hobc compiled itself into the same bytes.
```

Stage 1 isn't enough: it was compiled by the seed, an older compiler. If
the source changed how code is generated, stage 1 does the new thing, but
is itself made of the old code. Stage 2 is the new compiler, compiled by
the new compiler. If stage 3 isn't the same file as stage 2, something is
wrong: the compiler doesn't do what its source says, or depends on
something it shouldn't (an uninitialized value, the time, the order of
files on the disk...). That's how GCC is built too: `make bootstrap` builds
three stages and compares stages 2 and 3.

The whole build, from nothing (the kernel, hobc three times, and the
other ten programs), takes about 7 seconds.

### Even comments count

When I renamed `hobc1.hob` to `hobc.hob`, I added one line to its first
comment. Stage 1 then differed from the seed, in 9 places. Each was the
same instruction, one number higher:

```
seed:     li a0, 51
stage 1:  li a0, 52
```

These are line numbers. A panic prints "panic: index out of range, line
52", so every check the compiler emits carries the line it's for, and one
more comment line moves everything below it down by one. The code is the
same otherwise. A comment doesn't change what the compiler *does*, so the
next stage was the same as stage 1, and it still compiled itself into
itself.

## The seed

The assembly compiler is gone: 9,500 lines of assembly. Without it, what
compiles `hobc.hob` the first time? **A compiler kept in the repository**,
as bytes: [`seed/hobc`](../seed). That's how every self-hosting compiler
starts its build:

- **Go** was written in C until Go 1.5 (2015). Since then, building Go
  needs an older Go, the "bootstrap toolchain".
- **Rust** downloads the previous version of the Rust compiler, its
  "stage 0", and builds itself with it.
- **GCC** needs a C compiler to start with, often an older GCC, then builds
  its three stages.

When this step started, `seed/hobc` was exactly the `hobc1` that step 18's
assembly compiler built, byte for byte. Each time the seed changes, it's
replaced by a compiler that the previous seed built (more on that below).
So it's a chain, from the GNU assembler to today's seed.

The seed only has to be **able** to compile `hobc.hob`. It doesn't need to
be the latest compiler: stage 2 is built by stage 1, which is the latest.
Usually the seed doesn't change for many commits.

### The other programs

Only hobc is built in stages. Every other Hob program (`edit`, `wc`,
`tokens`...) is compiled by the hobc of stage 2, as before. The kernel and
`evil` are still assembled by the GNU assembler, on your computer: Hob has
no way to write a trap handler, or to break the rules on purpose.

## The language grows, in itself

Now the reward. Writing step 18, I had to write tables of numbers by hand,
because a global's value could only be a number:

```
op_assign_ops: [10]i64 = { 67, 68, 69, 70, 71, 72, 73, 74, 79, 80 };
//                         +   -   *   /   %   &   |   ^   <<  >>
```

The compiler has a name for every one of those numbers, `T_PLUS`... but
couldn't use them there. A feature that would have cost hundreds of lines
of assembly in two compilers is now about 20 lines of Hob, in one.

### The feature

A global's value can now be a constant's name, from any file
([`decl.hob`](../user/hob/decl.hob)):

```
stores: [4]i64 = { SB, SH, SW, SD };
```

Globals are read in `decl_pass`, after **every** constant, of every file,
has been read (`decl_first`). So any constant can be used, even one
declared further down. `parse_const_value`, which reads one value, gets a
parameter, `names`, and one more case:

```
    if names && tok.kind == T_NAME && !negative {
        g: *Global = find_global(tok.text);
        if g == null {
            tok_error("unknown name");
        }
        if g.kind != SYM_CONST {
            type_error(tok.text, 0, " isn't a constant: a global's value is written into the program file, before it runs", 0, tok.line, tok.col);
        }
        lex_next();
        return g.type, g.value;
    }
```

It gives the constant's own type, so the usual check applies:
`small: u8 = BIG;` with `const BIG: i64 = 300;` is "expected u8, found
i64". A constant's own value still has to be a literal: constants are
read first, file by file, in order, so one declared further down, or in a
file imported later, isn't known yet. (That's an exercise.)

New tests: a program that uses names in arrays, structures, pointers and
booleans, and five errors (a variable's name, an unknown name, a name of
the wrong type, a calculation, and a constant made from a constant).

### The chicken and the egg

Then the compiler uses it, in its own source:

```
loads_signed: [4]i64 = { LB, LH, LW, LD };       // 1, 2, 4, 8 bytes
loads_unsigned: [4]i64 = { LBU, LHU, LWU, LD };
stores: [4]i64 = { SB, SH, SW, SD };
```

and `make`:

```
python3 tools/hobbuild.py --hobc seed/hobc user/hobc.hob build/stage1/hobc ...
types.hob:89:26: error: expected a constant: a number, a character, true, false or null
make: *** [Makefile:138: build/stage1/hobc] Error 1
```

The source is right, but stage 1 is compiled by the **seed**, and the seed
doesn't know the feature. Its source is older than the feature. The
compiler can't use a feature until a compiler that has it exists. That's
the rule of every self-hosting language, and it takes two moves:

1. **Add the feature, without using it.** `make`: the seed compiles the
   new source fine, and stages 2 and 3 have the feature. Then `make seed`
   copies stage 2 to `seed/hobc`. Commit (with the tests).
2. **Use it.** `make` again: the new seed understands the names. `make
   seed` again, so that the seed is the compiler of this very source.
   Commit.

```
seed: $(HOBC)
	cp $(HOBC) seed/hobc
```

That's what the commits of this step do: "Step 19 (part 2)" has the
feature and a seed that knows it; "Step 19" uses it. Any commit's seed can
be built by the seed of the commit before.

Did using the names change the compiler? `{ SB, SH, SW, SD }` is the same
numbers as before: the data is the same. But `op_assign_ops` now takes
four lines instead of two, which moved the line numbers below it: 57
instructions changed, all of them `li a0, <line>`.

## Can you trust the seed?

`seed/hobc` is 122,008 bytes that nobody can read. Is it really the
compiler of `hobc.hob`, or could it be something else?

The fixed point doesn't prove it. In his Turing Award lecture,
*Reflections on Trusting Trust* (1984), Ken Thompson described an attack: a compiler binary that recognizes when it's compiling the
compiler, and adds itself back into the result, along with a backdoor
(his example: in the `login` program). The compiler's source is clean, yet
every compiler built from it is infected, and **it compiles itself into
itself**: the fixed point holds, with the backdoor inside. You can't find
it by reading the source, because it isn't in the source.

What protects us is the chain:
[`tools/seedcheck.py`](../tools/seedcheck.py) rebuilds it, from the
GNU assembler. It checks out step 18, where the compiler was still written
in assembly, and builds `hobc1` there: assembly that you can read,
assembled by the GNU assembler. Then, for each commit that changed the
seed, it puts the previous seed in and builds the compiler. That commit's
seed must be the previous one unchanged, or exactly the compiler built.

```bash
python3 tools/seedcheck.py
```

```
1e6140a: the assembly compiler builds hobc1 ... 121140 bytes
4de0bc5: Step 19 (part 1): hobc compiles itself, from a seed
    its seed: the previous one, unchanged; it builds this commit's hobc
8cf491e: Step 19 (part 2): constants' names in globals' values
    its seed: the hobc the previous seed built here (122008 bytes)
2edd8a4: Step 19: the compiler compiles itself
    its seed: the hobc the previous seed built here (122008 bytes)
seed/hobc comes from the sources, all the way from the GNU assembler.
```

You still trust the GNU assembler, QEMU and your computer, and Thompson's
point is that it never stops: they're programs too. But a backdoor would
now have to be in one of those, and it would have to recognize *our*
compiler, which they've never seen.

There's a second defense, which we used without saying so: **two
independent compilers**. In step 18, the assembly hobc and the Hob hobc1
were written separately, and compiled the same programs into the same
bytes. A backdoor in one wouldn't be in the other, so the outputs would
differ. David A. Wheeler turned that into a method, *Diverse
Double-Compiling* (2005): compile the compiler's source with a second,
unrelated compiler, then let the result compile the source again. If the
bytes match the compiler you have, the compiler you have is what its
source says.

## cmp

To see the fixed point inside hobby_os, it needs a way to compare files,
so there's a new program, [`cmp`](../user/cmp.hob), about 50 lines of
Hob:

```
hobby> cmp hobc hobc.old
the same (122008 bytes)
hobby> cmp primes hobc
they differ at byte 66
[exited with code 1]
```

Like `cmp` on Unix, it returns 0 if the files are the same, 1 if not, and
2 if something went wrong.

(`make newdisk` didn't put the programs' sources on the disk, only `make
run` did. It does now, so a fresh disk has `hobc.hob` and its parts.)

## Checking it

- `make` checks the fixed point each time it builds hobc: stage 3 must be
  stage 2.
- `make test`: 286 tests, with the compiler of stage 2.
- `python3 tools/seedcheck.py`: the seed's chain, from the GNU assembler.
- Inside hobby_os: `hobc hobc.hob`, then `cmp hobc hobc.old`.

`make test` no longer compares two compilers: there's only one now. The
`--hobc` and `--save` options of `tests/run.py` stay. For example,
`python3 tests/run.py --hobc seed/hobc` runs the tests with the seed.

## Try it

```bash
make newdisk
make run
```

```
hobby> cp hobc hobc.old
hobby> hobc hobc.hob
hobby> cmp hobc hobc.old
hobby> edit stmt.hob
```

Change an error message in `stmt.hob` ("expected a statement", say),
then `hobc hobc.hob`. That compiler is different now: `cmp hobc
hobc.old` says where. Then `cp hobc hobc.1`, `hobc hobc.hob` again, and
`cmp hobc hobc.1`: the same. Changing a message changed the program, but
the new compiler still compiles itself into itself.

**Always keep a copy** before compiling the compiler over itself: if the
new one is broken, `hobc` is the only compiler on the disk, and you'd
need `make newdisk` to get one back. That's the seed's job, at a larger
scale.

### Exercises

- **Constants from constants**: allow `const B: i64 = A;` when A is
  declared above B, in the same file or in a file already read. Which
  function changes, and what should the error say when A is declared
  further down? If the compiler's own source uses it, remember the two
  moves.
- **Break the fixed point**: make the compiler write something that
  depends on more than its input, for example the uptime (`uptime()`)
  into one byte of the program. Build: where does `make` stop, and why?
- **Trusting trust, harmlessly**: in `hobc.hob`'s `main`, if the source's
  name is `hello.hob`, print "hello was compiled by hobc" first. Build,
  `make seed`, remove the change from the source, build again. Is the
  message still there? Then stage 2 is built by a stage 1 compiled
  from clean source: why does the message disappear? What would
  Thompson's compiler have to do to survive that, and which line of
  `seedcheck.py` would catch it?

## Next

The compiler is written in Hob, compiles itself, and the language can
grow with a few lines of Hob instead of hundreds of assembly. The next
steps use that: a better code generator first. Remember `move_left`: 70
instructions where hand-written assembly takes 18. Keeping values in
registers instead of the stack will make every program smaller and
faster, the compiler included, which will then compile itself faster too.
