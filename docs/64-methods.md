# Step 64: methods

**Goal:** `p.move_by(1, 2)` calls `Point.move_by(&p, 1, 2)`: a function
that belongs to a type, found from the value it's called on.

The editor builds its screen in an `Out`, a buffer, with three functions
that all take it first:

```
put(&screen, "\x1b[");
put_int(&screen, line - top_line + 1);
put_char(&screen, ';');
```

With methods:

```
screen.put("\x1b[");
screen.put_int(line - top_line + 1);
screen.put_char(';');
```

The same calls, the same code. But what's being worked on comes first,
and the names can be short: `put` belongs to `Out`, so another type can
have its own `put` without a clash.

## The rules

```
struct Point {
    x: i64,
    y: i64,
}

fn Point.move_by(p: *Point, dx: i64, dy: i64) {
    p.x += dx;
    p.y += dy;
}

fn Point.sum(p: Point) -> i64 {
    return p.x + p.y;
}

p: Point = Point { x: 1, y: 2 };
p.move_by(10, 20);                  // Point.move_by(&p, 10, 20)
p.sum();                            // 33: Point.sum(p)
q: *Point = &p;
q.move_by(1, 1);                    // through a pointer: the same
Point.move_by(&p, 5, 5);            // the method as a function
f: fn(*Point, i64, i64) = Point.move_by;    // and as a value (step 63)
```

- A **method** is declared `fn Type.name(...)`, for a structure, a union
  or an enumeration declared anywhere in the program.
- Its **first parameter** is what it's called on, the *receiver*: a
  `Type` (a copy) or a `*Type` (it can change the original). An
  enumeration's is a `Type`: it's just a number.
- **`x.name(a, b)`** is `Type.name(x, a, b)`, or `Type.name(&x, a, b)` if
  the method takes a pointer: hobc takes the address itself. `x` can be
  anything with an address: a variable, `r.from`, `points[i]`, a call's
  result (`p.scaled(2).sum()`).
