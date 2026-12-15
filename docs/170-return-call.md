# Step 170: return f(x) for several values

**Goal:** a function that gives several values can give another
call's, as they are.

```
fn by_ten(a: i64) -> (i64, i64) {
    return divmod(a, 10);
}
```

## Before

`return` took a list of values, one per result: `return q, r;`. A call
that gives two values isn't a value (`a, b = f(x);` takes them),
so passing them on took two names and a line more:

```
    q: i64, r: i64 = divmod(a, 10);
    return q, r;
```

## One call, all the results

In a function with several results, `return` followed by one
expression, with no comma, that ends with `)` is a call that must give
them all: as many, of the same types (a `*T` for a `?*T`, as for `a, b
= f(x)`). `one_call` finds out before compiling anything: it reads the
tokens up to the `;` (keeping count of brackets: a comma inside `f(a,
b)` isn't the list's) and goes back to where it was, as a `defer`'s
statement is read again (step 58).

`return_call` then compiles the call as `a, b = f(x);` would
(`compile_results_call`: a function's name, a value, a method, `try`),
and stops there: the results are in `a0`, `a1`... already, which is
where ours must be. No temporaries, no moves.

Past `a7` (step 65), results go to memory: our caller gave us an
address for them (`t2`, kept in `ret_slot`), and we gave `f` one of our
own slots. Those words are copied from the one to the other:

```
    <f(x)>                    a0-a7, and our slot
    ld   t2, ret_slot(s0)     where our caller wants the rest
    ld   t0, slot+0(s0)       each word past a7
    sd   t0, 0(t2)
    jal  zero, epilogue
```

The defers run on the way out, as for any return: they keep `a0`-`a7`
(step 58).

## Errors

- `return d();` where `d` gives 3 values, in a function giving 2: "this
  function gives 3 results, not 2". The same for `a, b = d();`, which
  used to say "this function doesn't give that many results", without
  the numbers.
- Other types: "this function's results have other types".
- `return 5;` in a function giving 2 is still "not enough values for
  this function's results": `5` doesn't end with `)`.

## The test

`tests/programs/return_call.hob`: two results passed on, four (two
slices), nine words (one past `a7`, then passed on again), through a
method, through a function's value, `try` inside, the error passed on,
and a `defer` that runs. `tests/errors`: a call with too many results,
one with other types, a single value.

## What's next

Step 171: a program may use the names std has.
