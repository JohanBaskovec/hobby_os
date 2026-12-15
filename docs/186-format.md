# Step 186: formatted strings

Step 119's Builder puts a text together piece by piece:

```
b.add("Ln ");
b.add_int(line);
b.add(", Col ");
b.add_int(column);
```

That works, but the text you want to see, "Ln 3, Col 11", is cut into
four lines, and you have to read them all to see its shape. Padding is
worse: top had its own `right`, `left` and `two` helpers to line its
columns up. Most languages let you write the shape once, with holes:

```
printf("Ln %d, Col %d", line, column);          // C
fmt.Sprintf("Ln %d, Col %d", line, column)      // Go
format!("Ln {}, Col {}", line, column)          // Rust
```

All three take any number of values. Hob functions can't: a function has
the parameters it says, no more (Hob has no variadic functions). So
std's `Format` takes the values one at a time, with a method each:

```
b: Builder = builder(room[..]);
f: Format = b.format("Ln {}, Col {}");
f.int(line);
f.int(column);
draw(b.text());                         // "Ln 3, Col 11"
```

The template says the shape; the lines after it fill it in order.

## Holes

The holes are Rust's and Python's braces, with a little of printf inside:

| Hole | 42 | -42 | "ab" |
|------|----|-----|------|
| `{}` | `42` | `-42` | `ab` |
| `{5}` | `   42` | `  -42` | `   ab` |
| `{-5}` | `42   ` | `-42  ` | `ab   ` |
| `{05}` | `00042` | `-0042` | `   ab` |
| `{x}` | `2a` | `ffffffffffffffd6` | `ab` |
| `{08x}` | `0000002a` | `ffffffffffffffd6` | `      ab` |

A width is "at least": a value longer than it is written whole, never cut.
Zeros go after the sign, as printf does: `-0042`, not `00-42`. A number
below 0 in hexadecimal is its 64 bits, as a u64 would be. `{{` and `}}`
write a brace, so `"{{}}"` is the text `{}`.

`f.int` writes a number, `f.str` a text, `f.char` one character. A
`Format` doesn't know the values' types from the template, as printf's
`%d` and `%s` claim to: the method says it, and the compiler checks the
method's parameter. `f.int("ab")` is a type error at compile time, where
`printf("%d", "ab")` is a wrong number at run time.

## Nothing to finish

A Format writes into a Builder, after what the Builder already has, and
it writes the template's text as early as it can:

```
b.format("Ln {}, Col {}")   writes "Ln "            and stops at a hole
f.int(3)                    writes "3, Col "        the value, and up to the next
f.int(11)                   writes "11"             and the rest: nothing
```

Each value goes in its hole and takes the template's text with it, up to
the next hole or the end. So once the last value is in, the whole text
is there: there's no `f.end()` to forget. A Format is four fields:

```
struct Format {
    b: *Builder,                        // where the text goes
    template: []const u8,
    at: i64,                            // the template's next character
    wrong: bool,                        // a value with no hole, a bad hole
}
```

`at` is always at a hole or at the end, so a value doesn't search: it
reads the hole at `at` (`_hole`), writes itself padded (`_fill`), and
copies text up to the next `{` that isn't `{{` (`_literal`). `_hole`
and `_fill` take a `_Hole` that `_hole` reads into: the width, and left,
zero and hex. The names start with `_`, so they're std's own (step 82).

The Builder still does the writing, so a Format can't write past its
room either: what doesn't fit is cut, and `b.cut` says so.

## When it doesn't match

The template and the values can disagree, and only at run time:

- a value with no hole left for it: it isn't written;
- a hole with no value: the text stops before it;
- a hole that can't be read, like `{what}`: it's skipped, and the value
  that came for it with it.

None of these stops the program: the text is wrong, not the memory, and
the Builder never writes past its room. But `f.done()` says if all went
right: every hole filled, each value had one, each hole read. A test can
check it, as the step's test does for each of the three.

## top, again

top (step 150) draws its screen with a Builder, and had three helpers to line
up its columns: `right`, `left`, and `two` for the clock's two digits.
Now a row is two templates:

```
f = t.format("{5}{4}");
f.int(p.pid);
f.int(p.nice);
percent(&t, busy[order[r]]);
f = t.format("{7}K  {-10}{}\x1b[K\n");
f.int(p.memory);
f.str(state_name(p.state));
f.str(process_name(p));
```

and the top line one:

```
f: Format = t.format("top: {} processes, up {}:{02}:{02}, CPU {}%     q: quit, s: {}\x1b[K\nharts:");
```

`two` is now `{02}`. `left` is `{-10}`. What's left of `right` is
`percent`: a CPU share not measured yet is a `-` with no `%`, a choice
no template makes for you. The screen is the same, character for
character; tests/shell.py's top test checks it as it did.

## The test

tests/programs/std_format.hob fills each kind of hole, puts a Format after
text already in a Builder, writes a template with no holes and one with
braces, gives a value too many, leaves a hole empty, gives a hole that
can't be read, and fills a Builder too small, which cuts the text.

## Exercises

1. Add `{+}`: a + in front of numbers from 0 up, as printf's `%+d`.
2. Add `f.float(x: f64, digits: i64)`. Why does std not have it, and where
   does `format_float` live?
3. A hole could name its value's place: `{1} {0}` puts them the other way
   round, which translations need. What would a Format have to keep to
   allow it, when it writes the text as early as it can now?
4. Make a hole's width come from a value: `{*}` takes `f.int(width)` and
   then the value, as printf's `%*d` does.