- If `x` is a **pointer** to a `Type`, as with `p.field`, a method taking
  a `*Type` gets it as it is (its own `p.x` checks it isn't `null`), and
  one taking a copy gets what it points to: then it must not be `null`,
  checked where it's called.
- A method can't have the name of one of the type's **fields** (or a
  union's variants, or an enumeration's values): `x.name` would mean two
  things. A field holding a function (`cmd.run(x)`, step 63) is still a
  field.
- **`Type.name`** is the method as a plain function: called with all its
  arguments, or taken as a value.
- `x.name` without `(` is an error: a method is called. (Its value is
  `Type.name`.)

Go writes methods nearly the same way, `func (p *Point) MoveBy(dx, dy
int)`, and calls them the same way: `p.MoveBy(1, 2)`, with the address
taken for you. Rust has `impl Point { fn move_by(&mut self, ...) }`. C has
none: `point_move_by(&p, 1, 2)`, and the type's name in every function's
name to avoid clashes. That's what `scr_dirty(s, row)` was in the
kernel's screen.

## Methods are functions

There's nothing new to run: a method is a function whose name is
`Point.move_by`, in the table of globals like any other (`find_global`).
No other name can have a dot in it, so it can't clash with anything.
`decl_function` builds the name, `"Point.move_by"`, when it reads `fn
Point.move_by(`, in memory of its own (`alloc`): the source has `Point`,
`.` and `move_by` as three tokens, maybe with spaces between them.

`p.move_by(...)` finds it from `p`'s type: `compile_field`, which reads
`p.x`, now asks `compile_method` first. `Point`'s entry in the table of
globals gives its name, `"Point"`; `method_name` writes `"Point.move_by"`
in a buffer, and `find_global` looks it up. No field of that name, a
method of that name: a call.

```
fn test(p: *Point, n: i64) {
    p.move_by(n, 2);
}
```

```
    mv      s1, a0              # p
    mv      s2, a1              # n
    li      a2, 2               # the arguments
    mv      a0, s1              # p, the receiver: the first
    mv      a1, s2
    jal     Point.move_by
```

The receiver is computed first and pushed as a temporary, like a call's
first argument: here it's `p`, in `s1`, so the temporary is `s1` itself.
Then `compile_call_any` is told the first argument is already there
(`call_receiver`): it starts counting at 1, and the rest is a call like
any other. The same instructions as `Point.move_by(p, n, 2)`: a method
costs nothing. (The kernel's screen, below, compiles to the very same
instructions as before it had methods.)

`p` isn't checked against `null` here: `move_by` takes a pointer, and gets
`p` as it is, like any function taking one. The first version of this step
checked it, as `p.x` does, and the kernel's screen got three instructions
more at each call: checks its methods already made. A method taking a copy is
different: hobc copies what `p` points to, so it checks there.

For a receiver that's a `Point` and a method taking a `*Point`, the
address is what's pushed (`to_address`). For a method taking a `Point`,
the value: but a structure's value *is* its address (step 60), and the
method copies it into its own frame, as any function taking a structure
does. Either way, the receiver is one register.

## Statements

`f(x);` as a statement was a plain call: `compile_call_statement` saw a
function's name, and stopped there. But `origin().move_by(1, 1);` starts
the same way, and isn't done after `origin()`. Now a function giving
results goes the general way, as calls through values do since step 63
(`compile_assign`): the whole expression is read, then if it ended with
a call, followed by `;`, its results must be none. A plain call now
records itself too (`value_call_end`), so `f(x);` with a result is still
an error, reported where the statement starts. A call giving several
results, or none, can't be followed by `.`, `[` or `(`: there's no one
value to call a method on.

## In the kernel's assembly

A part of the kernel in Hob (`hobc -k`) gives each function a label of
its name. `Screen.dirty:` is a fine label for the assembler: it allows
dots in names (its own `.L` labels have one).

## try, again

`try` (step 59) wanted a function's name: `try read(f, buf)`. Since step
63 a call can be through a value, and now a method's: `n: i64 = try
f.read(buf);`. `compile_try_call` reads either kind, and checks the
results once the call is read (`value_call`, as `a, b = f(x);` does).

## Using it

- `src/screen.hob`: the screen's own helpers, `scr_clear(s, from, to)`,
  `scr_dirty(s, row)`, `scr_newline(s)`... are now `Screen` methods:
  `s.clear(from, to)`, `s.dirty(row)`, `s.newline()`. (`scr_escape`
  became `Screen.sequence`: a `Screen` has a field called `escape`.) The
  functions the assembly calls, `screen_putc` and the others, keep their
  names.
- `user/edit.hob`: `Out`'s `put`, `put_char`, `put_int`, and a new one,
  `o.text()`, for `o.bytes[..o.len]`.

## Testing

`tests/programs/methods.hob`: methods taking a pointer or a copy, called
on a variable, through a pointer, on a field, an array's element and a
call's result (an expression, and a statement); one giving a structure,
one giving two results; one calling another; an enumeration's and a
union's methods (`Color.blue.name()`); `Type.name` called and as a
value; `try` on a method. `method_null.hob`: a method taking a copy,
through a `null` pointer: a panic. Errors:
`method_first`, `method_no_params`, `method_enum_ptr`, `method_owner`,
`method_field`, `method_variant`, `method_twice`, `method_unknown`,
`method_type_unknown`, `method_not_called`, `method_const`,
`method_no_value`, `method_dropped`, `method_args`, `method_arg_type`,
`method_const_expr`, `method_try`, `method_on_multi`.

## The cost

| | |
|---|---|
| `symbols.hob` | `method_name`, `find_method` |
| `decl.hob` | `fn Type.name`: `method_decl`, the receiver's check |
| `expr.hob` | `compile_method`, `method_ref`, `method_call`; `call_receiver` in `compile_call_any` |
| `stmt.hob` | `Type.name(...)` and `f(x).name(...)` as statements; `try` on any call |
| `screen.hob`, `edit.hob` | methods |

## Try it

```
make run
hobby> edit t.hob
```

```
import "std";
struct Counter {
    name: []const u8,
    count: i64,
}
fn Counter.add(c: *Counter, n: i64) {
    c.count += n;
}
fn Counter.show(c: Counter) {
    print(c.name);
    print(": ");
    print_int(c.count);
    print_char('\n');
}
fn main() -> i64 {
    words: Counter = Counter { name: "words" };
    for i: i64 in 1..5 {
        words.add(i);
    }
    words.show();
    return 0;
}
```

```
hobby> hobc t.hob
hobby> t
words: 10
```

### Exercises

- **`self`**: some languages don't name the receiver: it's always
  `self` (or `this`). What would hobc need to change for `fn
  Point.move_by(dx: i64, dy: i64)`, with `self` known inside?
- **Interfaces**: `sh.hob`'s table of commands (step 63) holds functions.
  A table of *objects*, each with its own `run`, needs a structure
  holding a pointer to the data and a table of its functions. That's how
  C++'s virtual methods work: try to write one by hand.
- **Methods on `i64`**: why does hobc only allow methods on the types a
  program declares? What would `5.double()` cost the lexer?

## Next

Step 65: more than 8 registers' worth of arguments and results.
