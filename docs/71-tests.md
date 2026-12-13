# Step 71: `test` blocks

**Goal:** a Hob file can hold its own tests, next to the functions they
check. `hobc` ignores them; `hobc -t` turns them into a program that runs
them and says which failed, and where.

## Tests, so far

`tests/` holds more than 450 tests for the compiler: each is a whole
program, `main` and all, whose output `tests/run.py` compares with what
it should print. That's the right test for a compiler, whose job is to
write programs. For a program's own functions it's heavy: to check that
`sort` in `words.hob` puts the most frequent word first, you'd write a
second program, copy `sort` into it (or move it to a library), print
something, and compare.

Many languages let the tests live in the file itself. Zig and D have
`test` blocks, Rust has `#[test]` functions, Go has `_test.go` files. The
compiler leaves them out of the program, and builds a second one, made
of the tests, on request. Hob does the same:

```
fn max(a: i64, b: i64) -> i64 {
    if a > b {
        return a;
    }
    return b;
}

test "max takes the larger" {
    expect(max(2, 3) == 3);
    expect(max(-5, -9) == -5);
}
```

```
hobby> hobc -t max.hob
hobc: wrote max_test (... bytes)
hobby> max_test
ok   max takes the larger
1/1 tests passed
```

A test is a function without a name, parameters or results: a text says
what it checks instead. `expect(condition)` checks one thing. If the
condition is false, the test fails and says on which line; it goes on, to
say what else is wrong:

```
FAIL a wrong one: expect, line 26
FAIL a wrong one: expect, line 28
```

The program's exit code is 0 if every test passed, 1 otherwise: a script
(or `make`) can tell. `max_test max` runs only the tests whose name has
`max` in it.

## Two programs from one file

`hobc max.hob` doesn't look inside a test at all. The first pass skips it
the way it skips a function's body, `{` to its `}`, and so do all the
others: a test that wouldn't compile doesn't stop the program from
compiling. (`tests_skipped` checks it, with an unknown name in a test.)

`hobc -t max.hob` compiles them. The main file's only: a library's tests
are its own business (`hobc -t` the library to run them). How does a test
become something that runs?

**Each test is a function.** In `decl_pass`, where functions get their
entry in the table of names, a test gets one too, named `_test_1`,
`_test_2`... in order, with no parameters and no results (`decl_test`, in
`decl.hob`). Its body is scanned for its locals as a function's is; in
the second pass, `compile_function` compiles it, skipping what a test
doesn't have: the name, the parameters, the results. From there on it is
a function like any other.

**Something must call them.** That's the runner, a function `hobc`
writes, in Hob, as text:

```
import "testing";
fn _tests(args: []u8) -> i64 {
    test_run(args, "max takes the larger", _test_1);
    return test_end();
}
```

and adds as one more source file, as if it had been imported
(`add_runner`, then `lex_add_source`, in `lexer.hob`: a file whose text
is already in memory instead of on the disk). It's added in the first
pass, right after the main file, whose tests are known then; the same
loop reads it next, and its `import "testing"` with it. The test's name
is copied as it was written, quotes and escapes included, so it's a
string the lexer reads back as it read it the first time.

**The program starts there.** The runtime's `jal` to `main` is patched to
`_tests` instead (in `hobc.hob`), and `main` isn't required: a library
can have tests. The program is written as `max_test`, so it doesn't
replace `max`.

Writing Hob, instead of the machine code for a loop over the tests: the
runner gets every check the language has (`test_run`'s parameters'
types, for one), and it's 5 lines that are easy to read. A compiler that
writes source for itself is common: C's `assert` is a macro that expands
to code, Rust's `#[test]` makes a `main` out of the tests' list.

## `expect`, and testing.hob

`expect(condition)` is a built-in, like `csr_read` (step 70), but only
with `hobc -t`: in a program, `expect` is a name like any other (hobc
itself has an `expect` function, for the tokens it expects). It needs
its line: a call of a function `expect(ok: bool)` would only know the
condition. So it's compiled as a call of

```
test_expect(condition, line)
```

with the line put in `a1` by the compiler (`compile_expect`, in
`expr.hob`). The rest is ordinary Hob, in `disk/testing.hob`:

```
fn test_expect(ok: bool, line: i64) {
    if ok {
        return;
    }
    print("FAIL ");
    print(test_current);
    print(": expect, line ");
    ...
    test_failed = true;
}
```

