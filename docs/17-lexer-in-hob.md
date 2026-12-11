# Step 17: The compiler in Hob, part 1: the lexer

**Goal:** start rewriting hobc, the Hob compiler, in Hob itself. The first
part is the lexer, the part that cuts source code into tokens (step 10). It
gets its own test right away: `tokens`, the tool that prints a file's
tokens, is rewritten in Hob with it, and prints exactly what the assembly
version printed, for every file.

**Code:**
[`user/hob/lexer.hob`](../user/hob/lexer.hob) (the lexer: 553 lines,
from 895 of assembly), [`user/tokens.hob`](../user/tokens.hob),
[`tests/tokens/`](../tests/tokens) (new tests), [`tests/run.py`](../tests/run.py),
[`tools/hobbuild.py`](../tools/hobbuild.py) and the
[`Makefile`](../Makefile) (a program in Hob can import parts of the
compiler)

## What you'll see

Nothing new, and that's the point:

```
hobby> tokens hello.hob
1:1       keyword   import
1:8       string    "std"  (3 bytes)
1:13      symbol    ;
...
```

`tokens` is now a Hob program, built inside hobby_os from `tokens.hob` and
`lexer.hob`, which are both on the disk. The assembly versions are gone.

## Why rewrite the compiler

The compiler is 9,500 lines of assembly. Every feature added to Hob costs
hundreds of them: `struct` alone (step 15) was 700. Written
in Hob, the same compiler would be a third of the size, with every index
checked. And once it **compiles itself**, a new feature can be used to write
the compiler from the next version on. That's **self-hosting**: C, Go, Rust
and Zig all compile themselves.

It takes three steps:

| Step | What | How we know it works |
|------|------|----------------------|
| 17 | the lexer, and `tokens` | `tokens` prints the same as before, for every file |
| 18 | the whole compiler, compiled by the assembly one | it writes **the same bytes** as the assembly compiler, for every test |
| 19 | the compiler compiles itself | compiled by itself, it's still the same bytes |

### The rule: a translation, not a new compiler

The Hob compiler is a **translation** of the assembly one: the same files,
the same functions with the same names, doing the same things in the same
order. Not because the assembly design is the best one, but because then
**the assembly compiler is the test**. Compile any program with both: if
the two outputs differ by a single byte, one of them is wrong, and the
first different byte says where to look. No expected output needs writing,
and every Hob program ever written becomes a test.

Improvements come after step 19, in Hob. Until then **the language is
frozen**: a feature added now would have to be written twice, in both
compilers.

## The lexer, translated

Most of it is a line-by-line translation, much shorter: `find_keyword`, 25
lines of assembly, is now 8. A few things changed shape.

**A token is a structure.** The assembly kept the current token in seven
variables, `tok_kind`, `tok_start`, `tok_len`... placed one after the other
in memory, so that `copy7` could copy them all for `lex_peek`. Hob has a
structure for that:

```
struct Token {
    kind: i64,              // T_NAME, T_NUMBER, T_FN, T_LBRACE...
    text: []const u8,       // its text, in the source
    value: i64,             // a number or a character: its value
    bytes: []const u8,      // a string: its bytes, escapes decoded
    line: i64,
    col: i64,
}

tok: Token;                 // the current token
```

The start and length are now one slice, `tok.text`, and the decoded bytes
of a string another, `tok.bytes`. Copying a token is field by field
(`copy_token`): a structure can't be copied whole, in the frozen language.

**Positions instead of addresses.** The assembly walked through the source
with a pointer, `s0`. Now the source is a slice, `lex_src`, and the
position an index into it. As before, a 0 is put after the source, so the
lexer can read `src[pos + 1]` without checking the length first: it reads
the 0 and stops. But every read is still checked: a mistake that would
have read past the end now stops with a panic and a line number.

**The tables.** The assembly had a table of keywords and one of symbols:
each entry a kind, a length and the text. The first try in Hob was two
arrays side by side, kinds and texts:

