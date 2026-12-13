# Step 83: unused code, left out

**Goal:** a program carries only the functions it can reach.

| program | before | after |
|---|---:|---:|
| hello | 11,911 | 1,381 |
| echo | 11,830 | 1,300 |
| cat | 12,511 | 3,896 |
| wc | 12,476 | 4,328 |
| sort | 17,479 | 9,833 |
| nc | 17,475 | 11,427 |
| sh | 22,611 | 17,877 |
| edit | 22,665 | 14,408 |
| asm | 81,665 | 73,379 |
| hobc | 270,148 | 266,939 |

(Bytes. All of `/bin` together: 862,669 before, 580,115 after.)

`hello` prints one line. It was 11,911 bytes, because `import "std";`
brings all of std.hob's 49 functions, and hobc compiled every one into
every program: `print_int`, `split_word`, `read_line`, `alloc`... used or
not. Now hobc works out which functions the program can reach and leaves
the others out. hello keeps `main` and `print` (and the runtime: the
panics, the stack trace).

## Who calls whom

A function is needed if `main` calls it, or a function `main` calls calls
it, and so on. That's a graph: the functions are its points, "f calls g"
its arrows, and what's needed is everything we can reach from `main`.
Walking a graph from a point is breadth-first search: a list of points to
visit, `main` first; visit one, add the points its arrows lead to that
aren't marked yet (and mark them), until the list is empty. What isn't
marked at the end was never reached.

Linkers do the same with C programs, at a coarser grain: `ld
--gc-sections` drops the sections nothing refers to (and `gcc
-ffunction-sections` puts each function in its own section, so a section
is a function).

So hobc needs the arrows, before it compiles anything: the decision is
whether to emit a function's code. Where are they?

## The names in a body

They come from a pass hobc already makes. The first pass skips each
function's body, but not blindly: since step 21 it scans it, counting
how often each variable is used to choose which go in registers
(`scan_body`). Now the scan also notes every name the body contains, once
each: `print`, `x`, `len`, `Point`... (`use_add`). A function's names are
a run in one big table, `uses_pool`, and its `Global` says where its run
starts and how long it is (`uses_first`, `uses_count`).

Those names are a rough version of the arrows. Rough because the scan
reads tokens, it doesn't know what they mean: is `x` a local, a global, a
function? Is `p.len()` the `len` of a `Point`, of a `Stack`, of a `List[T]`?
The types aren't known until the code is compiled. So `mark_used`, which
walks the graph after the first pass, takes each name in the widest sense:

- A plain name, `print`: every file's function of that name, if there is
  one (`mark_name`). `x` is no function: nothing to mark.
- A name after a dot, `.len`: every method called `len`, whatever its type.

It may keep a function that isn't used: a local called `print` would keep
std's `print`. Never the other way round. When in doubt, keep: a function
too many costs bytes, a function too few is a program that jumps nowhere.

Where does the walk start?

- `main`.
- The functions a global holds: `op: fn(i64) -> i64 = twice;` keeps
  `twice` even if no body names it (`parse_init` marks it).
- With `hobc -t` (step 71), the tests, and their runner.
- In a part of the kernel, everything: the kernel's assembly calls Hob
  functions by name, and hobc doesn't read the assembly. A kernel part
  keeps all its functions, as before.

A generic function (step 78) has no code of its own, its instances do. It
is marked like the others (its body's names are scanned too,
`scan_generic`), and each instance is kept if its generic is.

## Checked, then dropped

A function nobody calls may still have a mistake in it:

```
fn never_called() -> i64 {
    return 1 + nowhere;
}
```

Should hobc say so? It does, as before: an unused function is still
compiled, all of it, and its errors are reported. Then its code is taken
back. `compile_function_twice` already knew how: since step 23, a
function whose branches turn out too far is compiled again, from the same
starting point. It saves where everything was before the function (the
code's end, the labels, the fixups, the strings, the calls, the
stack-trace sites) and puts it all back. Dropping is the same, without
compiling again. Its strings go too: `"bye\n"` is in the pool only if a
kept function says it.

Its address becomes -1. Nothing calls it, so nothing should need the
address. But "nothing should" is the kind of thing to check:
`resolve_calls`, which writes each call's target once all the code is
there, stops if a call leads to a function that was left out:

```
hobc: Counter.next is called, but its code was left out (a bug in hobc)
```

That's an internal error, not the program's. It found one while this step
was written. A local can have the name of an imported file:

```
import "lib_shadow";                    // a file with a next()
...
    lib_shadow: Counter = Counter { n: 41 };
    print_int(lib_shadow.next());       // the local's method
```

While it compiles, hobc knows `lib_shadow` is a local, so `.next` is
`Counter.next`. But the scan doesn't know the locals, and the lexer
(step 76) made `lib_shadow.next` one name: `next` in lib_shadow.hob. The
method was never marked; the check stopped hobc before it made a program
that jumps to -1. Now a qualified name counts both ways, as a function of
the file and as a method. `tests/programs/unused_code` has that case.

## What stays

Only functions are left out. A global, its value, the strings it points
to stay whether used or not: std.hob's table of error messages is in
every program that imports std (cat shows it). And the runtime, the code
for panics and stack traces, is in every program. That's why hobc itself
barely changes: it uses almost all of its own code.

## Tests

- `programs/unused_code`: a method reached only through `s.area()`, a
  function only a global holds, one only a local holds, a generic, one
  reached only from a `defer`, two that call each other but nobody calls
  them, and the local named like a file. It prints `25 20 30 9 42` and
  `bye`.
- `errors/unused_error`: `never_called`'s error is reported.

And all the other tests: every program on the disk is now compiled this
way, and hobc still compiles itself into the same bytes. One of them had
to change. `tests/sleeps.py` starts three `cp` in the background and
expected each `&` to answer only "started in the background": cp, now
3,896 bytes rather than 12,511, loads fast enough for the first copy to
end while the third starts, and its message comes first. The test now
looks for the answer anywhere in what it gets back.

## Try it

```
ls /bin
```

hello is 1,381 bytes. Write a program that calls one std function and see
its size with `ls`, then one more.

### Exercises

- **Unused globals**: leave out the globals nobody names, and their
  values. A global's value can name a function (`op` above) or another
  global: more arrows.
- **Say what's unused**: `hobc -w`: a warning for each function in the
  program's own file that nothing reaches.
- **Sharper methods**: `.len` keeps every type's `len`. After the first
  pass, the types of globals and parameters are known: when `p` is a
  parameter of type `*Point`, `p.len` can only be `Point.len`.

## Next

Step 84: floats in float registers, and `sqrt`.
