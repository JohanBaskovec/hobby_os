# Step 76: namespaces

**Goal:** two files can declare the same name, and `io.print` says which
one: io.hob's. A plain `print` is this file's own, or else the one other
file's that has it. When several files have it, the compiler asks which.

## One table for every file

Until now, a name was global across all the files of a program. std.hob
declares `print`, so your program couldn't:

```
import "std";
fn print(x: i64) {}
```
```
std.hob:61:4: error: this name is already declared in redefine_std.hob
```

That's fine for a small program, but every library takes names away from
every other: `lexer.hob` and an assembler's `lexer.hob` couldn't both have
a `next`, and a library can't have a helper called `fail` if any other
library has one too. Each name must be unique in the whole program, a
little like in C, where libraries prefix theirs: `png_read`, `zlib_read`.

The language design ([language.md](language.md#later)) left this for
later: "`import "io";` then `io.print(...)`".

## Each file's own

The fix is in hobc's table of globals (`symbols.hob`). An entry already
knew its file (`file`, for the error above). A name is
now declared once *per file*: sym_add_global only complains if the
current file has it, or if it's built in (`syscall`, `size_of`...).

The table is a hash table, from a name to its entry. Two entries with
the same name share a slot: the newest one is in the slot, and it links
to the one before it, `same`:

```
struct Global {
    ...
    same: i64,              // the entry of the same name in another file,
                            // declared before: its index + 1 (0: none)
}
```

Then a plain name is looked up from the current file:

```
fn find_global(name: []const u8) -> ?*Global {
    n: i64 = global_slots[text_slot_global(name)];
    other: ?*Global = null;
    others: i64 = 0;
    while n != 0 {                  // Each file's, newest first.
        g: *Global = &globals[n - 1];
        if g.file == lex_file || g.file == -1 {
            return g;
        }
        other = g;
        others += 1;
        n = g.same;
    }
    if others != 1 {
        return null;
    }
    return other;
}
```

The current file's own first, or a built-in. Else, if exactly one other
file has the name, it's that one: everything that compiled before still
compiles the same, since there was never more than one. Only when two
files have it, and the current file doesn't, is a plain name not enough:

```
ambiguous_name.hob:5:11: error: this name is declared in lib_left.hob and in lib_right.hob: say which, lib_left.name or lib_right.name
    print(name());
          ^
```

And inside std.hob, `print` is std's, even if your program has one: std's
calls of print call std's. That's the point: a library works the same
whatever names the program around it uses.

## io.print

To say which, a file's name, a dot, then the name: `lib_left.name()`. The
file's name is the name it's imported by, without a folder and without
".hob": `import "io";` and `io.print`.

Where does that go in the compiler? A dot already means two things after
a name: a field (`p.x`) and a type's method or value (`Point.sum`,
`Color.red`). Every place that reads a name would have to learn a third.
Instead, the lexer reads `io.print` as ONE token: a name, `print`, with
the number of its file, `in_file`:

```
struct Token {
    ...
    in_file: i64,           // io.print: one name, print, of the file io.hob:
                            // its number + 1 (0: a plain name; step 76)
}
```

Then the places that look a token's name up use `tok_global()` instead of
`find_global(tok.text)`: for a token with a file, it looks in that file
only (`find_in_file`). Everything else stays as it was. `lib_right.Point`
is a type, `lib_right.Point { x: 3, y: 4, z: 5 }` a value,
`lib_right.Color.red` an enumeration's value, `lib_right.name` a
function's address: compile_name sees a name, `Point`, `Color`, `name`,
and continues as before.

But when is `io.` a file's name? `p.x` with a variable `p` is a field,
even if there's a `p.hob`. Only the compiler knows what `p` is, and the
lexer is used by the `tokens` program too, without the compiler. So the
compiler gives the lexer a function to ask, step 63's function values:

```
lex_qualify: fn([]const u8) -> i64 = null;
```

```
fn qualify(name: []const u8) -> i64 {
    if find_local(name) != null || global_slots[text_slot_global(name)] != 0 {
        return 0;
    }
    return lex_namespace(name) + 1;
}
```

A variable or a global of that name wins; otherwise, a file of that name
makes it a file's name. In `namespaces.hob`:

```
fn shadow() -> i64 {
    std: lib_left.Point = lib_left.Point { x: 40, y: 2 };
    return std.x + std.y;           // 42: std is a Point here
}
```

(When the compiler only skims a function's body, in its first pass, it
doesn't know the locals yet. The tokens it reads then only count how
often each name is used, to choose the registers.)

A NEW name can't have a file's name: `std.x: i64 = 3;` is an error. You
declare your own names; another file's are its.

## main

One name stays special: `main`. The program's is the main file's:
`find_in_file("main", 0)`. A library can have a function called main now;
it's just a function.

## Stack traces

A panic's trace (step 68) already writes each function's file next to
its name, `name, lib_left.hob:` and its line: two `name`s were never
confused there.

## Tests

- `programs/namespaces`, with `programs/lib_left.hob` and
  `programs/lib_right.hob`, which declare the same constant, global,
  structure (of different sizes), methods, enumeration and functions:
  each file's own, from inside it and from the program, a function and a
  type of only one file without its name, std's `print` hidden by the
  program's, a variable called `std`, a local hiding two files' globals.
- `errors/ambiguous_name`: a name two files have.
- `errors/not_in_file`: `lib_left.nothing()`.
- `errors/new_name_qualified`: `std.x: i64 = 3;`.
- `errors/redefine_std` is gone: it's allowed now.
  `errors/redefine_builtin` says "built in".

hobc's own files, compiled by the seed compiler, don't use `io.print`:
they must compile with a hobc from before this step.

## Try it

```
make run
hobby> hobc namespaces.hob
```

with two files of your own, `a.hob` and `b.hob`, each with a `fn hi()`,
and `a.hi(); b.hi();` in it.

### Exercises

- **Private names**: `fn _helper()` (or a `pub` on the others): a name
  only its own file can use. Where does tok_global check?
- **Only what you import**: a file sees the names of every file of the
  program, even those it didn't import. Make `io.print` need `import
  "io";` in this file. (decl_import sees which file imports which.)
- **import as**: `import "lexer" as lx;`, for a long name or two files
  with the same name in different folders.
- **Shared libraries**, again: with namespaces, two programs' std.hob
  code is the same bytes. What else differs between them?

## Next

Step 77: `f32`, floats in 4 bytes.
