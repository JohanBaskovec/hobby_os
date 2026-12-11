# Step 10: The lexer

**Goal:** the first part of the Hob compiler. The **lexer** reads source
code and cuts it into **tokens**, the words of the language: names,
numbers, keywords, symbols. A small program, `tokens`, shows what it finds.

**Code:**
[`user/hob/lexer.s`](../user/hob/lexer.s) (the lexer),
[`user/hob/tokens.inc`](../user/hob/tokens.inc) (the kinds of tokens),
[`user/tokens.hob`](../user/tokens.hob) (the tool that prints them;
in assembly until step 17: `git show c8abca3:user/tokens.s`),
[`user/hello.hob`](../user/hello.hob), [`user/wc.hob`](../user/wc.hob) and
[`disk/tour.hob`](../disk/tour.hob) (Hob source to try it on)

> **Since step 19**, the compiler is written only in Hob. The assembly
> compiler this lesson describes was translated into Hob, function for
> function and with the same names, in steps 17 and 18
> ([`user/hob/`](../user/hob)), then removed. Its files are in this step's
> commit (see the README), and until step 18: for example
> `git show 1e6140a:user/hob/expr.s`.

## What you'll see

```
hobby> tokens hello.hob
1:1       keyword   import
1:8       string    "std"  (3 bytes)
1:13      symbol    ;
3:1       keyword   fn
3:4       name      main
3:8       symbol    (
3:9       name      args
3:13      symbol    :
3:15      symbol    [
3:16      symbol    ]
3:17      name      u8
3:19      symbol    )
3:21      symbol    ->
3:24      name      i64
3:28      symbol    {
4:5       name      print
4:10      symbol    (
4:11      string    "Hello from Hob!\n"  (16 bytes)
4:30      symbol    )
4:31      symbol    ;
5:5       keyword   return
5:12      number    0
5:13      symbol    ;
6:1       symbol    }
7:1       end
24 tokens
```

Each line is one token: where it starts (line:column), what kind it is, and
its text. The spaces, the newlines and the indentation are gone.

And when something's wrong:

```
hobby> tokens oops.hob
...
oops.hob:2:5: error: a number can't start with 0 (Hob has no octal: write 17, not 017)
```

## Why cut the text into tokens first?

A compiler has two very different jobs:

1. **Reading characters**: is `<=` one symbol or two? Where does `count`
   end? Is `0x2a` a number? What do the spaces and comments mean (nothing)?
2. **Understanding structure**: `if` is followed by a condition, then a
   block; `a + b * c` multiplies first.

Mixing them makes both harder. So almost every compiler splits them: the
**lexer** does job 1 and hands the next stage, the **parser**, a clean
stream of tokens. The parser never sees a space or a comment, and never
wonders whether `<` is followed by `=`: it gets `<=` as one token.

The same split exists in human reading: you see words, not letters. A
sentence's grammar is about words.

## Tokens

The lexer recognizes these kinds (numbered in
[`tokens.inc`](../user/hob/tokens.inc)):

| Kind | Examples | Number |
|------|----------|--------|
| end of file | | 0 |
| name | `main`, `i64`, `in_word`, `_` | 1 |
| number | `42`, `0x2a`, `0b101010`, `1_000_000` | 2 |
| character | `'a'`, `'\n'`, `'\x41'` | 3 |
| string | `"Hello\n"` | 4 |
| keywords | `fn` `struct` `const` `import` `if` `else` `while` `for` `in` `return` `break` `continue` `true` `false` `null` `as` | 16-31 |
| symbols | `(` `)` `{` `}` `[` `]` `,` `;` `:` `.` `..` `->` `=` `==` `!=` `<` `<=` `+` `+=` `<<` `<<=` `&&`... | 48-90 |

The numbers are grouped in ranges, so "is it a keyword?" is a single
comparison: `16 <= kind <= 31`.

Two things that may surprise you:

- **`i64` is a name, not a keyword.** Type names are looked up like any
  other name: `i64` is a type the compiler knows from the start, `Point` is
  one a `struct` declared. Treating both the same way keeps the lexer
  simple, and the parser will know a type is expected from the context
  (after `:`, after `->`...).
