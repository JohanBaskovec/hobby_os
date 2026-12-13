# Step 82: private names, and import ... as

**Goal:** two things step 76's namespaces left out.

```
fn _helper(x: i64) -> i64 { ... }       // only this file can use it

import "lexer" as lx;                   // lx.read_token(): lexer.hob's
```

A name that starts with `_` is its file's own. Other files don't see it:
a library's helpers stay its business, and two files can each have a
`_helper` without anyone having to say which. And `import ... as` gives a
file a shorter name, or a different one, in the file that says it.

## Every name was everyone's

Since step 76, each file has its own names, and `io.print` says whose. But
every name of every file can be used by every other file. A library has
names it means for others (`order.sort`) and names that are only its way
of doing it (`order.hob`'s `merge`, its `min`). Nothing told them apart.
Two consequences:

- A program that uses `merge` may get order.hob's, if no other file has
  one. Then order.hob can't rename it, or change what it takes, without
  breaking that program: everything a library has is part of what it
  promises.
- A program with two libraries that each have a `min` can't call `min` at
  all without saying which (step 76's error), even if it meant neither:
  helpers clash.

Languages draw the line in different ways. C has `static` (a function
only its file sees). Java and Rust mark the others: `public`, `pub`. Go
looks at the first letter: `Print` is for everyone, `print` for its
package. Python has a convention, not a rule: `_helper` means "don't".

Hob takes Python's spelling and makes it a rule, like Go's: no new
keyword, and you see at every use that the name is private.

## Not seen

The table of names (step 76) keeps each file's entry of a name, linked:
`find_global` looks for the current file's, else the only other file's.
Another file's private entry is now skipped, as if it weren't there:

```
while n != 0 {                  // Each file's, newest first.
    g: *Global = &globals[n - 1];
    if g.file == lex_file || g.file == -1 {
        return g;
    }
    if !is_private(g.name) {
        other = g;
        others += 1;
    }
    n = g.same;
}
```

```
fn is_private(name: []const u8) -> bool {
    return name.len > 1 && name[0] == '_';
}
```

(`_` alone is the name that throws a value away, step 12: it isn't a
private name.)

So a plain `_helper` is this file's, or nothing. When nothing, the error
says why, rather than "unknown name": `tok_global` sees that some file
has it, and that it's private:

```
private_name.hob:5:12: error: _helper is lib_private.hob's own: a name that starts with _ is only for its file
    return _helper(1);
           ^
```

`lib_private._helper` says whose, but the answer is the same: no. And a
method, `fn Counter._bump`, is checked by `find_method`: a `Counter` from
another file can call `c.add(3)`, which calls `c._bump()` in its own
file, but not `c._bump()` itself.

One file needed a pass: the tests' runner (step 71). `hobc -t` writes
it as source, a file of its own, "(tests)", whose `_tests` calls the
main file's tests: `_test_1`, `_test_2`... Private names, now. The first
run of the tests said so:

```
(tests):3:28: error: _test_1 is tests_pick.hob's own: a name that starts with _ is only for its file
```

The runner is part of the main file, really, only written separately; so
it counts as the main file:

```
fn sees_private(file: i64) -> bool {
    return file == lex_file || file == 0 && lex_file == runner_file;
}
```

What doesn't change: the compiled program. A private name is a
compile-time rule, nothing more: `_helper` is a function like the others
in the code, and a stack trace names it.

## import ... as

```
import "lib_left" as l;
import "lib_right" as r;

print(l.name());
print(r.name());
```

`io.print` works because the lexer asks, for a name followed by a dot,
"is it a file's name?" (step 76's `lex_qualify` hook, `qualify` in
symbols.hob). An alias is one more answer: in this file, `l` is
lib_left.hob.

```
struct Alias {
    file: i64,              // the file that says it...
    name: []const u8,       // ...this name...
    target: i64,            // ...for this file
}
```

`decl_import` records it, once it knows the imported file's number.
`qualify` looks among the current file's aliases before the files'
names:

```
for i: i64 in 0..aliases_count {
    if aliases[i].file == lex_file && equal(aliases[i].name, name) {
        return aliases[i].target + 1;
    }
}
return lex_namespace(name) + 1;
```

An alias is its file's: another file's `l` is its own business, or
nothing. The file's name still works (`lib_left.only_left()`), and so do
plain names. An alias is read when the lexer meets `l.`, which is after
the imports: they're at the start of the file, and decl_first reads
them first.

Why want one? A long name (`import "dns_resolver" as dns;`), or two
libraries in different folders with the same file name: both are
`util`, until one is imported as `net_util`.

## Tests

- `programs/private_names`, with `lib_private.hob`: the library's
  `_helper`, `_SCALE`, `_calls`, `_Box` and `Counter._bump` work in it;
  the program has its own `_helper`, and calls the library's public
  functions and method.
- `programs/import_as`: `lib_left` as `l`, `lib_right` as `r` (they
  have the same names), `lib_private` as `p`; `l.Point` as a type; the
  file's own name still works.
- `errors/private_name`, `private_dot`, `private_type`,
  `private_method`: another file's `_helper`, `lib_private._helper`,
  `_Box`, `c._bump()`.
- `errors/import_as_twice`, `import_as_name`: one alias for two files,
  `as` without a name.

## Try it

In hobby_os, `edit tally.hob`:

```
import "std";

_total: i64;

fn add(n: i64) {
    _total += n;
}

fn total() -> i64 {
    return _total;
}
```

and `edit use.hob`:

```
import "std";
import "tally" as t;

fn main() -> i64 {
    t.add(4);
    t.add(5);
    print_int(t.total());
    print("\n");
    return 0;
}
```

then `hobc use.hob` and `use`: 9. Now write `_total = 100;` in `main`.

### Exercises

- **Private fields**: `struct Account { owner: []const u8, _balance: i64 }`,
  a field only the structure's file can read or write. Where does hobc
  find a field? (`find_field`, and its callers.)
- **Only what you import**: a file still sees every other file's public
  names, even those it didn't import. Make a file see only its imports'
  (and theirs? or not?).
- **Unused private names**: a `_helper` nobody calls is dead code, and
  only its file can call it: hobc can say so. Step 83 goes further.

## Next

Step 83: unused code, left out.