`test_run` sets `test_current`, calls the test through a function
pointer (step 63), and prints `ok` if no `expect` failed; `test_end`
counts. Changing what "running a test" means (timing each one, say)
is changing testing.hob, not the compiler.

## A test that panics

An index out of bounds in a test is a panic, as in any program: it ends
the program, and its trace (step 68) says where. The trace table has the
test's function under a better name than `_test_2`: just before writing
it, `hobc` renames each test's function to `test "its name"`
(`test_trace_names`):

```
ok   in bounds
panic: index 3 out of bounds (length 3), line 6
  at get, tests_panic.hob:6
  at test "out of bounds", tests_panic.hob:16
  at test_run, testing.hob:49
  at _tests, (tests):4
[exited with code 255]
```

`(tests)` is the runner's file. A test can't go on after a panic: there's
nothing to catch it with. (A trap is a different story: see the
exercises.)

## words.hob

`disk/words.hob` (step 15) now ends with three tests: `is_letter`, `add`
counting a word seen twice, `sort` putting the most frequent first. Each
empties the global table first, so they don't depend on the order they
run in. (A local table would be simpler, but at 24 KB it's more than a
function's 12 KiB of locals.) `tests/run.py` runs them as one more test:
`hobc -t words.hob`, then `words_test`.

## Testing

`tests/run.py`: a test whose first line is `// hobc -t` is compiled with
`-t`, then `NAME_test` runs; `// hobc -t div` passes `div` to it.
`testing.hob` is on every test disk. New tests:

- `tests`: tests that pass and fail, a test using a library's function,
  globals and loops; the library, `lib_tested.hob`, has a test of its own
  that wouldn't compile, and isn't;
- `tests_pick`: only the tests whose name has `div` in it;
- `tests_panic`: the trace above;
- `tests_none`: no tests, `0/0 tests passed`;
- `tests_skipped`: without `-t`, a test that wouldn't compile is skipped;
- the errors `test_no_name`, `test_no_brace`, `test_expect_int` (it wants
  a `bool`), `test_no_expect` (`expect` without `-t`), `test_error` (a
  test's body is checked like a function's);
- `tok_test`: `test` is a keyword now;
- `disk_words.expect`: `words.hob`'s tests.

| | |
|---|---|
| `lexer.hob` | `test` (`T_TEST`), `lex_add_source` |
| `decl.hob` | "Tests": `test_first`, `add_runner`, `decl_test`; `T_TEST` in every pass |
| `stmt.hob` | a test in `compile_program`, `compile_function` |
| `expr.hob` | `compile_expect`, `unknown_name` |
| `symbols.hob` | the `expect` built-in |
| `hobc.hob` | `-t`, the start at `_tests`, `test_trace_names` |
| `disk/testing.hob` | new: `test_expect`, `test_run`, `test_end` |
| `disk/words.hob` | its tests |

## Try it

```
make run
hobby> hobc -t words.hob
hobc: wrote words_test (...)
hobby> words_test
ok   letters, and the apostrophe
ok   add counts a word seen again
ok   sort puts the most frequent first
3/3 tests passed
hobby> words_test sort
ok   sort puts the most frequent first
1/1 tests passed
```

Now break `sort`: in `edit words.hob`, change `<` to `>` in its `while`.
`hobc words.hob` still compiles, and `words hobbyfs.txt` shows the least
frequent words first. `hobc -t words.hob` and `words_test`:

```
ok   letters, and the apostrophe
ok   add counts a word seen again
FAIL sort puts the most frequent first: expect, line 135
FAIL sort puts the most frequent first: expect, line 137
2/3 tests passed
[exited with code 1]
```

Line 136 passed: `b`, seen twice, is in the middle either way.

### Exercises

- **Timing**: make `test_run` print how long each test took, with
  `uptime()` or `csr_read(0xc01)` (step 70). Only `testing.hob` changes.
- **expect_equal**: `expect(a == b)` says that they differ, not how.
  Add a built-in `expect_equal(a, b)` that calls
  `test_expect_equal(a, b, line)`, which prints both.
- **Tests in a library**: let `hobc -t` take `-a` to compile the
  imported files' tests too. Each file's tests need their own numbers.
- **Surviving a crash**: a test that reads address 0 is killed by the
  kernel, and with it the rest. Run each test in its own process
  instead: `_tests` spawns `name_test --one K` for each, and the parent
  counts the exit codes.

## Next

Step 72: floating-point numbers.
