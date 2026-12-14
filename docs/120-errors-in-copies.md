# Step 120: every function's error, with fork

**Goal:** hobc reports the errors of every function in one go, even the
ones that stop it. Before, a program with a mistake in `main` and another
in `two` took two builds: the first said `main`'s, you fixed it, built
again, and only then heard of `two`'s.

```
hobby> hobc three.hob
three.hob:4:11: error: unknown name
    print(greeting);
          ^
three.hob:10:15: error: expected ;
    x: i64 = 3
              ^
three.hob:15:12: error: unknown name
    return nothing;
           ^
```

In the Editor, Ctrl-B lists them all under the text: "Error 1 of 3".

## Two kinds of errors

Step 67 already made hobc go on after some errors, `note_error`'s: a
number that doesn't fit, a pointer that can be null. After one of those,
hobc knows what the code means; it just isn't allowed. It notes the
error and carries on.

The others stop it: `report_error`, which ends in `exit(1)`. A `;`
missing, a name it doesn't know, a `)` where an expression should be.
After those, hobc doesn't know where it is. In `print(greeting);` with
no `greeting`, what's the argument's type? Which register holds it? Is
`print` even called with the right arguments? Every answer would be a
guess, and each guess makes errors of its own: the cascade that makes a C
compiler print 100 errors for one missing `}`.

But only *in that function*. The next `fn` starts afresh: its parameters,
its locals, its code, nothing comes from the function before. If hobc
could jump from the error straight to the next function, it would know
exactly where it is again.

## Getting out of 20 calls

That's the hard part. The error is found deep down: `compile_function`
→ `compile_block` → `compile_statement` → `compile_expr` →
`compile_call` → `compile_args` → ... → `tok_error`. To go on at the next
function, all those calls must be left at once, without returning
through each (each would go on with what it was doing). C has `setjmp`
and `longjmp` for that, C++ and Java exceptions, Rust a panic caught by
`catch_unwind`. Hob has none of them: every call returns to its caller.

Real compilers have another way: each function that can fail returns
"failed", and each caller checks. hobc has 265 places that call
`tok_error` and its kind, and every one is written as "this doesn't come back" (its
type is `-> !`, step 66). Changing them all is a lot of work.

## The OS has one

hobby_os has a way to undo everything a program did since a moment:
fork (step 87). A copy of the program, from that moment: its memory, its
variables, as they were. Whatever the copy does, the original is
untouched.

So hobc does pass 1, the declarations, as before. Then, instead of
compiling the bodies itself, it makes a copy, and waits:

```
  hobc: pass 1, then waits, makes copies
   |- copy 1: compiles, stops in two(): "it was in two(), line 9"
   |- copy 2: skips two(), stops in main(): "main(), line 3"
   `- copy 3: skips both, gets to the end: exit code 1, no program
```

The copy compiles, prints its errors, and stops at one that stops it,
as hobc always did. But first it tells the original, through a pipe,
which function it stopped in (its `fn`'s file, line and column) and the
lines it printed errors on. The original adds that function to the ones
to skip, and makes another copy. That one starts from the same place,
after pass 1, so it compiles every function again, but it skips the
ones in the list, and it doesn't print the errors already printed (step
67's "one error per line" table, filled with what the copy before said).
When a copy gets to the end, its exit code is hobc's: 0 and a program,
or 1 if there were errors.

```
fn compile_in_copies() {
    while true {
        ends: [2]i64;
        if pipe(&ends) < 0 {
            return;
        }
        pid: i64 = fork();
        if pid == 0 {                       // The copy: compiles, and says
            _ = close(ends[0]);             // where it stopped, if it does.
            report_fd = ends[1];
            return;
        }
        ...
        code: i64 = wait(pid);
        r: Report;
        got: i64 = read(ends[0], (&r as i64 as *u8)[0..size_of(Report)]);
        if got != size_of(Report) {
            exit(code);                     // It got to the end.
        }
        ...r's function, skipped from now on; r's errors, printed...
    }
}
```

`compile_in_copies` returns only in a copy. In hobc itself it loops,
then exits. `main` calls it just before `compile_program`, and doesn't
know the difference: what follows runs in a copy.

The Report is a structure, written to the pipe as its bytes and read
back the same way: both sides are the same program, so they agree on
its layout. That's how a pipe carries anything that isn't text.

## Where a function is

`compile_program` compiles each body through `compile_body`:

```
fn compile_body(file: i64) {
    if !body_start(file) {
        skip_function();
        return;
    }
    compile_function_twice();
    body_end();
}
```

`body_start` checks the list, and notes the function being compiled
(`body_file`, `body_line`, `body_col`); `body_end` notes that none is.
`report_error` sends a Report only when there's one: an error outside any
function (a `static_assert`, a global's value) still stops everything.

A generic's instances (step 78) are compiled at the end, and go through
`body_start` too, with their generic's `fn`. One that stopped a copy
skips all its instances: `max[i64]` and `max[f64]` have the same
mistake, in the same lines.

## What it costs

A program without errors is compiled once, as before: in a copy instead
of in hobc. A fork copies no memory, only the page tables: the pages are
shared until one side writes (step 75's copy on write). The copy writes
to most of them as it compiles, and pays for them then; hobc, waiting,
never does.

A program with errors in 3 functions is compiled 3 times (pass 2 only).
Errors are rare, and a program with 3 is one you'd have compiled 3 times
anyway, by hand.

What it doesn't do: go on *inside* a function. `main`'s second error,
after `print(greeting);`, isn't looked at: whatever follows the first
error in its function can't be trusted, and isn't checked. (A note_error
before it is reported: that one didn't stop anything.)

## Without fork

The seed kernel, which runs the builds (Makefile, `ON_SEED`), is from
step 78: it has no fork. A system call it doesn't know returns -1. Then
`compile_in_copies` closes its pipe and returns, and hobc compiles in
itself, stopping at the first error, exactly as before. hobby_os, which
has fork, gets every function's error.

## Tests

- `errors/stops_in_functions`: errors that stop, in `main`, in `two`,
  in an instance of a generic (`biggest[i64]`, with its note), and in a
  function that also has an error that doesn't stop, before; a function
  without an error between them reports nothing.
- `errors/stops_too_many`: 23 functions, each with an unknown name: 20
  errors, then "too many errors".
- `errors/result_too_big` shows the error in `f` now, after `main`'s.
- `screen.py`'s `test_build`: one Ctrl-B lists `main`'s error and
  `two`'s (the list grows up a row for each); F8 goes to the second, a
  click to the first; both fixed, Ctrl-R runs the program.

## Exercises

- Go on inside a function: copy once per *statement*? What would a copy
  per statement cost in a 1000-line function? Where else could the
  copies start?
- Each copy compiles from the first function again. Could the copy
  that stopped hand over its state instead? (What does fork copy that a
  pipe can't?)
- `hobc -t`: the tests' bodies (step 71) go through `compile_body` too.
  Write a test file whose two tests both have a mistake.