- **`-1` is two tokens**: `-` and `1`. If the lexer made `-1` a number,
  `x-1` would become `x` followed by the number `-1`, which is nonsense.
  Whether a `-` means "minus" or "negative" depends on what comes before
  it, and that's the parser's job.

## How the lexer works

The compiler asks for one token at a time: `lex_next` reads the next token
and puts it in a few variables (`tok_kind`, `tok_start`, `tok_len`,
`tok_value`, `tok_line`, `tok_col`). Then the compiler looks at it, and
asks for the next one. The lexer never builds a list of all the tokens:
the compiler is single-pass (see [the design](language.md)), so a token is
used and forgotten.

`lex_next` does two things:

**1. Skip what doesn't matter:** spaces, tabs, `\r` (from files written on
Windows, whose lines end with `\r\n`), newlines (counting them, for the line
numbers), and comments: `//` skips to the end of the line.

**2. Look at the first character**, which decides what the token is:

| First character | The token is |
|-----------------|--------------|
| a letter or `_` | a name, or a keyword |
| a digit | a number |
| `'` | a character |
| `"` | a string |
| anything else | a symbol (or an error) |

This only works because the language was designed for it: a name can't
start with a digit (so `2x` can't be a name), and every symbol starts with a
character that can't start anything else. Most languages follow these rules
for exactly this reason.

### Names and keywords

Read letters, digits and `_` as long as they come. Then look the word up in
the **keyword table**: if it's there, the token is that keyword; otherwise
it's a name. That's simpler than trying to recognize keywords while
reading: `format` starts like `for`, `iffy` like `if`.

The table is a list of entries: the kind, the length, the characters.

```
keywords:
    ENTRY   T_FN, "fn"
    ENTRY   T_STRUCT, "struct"
    ...
```

`ENTRY` is an assembler **macro**: a shortcut that expands into
`.byte T_FN, 2` followed by `.ascii "fn"` (the assembler computes the
length itself). Comparing the lengths first rejects most entries at once.

### Numbers

A number starts with a digit. If it's `0x`, the digits are hexadecimal; if
`0b`, binary; otherwise decimal. Then, for each digit:

```
value = value * base + digit
```

`_` is skipped, so `1_000_000` is easier to read than `1000000`.

Three checks keep numbers honest:

- **Too big:** a number must fit in 64 bits. Before multiplying, the lexer
  checks that `value * base + digit` won't go past 2^64 - 1, which is the
  same as checking `value > (2^64 - 1 - digit) / base`. (Checking *after*
  would be too late: the result would already have wrapped around to a
  small number.)
- **No octal:** in C, `017` means 15, because a leading 0 means octal
  (base 8). It's a classic trap. Hob has no octal, and doesn't silently
  read `017` as 17 either: it's an error, so nobody coming from C gets
  surprised.
- **Nothing glued on:** `12abc` or `0b102` is an error, not the number 12
  followed by the name `abc`.

The `tokens` tool shows the value when it's written differently:
`0xff_ff = 65535`.

### Characters and strings

A character literal like `'a'` is a number: the byte's value (97). A
string like `"Hi\n"` is a sequence of bytes. Both understand **escape
sequences**, for the characters you can't type directly:

| Escape | Byte |
|--------|------|
| `\n` | newline (10) |
| `\t` | tab (9) |
| `\r` | carriage return (13) |
| `\0` | zero |
| `\\` `\'` `\"` | the character itself |
| `\x41` | any byte, as two hexadecimal digits (here `A`) |

So the program's string isn't the text in the source: `"a\tb"` is 6
characters in the source, but 3 bytes in the program. The lexer
**decodes** it: it writes the real bytes into a separate area and gives
the compiler their address (`tok_value`) and length (`tok_value_len`).

Where does that area come from? A decoded string is never longer than its
source text (an escape is at least 2 characters for 1 byte, and the quotes
disappear). So all the strings of a file, decoded, fit in an area the size
of the file. `lex_load` asks for that much memory once, and the lexer never
needs an allocator.

A string must end on its own line. Otherwise, one forgotten `"` would make
the rest of the file a string, and the error would show up hundreds of
lines later, far from the real mistake.

### Symbols: the longest match wins

When the lexer sees `<`, it could be `<`, `<=`, `<<` or `<<=`. The rule
used by almost every language is called **maximal munch**: take the
longest symbol that matches. So `a<<=b` is `a`, `<<=`, `b`.

The symbol table lists the longest symbols first: `<<=` before `<<`, `<<`
before `<`. The lexer tries the entries in order and takes the first that
matches, which is then automatically the longest.

Maximal munch is simple, but it has a famous victim: in C++,
`vector<vector<int>>` used to be an error until 2011, because `>>` was read
as a shift. Hob has no `<...>` generics, so the problem doesn't arise.

### The end of the file

`lex_load` reads the file and puts a **0 byte after it**:

```
[ the source ][ 0 ][ room for the decoded strings ]
```

This is a **sentinel**: a value that marks the end, so the loops never need
to compare their position with the file's length. Every loop already stops
at a character it doesn't expect, and 0 is never expected. The lexer only
checks at the very end: a 0 at the end of the source is the end of the
file, a 0 anywhere else is an error.

Looking one character ahead (for `//`, `<=`...) is also safe: at worst it
reads the 0.

### Lines and columns

The lexer counts lines as it skips them, and remembers where the current
line starts. A token's column is then `its position - the line's start +
1`. Every token carries its line and column, so the later stages can point
at the right place too.

## Errors

The message has the format `file:line:column: error: message`, the one
GCC and Clang use. Many editors and terminals understand it: they can jump
straight to the line.

The lexer **stops at the first error**. Real compilers try to recover and
report several errors at once, which is hard to do well (one mistake often
causes a cascade of meaningless messages after it). For us, fixing one
error at a time is fine: compiling takes a fraction of a second.

Here are the errors it detects:

| Source | Message |
|--------|---------|
| `x = 5 @ 3;` | this character can't start anything in Hob |
| `017` | a number can't start with 0 (Hob has no octal...) |
| `18446744073709551616` | this number doesn't fit in 64 bits |
| `0x` | a number needs at least one digit after 0x or 0b |
| `12abc`, `0b102` | this isn't a digit of the number |
| `''` | '' is empty... |
| `'ab'` | a character literal holds one character... |
| `'a` | this character literal has no closing ' |
| `"no end` | this string has no closing " on its line |
| `"\q"` | unknown escape... |
| `"\x4g"` | \x needs two hexadecimal digits... |

## A program in two parts

Until now, each program was one file, linked with `lib.s`. The compiler
will be big, so it's split into parts in [`user/hob/`](../user/hob/). The
lexer is the first one. `tokens` is linked from three object files:

```
build/user/lib.o  +  build/user/tokens.o  +  build/user/hob/lexer.o
```

The lexer's functions and variables are marked `.global`, so `tokens.s`
can call `lex_next` and read `tok_kind`; the linker connects the names.
The token numbers are in `tokens.inc`, included by both, so they always
agree. The compiler, in the next step, will link the same `lexer.o`.

## Try it

```bash
make run
```

- `tokens hello.hob`, then `tokens wc.hob`: the Hob version of our `wc`
  program, 169 tokens.
- `tokens tour.hob`: every kind of token, with numbers in all bases and
  strings full of escapes. Look at the `= 65535` values and the decoded
  string lengths.
- Write your own: `edit test.hob`, type some Hob (or anything), save, quit,
  `tokens test.hob`.
- Make mistakes on purpose: `x = 017;`, `"no end`, `'ab'`, `5 @ 3`. The
  error message gives the line and column.
- `tokens hobbyfs.txt`: English text cut into tokens. Words become names,
  `0xFFFF` becomes 65535, `=` and `:` are symbols... until line 10, where a
  quotation starts with `"` and goes on to the next line: for the lexer,
  that's a string with no end.

### Exercises

- **Block comments:** add `/* ... */`. Watch out for line counting inside
  them, and for a comment that never ends.
- **More escapes:** `\e` for the escape character (27), handy for terminal
  sequences like those of the editor.
- **A faster keyword search:** sort the table, or pick the entries by
  first letter. (With 16 keywords, the simple loop is fast enough, but a
  real compiler with hundreds of names would care.)
- **Count lines of code:** a tool that prints how many lines contain at
  least one token, ignoring blank lines and comment-only lines.

## Next

Step 11: **expressions**. The parser reads `a + b * 2` with the right
precedence, and the compiler starts producing RISC-V machine code: its
first runnable Hob programs.
