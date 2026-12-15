# Step 171: programs may reuse std's names

**Goal:** a program can have a `print`, an `open`, a `min` of its own,
and the libraries it imports still get std's.

```
import "std";
import "calendar";              // calls open: std's, as it should

fn open(w: *Window) { ... }     // the desk's own open
```

## Before

Since step 76 each file has its names: `io.print` is io.hob's. A plain
name was the current file's, or else the only other file's that had it;
if several had it, the program had to say which. That rule looks at
*every* file of the program, not at the ones the current file knows
about. So when desk.hob declared `open` and imported calendar.hob
(step 167), calendar.hob's `open(...)` saw two: std.hob's and
desk.hob's. "This name is declared in std.hob and in desk.hob: say
which". calendar.hob, a library, had to write `std.open`: it had to
know about the programs that would import it.

## The files a file imports come first

`decl_import` now notes, for the current file, the file it imports
(`add_import`: a bit per file, 16 files at most). `find_global` looks
for a plain name:

1. in the current file (or the built-ins);
2. else in the files it imports: if exactly one of them has it, that one;
3. else, as before, the only file that has it.

calendar.hob imports std alone (since this step: see below): its
`open` is std's, whatever the program calls its own. And desk.hob's `open` is still desk.hob's, in
desk.hob.

Step 3 keeps what worked: a file can still use a name of a file it
doesn't import, if only one has it (the tests' runner calls `_test_1`,
the main file's, without importing it). Two imported files with the
same name are still an error, which now names those two.

Only cases that were errors change: a name that one file had, or that
the current file had, finds the same one as before.

## Used

calendar.hob had no `import "std";`: it used std's names through the
program, which imports std. It has one now, so std is a file it
imports, and its `std.open`, `std.read` and `std.close` (step 167) are
plain `open`, `read` and `close` again. A library that uses a file's
names should import that file: then they're found first.

## The test

`tests/programs/reuse_std.hob` has its own `print` (which calls
`std.print`) and `min`, and imports `lib_std_names.hob`, which imports
std alone and calls `print` and `min`: std's. Before this step it was
"this name is declared in std.hob and in reuse_std.hob".
`tests/errors/ambiguous_name.hob` (two imported files with a `name`)
still says which two.

## What's next

Step 172: when a name is taken, what took it, and where.
