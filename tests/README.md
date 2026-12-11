# Tests for the Hob compiler

```bash
make test
```

`make test` boots hobby_os in QEMU and, in its shell, compiles and runs
each test, as you would by hand. It checks that the output is exactly what
was expected. It runs several QEMUs at once and takes a few seconds.

```
Running 280 tests...
280/280 passed
Running 280 tests...
280/280 passed
diff -r build/tests/hobc build/tests/hobc1
hobc and hobc1 wrote the same programs.
```

Since step 18, there are two compilers: `hobc`, in assembly, and `hobc1`,
the same compiler written in Hob. `make test` runs every test with each,
then checks that both wrote exactly the same programs, byte for byte. Two
options of `run.py` do it:

- `--hobc FILE` puts FILE on the test disks under the name `hobc`, so the
  tests run with another compiler: `--hobc build/user/hobc1`.
- `--save DIR` copies every program the tests compiled out of the disks,
  into DIR. `diff -r` then compares the two folders.

## The four kinds of tests

| Where | What it checks |
|-------|----------------|
| `programs/` | Programs that must compile, and print exactly their `.expect` file |
| `errors/` | Programs with one mistake: hobc must report it with the right message, line and column |
| `tokens/` | Files for the lexer: `tokens NAME.hob` must print exactly their `.expect` file (made by the assembly lexer, which the Hob one replaced in step 17) |
| `exprs.py` | 63 expressions, most of them compiled twice: computed by the compiler, and computed by the program at run time. Both must give the value written next to the expression |

The `.expect` file of a test holds what the shell printed:

- what `hobc NAME.hob` printed, without its `hobc: wrote NAME (N bytes)`
  line, since sizes change each time the code generator improves;
- then, if it compiled, what `NAME` printed, including the shell's
  `[exited with code N]` (shown when the code isn't 0).

Every test disk also has [`disk/std.hob`](../disk/std.hob), so a test can
`import "std";` for `print`, `print_int`...

So for an error test, the `.expect` file is the error and hobc's exit code:

```
mixed_types.hob:4:16: error: mismatched types: u8 and i64
[exited with code 1]
```

## When a test fails

```
FAIL fib
     --- expected
     +++ got
     @@ -1,3 +1,3 @@
      0 1 1 2 3 5 8 13 21 34 55 89 144 233 377
     -3177
     +3178
      [exited with code 7]
```

The lines starting with `-` are the ones expected, those with `+` are
what the test printed instead. A test that doesn't come back to the prompt
in 30 seconds (an infinite loop, or the OS crashed) fails with "no
answer", and the tests after it run on a fresh QEMU.

To run only some tests:

```bash
make test TESTS="ptrs mixed_types"
```

To see every test's output, run the script yourself with `-v`:

```bash
python3 tests/run.py -v ptrs
```

## Adding a test

1. Write `programs/NAME.hob` or `errors/NAME.hob`. NAME has 19 characters
   at most: HobbyFS names have 23, `.hob` included. A test whose first
   line is `// args: one two` is run as `NAME one two` (for `main(args)`).
   A file named `lib_NAME.hob` isn't a test: it's put on every disk, for
   tests to `import "lib_NAME";`.
2. Run `make test`. With no `NAME.expect` yet, the runner saves the test's
   output there, shows it, and says "NEW".
3. **Read it.** Is it really the right output? If it is, commit it: from
   now on, the test must print exactly that. If it isn't, you found a bug:
   fix it, delete the `.expect`, and go back to step 2.

When a change in the compiler is meant to change an output (a better error
message, say), delete those `.expect` files, run `make test` again, and
check the new ones the same way.