```
symbol_kinds: [43]i64 = { T_SHL_ASSIGN, T_SHR_ASSIGN, T_DOTDOT, ... };
```

hobc refused it:

```
lexer.hob:117:5: error: expected a constant: a number, a character, true, false or null
```

A global's value must be written with literals: `T_SHL_ASSIGN` is a
constant's name, not a literal. That's a limit of the frozen language. But
the kinds are numbered in a row, 16 to 31 for keywords, 48 to 90 for
symbols, so the kind can be the position in the array:

```
symbol_texts: [43][]const u8 = {
    "(", ")", "{", "}", "[", "]", ",", ";", ":", ".", "..", "->", ...
};                                      // kind = T_FIRST_SYMBOL + position
```

The assembly table listed the longest symbols first, `<<=` before `<<`
before `<`, so the first match was the longest one. Ordered by kind, that's
no longer true, so the lexer tries all 43 symbols and keeps the **longest**
one that matches. That's the same rule as before, "longest match" (or
"maximal munch"), written down directly instead of through the table's
order.

**Numbers in `u64`.** A number's value is checked for overflow while it's
read: it's too big if `value > (2^64 - 1 - digit) / base`. That needs
unsigned division (`divu`), which Hob does for `u64` values:

```
value: u64 = 0;
...
if value > (0xffff_ffff_ffff_ffff - digit) / base {
    lex_error("this number doesn't fit in 64 bits", start);
}
```

**Two results.** `read_escape` returns the byte's value and the position
after the escape: two results, as in the assembly (`a0`, `a1`).

### What `tokens` needed

`tokens` printed values with the assembly library's `print_dec`, which
treats numbers as unsigned: `0xffff_ffff_ffff_ffff` is
18446744073709551615. `print_int` would say -1. So `tokens.hob` has a
small `print_unsigned`, the same algorithm as `print_int`, with `u64`
arithmetic.

## Checking it

Before removing the assembly `tokens`, both versions ran on **every Hob
file of the project**: the tests, the programs, the lexer itself, 146
files, then 28 files made to hit each corner (every error message, the
biggest number, `\x` at the end of the file, a 0 byte, `\r\n` line
ends...). The outputs were identical, character for character.

Those 28 files, and `tour.hob`, became a new kind of test, in
[`tests/tokens/`](../tests/tokens): each one runs `tokens NAME.hob`. Their
expected outputs were made by the **assembly** `tokens`, before it was
removed, so the tests keep checking that the Hob lexer reads files exactly
the way the old one did.

```bash
make test
```

```
Running 280 tests...
280/280 passed
```

One detail in [`tests/run.py`](../tests/run.py): Python reads text files
turning `\r\n` into `\n`, which would have changed the test about `\r`
before it reached hobby_os. It now reads and writes them exactly as they
are (`newline=""`).

### Building a program from several files

`tokens.hob` starts with `import "lexer";`, so
[`tools/hobbuild.py`](../tools/hobbuild.py) now takes the files a program
imports, to put them on the disk next to it. The [`Makefile`](../Makefile)
says which:

```
$(BUILD)/user/tokens: user/hob/lexer.hob
```

`lexer.hob` goes on hobby_os's disk too, so `tokens` can be rebuilt there:
`hobc tokens.hob`.

## Try it

```bash
make run
```

```
hobby> tokens tour.hob
hobby> edit lexer.hob
hobby> hobc tokens.hob
```

- Change a message in `lexer.hob`, such as "this character can't start
  anything in Hob", rebuild `tokens` inside hobby_os, and run it on a file
  containing an `@`.

### Exercises

- **Constants in tables**: make hobc accept constants' names in a global's
  value. Which compiler should you change, now that there are two? (Both,
  until step 19; after it, only one.)
- **Counting**: write a program that imports `lexer` and prints how many
  names, numbers, keywords and symbols a file has, and its longest name.

## Next

Step 18: the rest of the compiler in Hob, the types, the names, the
declarations, the expressions and statements, and the machine code, until
it writes the same bytes as the assembly compiler for every test.
