# Step 59: `try`

**Goal:** pass an error on in one word. Hob has no exceptions: a function
that can fail says so in its results (the design's answer to C's
`errno`: multiple return values, [docs/language.md](language.md)), and
the caller looks. Often, all it can do is
give the error to its own caller:

```
f: *File, err: i64 = file_open_file(t, path, mode);
if err != 0 {
    return err;
}
mine[fd] = f as i64;
```

Four lines, a variable that's only there to be checked, and a check that
could be forgotten. Now:

```
f: *File = try file_open_file(t, path, mode);
mine[fd] = f as i64;
```

## The rules

A function that can fail gives its **error as its last result**, of one
of the two kinds hobby_os already uses:

| The last result | An error when | For example |
|---|---|---|
| a signed integer | it's negative | `file_open_file -> (*File, i64)`; `open -> i64`, the descriptor or `-ERR_...` |
| a `[]const u8` | it isn't empty: it says why | `dns_resolve -> (i64, []const u8)` |

`try f(...)` calls `f`, and:

- if its last result is an error, **returns** from the function we're in,
  passing the error on: our function's last result must have the same
  type. Its other results are zeros (a null pointer, an empty slice...).
  It's a `return`: the defers run (step 58).
- otherwise, it **gives the results before the error**: in an expression,
  one; in a declaration or an assignment of several, as many as it takes.
  A function with one integer result gives that integer: the value and
  the error are the same number (`open`, `parse_digit`).

```
fn parse(text: []const u8) -> i64 {
    n: i64 = 0;
    for c: u8 in text {
        n = n * 10 + try parse_digit(c);    // -1 if c isn't a digit
    }
    return n;
}

fn sum(a: []const u8, b: []const u8) -> i64 {
    return try parse(a) + try parse(b);
}

r: *File, w: *File = try file_pipe(t);     // two values, then the error
```

What hobc checks:

```
try_unsigned.hob:3:18: error: try needs a function whose last result is an error: a signed integer (negative) or a []const u8 (not empty)
try_mismatch.hob:3:14: error: try passes the error on: this function's last result must be i64 too
try_kinds.hob:3:14: error: try passes the error on: this function's last result must be []const u8 too
try_count.hob:3:18: error: try gives this call's results but the last: 2, not 1
try_statement.hob:3:5: error: try gives a value: take it, or drop it with _ = try f(...);
try_in_defer.hob:3:17: error: try can't be in a defer's statement: it may return
```

An unsigned integer can't be negative, so it can't be an error. An
error of one kind isn't turned into the other: a function that gives
`-ERR_NOT_FOUND` doesn't know which text to give, and a text has no
number. And `try f();` alone is refused, like `f();` for a function with
results (step 12): the value is dropped on purpose with `_ = try f();`.

The same idea is in Zig (`try`, with error sets) and Rust (`?`, with
`Result`). Both have a type for "a value or an error". Hob's errors are a
convention on the results, so `try` reads the convention: the last result,
its type.

## The code

```
fn open_fd(path: i64) -> i64 {
    f: *File = try file_open_file(path);
    f.refs += 1;
    return 3;
}
```

```
    mv      a0, s1              # path
    call    file_open_file      # a0 = the File, a1 = the error
    bgez    a1, ok              # no error: on
    mv      a0, a1              # our result: the error, in a0
    j       epilogue
ok:
    mv      s2, a0              # f
    ...
```

Two instructions on the way when nothing failed: the branch, and a jump
that isn't taken. The error goes where our function's own error goes:
after our other results. `file_open_file`'s error is in `a1` (after the
File); `open_fd` has one result, so its error goes to `a0`. A function
returning `([]const u8, i64)` would put it in `a2`, and zeros in `a0` and
`a1`. The moves go from the highest register down when the error goes
up, from the lowest up when it goes down, so that none overwrites what
another still has to move.

`compile_try_call`, in `stmt.hob`, does it all: it finds the function,
checks the kinds and the counts, compiles the call, and emits the check
with `emit_cond_jump`, like a condition's. It's the same machinery as an
`if`: a branch to patch, which becomes a long one if the function turns
out too big (step 23's `compile_function_twice`). Then the error's
moves, and `emit_return`, the end of `compile_return`, now shared: the
defers, then the jump to the epilogue.

`try` in an expression is a unary operator, read by
`compile_unary_any` in `expr.hob`, which calls `compile_try_call` in
`stmt.hob`. A function of one file calling one of another that it doesn't
import: hobc's first pass reads every function of every file, so any
function can call any other.

An expression with a `try` can leave its function halfway, with
temporaries waiting (the left side of `try parse(a) + try parse(b)`).
That's fine: the epilogue sets `sp` back from `s0`, whatever was pushed.

## Using it

- `src/file.hob`: `file_open` and `file_pipe_fds`, `try file_open_file`
  and `try file_pipe` (the kernel, compiled by the new hobc).
- `disk/dns.hob`: `dns_resolve` passes `dns_ask`'s "why not" on.

The compiler itself, and `std.hob`, which it imports, can't yet: the seed
doesn't know `try`. A later step that needs them can make the seed again,
as step 56 did.

## Testing

`tests/programs/try.hob`: `try` in an expression, twice in one (`sum`),
in a loop; `(value, why)` errors passed through `twice`; three results,
two of them taken by a declaration, then by an assignment; the error
moving from `a0` to `a2` (into a `([]const u8, i64)` function); a defer
that runs on `try`'s way out, and one holding an `if`, with `try` in a
condition; and `main`'s exit code from `try`. 8 errors: the 6 above, a
`try` on something that isn't a call, and a declaration whose types
don't match the function's results. `tok_try`: the keyword.

## The cost

| | |
|---|---|
| `lexer.hob` | `try` |
| `expr.hob` | `try` as a unary operator |
| `stmt.hob` | `compile_try_call`, `is_error_type`; `emit_return`, shared with `return`; `try` in `q, r = ...` |
| `file.hob`, `dns.hob` | using it |

## Try it

```
make run
hobby> edit t.hob
```

```
import "std";
fn digit(c: u8) -> i64 {
    if c < '0' || c > '9' {
        return -1;
    }
    return (c - '0') as i64;
}
fn number(text: []const u8) -> i64 {
    n: i64 = 0;
    for c: u8 in text {
        n = n * 10 + try digit(c);
    }
    return n;
}
fn main() -> i64 {
    print_int(number("2026"));
    print_char('\n');
    print_int(number("20x6"));
    print_char('\n');
    return try number("7");
}
```

```
hobby> hobc t.hob
hobby> t
```

### Exercises

- **Converting**: a function that returns `([]const u8)` errors calls one
  that returns numbers. Write `try_text(err)`, giving `error_text(err)`
  for a negative number; what would a `try ... else error_text` in the
  language need?
- **catch**: Zig's `f() catch |err| { ... }` handles the error instead of
  passing it on. What would `catch` compile to here?
- **Which function failed?** An error passed up three times says nothing
  of where it started. Step 68 brings stack traces for panics; what would
  it take for errors?

## Next

Step 60: structures as values: copied with `=`, passed, returned, and
written in place.
