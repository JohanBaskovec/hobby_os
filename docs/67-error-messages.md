# Step 67: error messages that show the line

**Goal:** an error shows the line it's on, with a `^` under the column.
And hobc reports several errors in one go when it can, instead of
stopping at the first.

Until now, an error was one line:

```
t.hob:11:14: error: expected i64, found u8
```

Then you opened the file, went to line 11, and counted 14 characters.
GCC, Clang and rustc show the line instead, and now so does hobc:

```
t.hob:11:14: error: expected i64, found u8
    n: i64 = small;
             ^
```

## The line, and the caret

`report_error` (`lexer.hob`) has the file's name, the line and the column.
The lexer has the file's source in memory, all of it (`lex_src`). So finding the line is a loop from the start, counting `\n`s:

```
start: i64 = 0;
n: i64 = 1;
while n < line && start < end {
    if lex_src[start] == '\n' {
        n += 1;
    }
    start += 1;
}
```

Going through the whole file to find a line sounds slow, but it only
happens when there's an error, and counting the newlines of a 100 KB
file takes a few hundred thousand instructions: milliseconds. Keeping each line's start in a
table, for the rare error, would cost every compilation its memory.

Then the line, as it is, and under it as many spaces as columns before
the error, and a `^`. With one exception: a **tab** gets a tab under it.
A tab's width depends on the terminal, so the only way to be right below
is to do the same thing as the line above:

```
caret_tab.hob:3:10: error: this number doesn't fit in u8
	x: u8 = 1000;
	        ^
```

An error with no line to show (at the end of the file: "there's no main
function", a `}` missing at the end) prints just the message.

## A missing `;`

```
    ok: i64 = 2
    return 0;
```

hobc finds out that the `;` is missing when it reads the next token,
`return`, and that's where the error was: line 13, under `return`. True,
but the mistake is on line 12. Now the lexer remembers where the token
before ends (`prev_line`, `prev_end`, set by `lex_next`), and
`expect(T_SEMICOLON, ...)` reports there:

```
several_errors.hob:12:16: error: expected ;
    ok: i64 = 2
               ^
```

## Several errors

A compiler that stops at the first error makes you compile once per
mistake. One that goes on has a problem: after an error, what does it
know? A C compiler that misses a `}` can report 100 errors, 99 of them
caused by the first, because everything after is read wrong.

The cure is to go on only when it's safe. In hobc, most errors are of
two kinds:

- **What's being read doesn't fit the grammar** (`expected ;`, `unknown
  name`, a `}` missing): the compiler doesn't know where it is any more.
  These stop it, as before: `report_error`, `-> !` (step 66).
- **What's read is fine, but its types aren't**: `expected i64, found
  u8`, `this number doesn't fit in u8`, `null can't be a *P`, `this
  pointer can be null`, `mismatched types`, a comparison or a conversion
  that doesn't work. The compiler knows exactly where it is, and what the
  code should have been. These are **noted** (`note_error`): printed,
  counted, and the compiler goes on as if the types were right.

At the end of the compilation, `errors_stop()` exits with code 1 if
anything was noted: no program is written. The types of the code it
generated after an error were wrong, but nobody runs it.

```
several_errors.hob:5:14: error: this pointer can be null (?*P): check it first (if p != null { ... }) or convert it (p as *T)
    return p.x;
             ^
several_errors.hob:8:17: error: this number doesn't fit in u8
    small: u8 = 300;
                ^
several_errors.hob:9:18: error: expected bool, found a number
    flag: bool = 1;
                 ^
...
several_errors.hob:12:16: error: expected ;
    ok: i64 = 2
               ^
```

### One error per line

Even type errors cause others:

```
c: i64 = a + b;         // a: u8, b: i64
```

`a + b` is an error (`mismatched types: u8 and i64`). What's its type?
hobc goes on with the left one, `u8`, and then `c: i64 = <a u8>` is an
error too. It's the same mistake, said twice.

So hobc reports **one error per line**, the first. A second one on the
same line is almost always caused by the first. If it's an error that
stops the compiler, it stops it without a word: it would only repeat the
first. That rule also takes care of an error reported twice because the
compiler went through the code twice (a function compiled again when a
branch is too far: step 23).

After 20 errors, hobc stops: `hobc: too many errors: stopping here`.
Twenty screens of errors help nobody.

### What stays `-> !`

Step 66 made `report_error` and `type_error` never return, and the
narrowing counts on it:

```
f: ?*Field = find_field(owner, tok.text);
if f == null {
    type_error("", type, " has no field with this name", 0, tok.line, tok.col);
}
emit_add_imm(A0, f.offset);         // f isn't null: type_error didn't return
```

If that error only noted the problem and went on, `f.offset` would read
through a null pointer. The compiler says so: with `type_note` there,
`f.offset` doesn't compile. So the errors that stay "stop" are exactly
those after which the compiler has nothing to go on with, and the
compiler checks the choice.

## Testing

All 244 tests whose output has an error show the line and the caret now:
their `.expect` files were made again, and each one compared with the
old one: the same, plus the two lines under each error. (A program could
do the comparison: there are too many to read.) `defer_semicolon`'s
error moved up a line, after `defer f()`; `maybe_in_loop` gets a second
error, on the next line, which is a real one. New: `several_errors`
(five type errors and a missing `;`), `caret_tab` (a tab before the
error), `too_many_errors` (25: it stops at 20).

## The cost

hobc: 170 168 bytes, 172 072 now. Nothing at all when there's no error.

| | |
|---|---|
| `lexer.hob` | `show_error`: the line and the caret; `note_error`, `errors_stop`, one error per line; `prev_line`, `prev_end` |
| `types.hob` | `type_note`; `check_implicit` notes its errors |
| `expr.hob` | `mismatched`, `cant_compare`, `cant_convert`, `not_maybe` note; `expect` and the missing `;` |
| `hobc.hob` | `errors_stop()` before anything is written |

## Try it

```
make run
hobby> edit t.hob
```

```
import "std";
fn main() -> i64 {
    count: u8 = 256;
    name: []const u8 = 42;
    print("hello\n")
    return 0;
}
```

```
hobby> hobc t.hob
t.hob:3:17: error: this number doesn't fit in u8
    count: u8 = 256;
                ^
t.hob:4:24: error: expected []const u8, found a number
    name: []const u8 = 42;
                       ^
t.hob:5:21: error: expected ;
    print("hello\n")
                    ^
```

(Make line 5 `print_int(count)` without the `;`: the `u8` where an
`i64` goes is the line's error, and hobc stops there, without a word
about the `;`. One error per line.)

### Exercises

- **Going on after a syntax error**: skip to the next `;` or `}`, and
  start a new statement there ("panic mode", in the books). What would
  hobc's state need (the temporaries, the scopes, the narrowings) to be
  right after the skip?
- **Did you mean...**: for `unknown name`, find the closest name in the
  tables (the fewest letters to change: the Levenshtein distance) and
  suggest it.
- **Standing out**: the screen of step 31 knows reverse video
  (`\x1b[7m`, and `\x1b[0m` to stop). Make the `^` stand out. What
  happens with `hobc t.hob > log`?

## Next

Step 68: a panic shows the calls that led to it.
