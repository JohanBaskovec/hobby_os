# Step 78: generic functions

**Goal:** a function written once, for any type:

```
fn max[T](a: T, b: T) -> T {
    if a > b {
        return a;
    }
    return b;
}
```

`max[i64](x, 7)` says what `T` is; `max(1.5, y)` lets the compiler find
it from the arguments. A sort that takes any slice and an order,
`sort[T](xs: []T, less: fn(T, T) -> bool)`, sorts numbers, strings and
structures.

## Before

Hob had one way to write code for several types: write it again.
`sort` (user/sort.hob) sorts lines; sorting numbers, or `Point`s, means
another sort, the same loop with another type. C's way out is `void *` and a size: `qsort(base, n, size,
compare)`, where nothing checks that `compare` takes what `base` holds.

## One copy per type

What would `max` compile to? For an `i64`, `blt` (signed); for a `u8`,
`bltu`; for an `f64`, `flt.d`. Loading `a` is `ld`, `lbu` or `ld` then
`fmv.d.x`. There's no single code for every `T`.

So each use with types gets its own copy of the function, compiled for
them, an *instance*: `max[i64]`, `max[u8]`, `max[f64]`. It's a function
like any other, with a name of its own (a stack trace says `at[u8]`).
C++'s templates and Rust's generics work the same way, called
*monomorphization*: the code is as fast as if written for the type; the
price is a copy of it for each set of types.

(The other way, Java's or OCaml's, is one copy for all: every value the
same size, a pointer, and the operations looked up at run time.)

## Reading a generic

The first pass (`decl_function`, in `decl.hob`) sees `fn max[`: a generic.
It doesn't compile it, since `T` isn't a type yet. It records it:

```
struct Generic {
    global: *Global,
    file: i64,              // where it is: its file...
    at: LexState,           // ...and its fn
    names: [MAX_TYPE_PARAMS][]const u8,     // T, U...
    count: i64,
}
```

and its parameters' types, with each `T` a type of its own:
`TypeKind.param`, which stands for "the generic's first type parameter".
`[]T` is a slice of that, `fn(T, T) -> bool` a function of two of them.
They're what a call's arguments are matched against.

## Making an instance

`parse_type` learned one thing: the type parameters in force, `bound`. A
name in `bound.names` is the type in `bound.types`:

```
    if tok.in_file == 0 {                   // A generic's T (step 78): the
        for i: i64 in 0..bound.count {      // type it stands for, here.
            if equal(tok.text, bound.names[i]) {
                lex_next();
                return bound.types[i];
            }
        }
    }
```

To make `max[i64]`, `generic_instance` binds `T` to `i64`, sends the lexer
back to the generic's `fn` (in its file, with `lex_save` and
`lex_restore`, which step 58's defer uses to read a statement again), and
calls `decl_function`, as the first pass did for every function, with
another name:

```
    bind(k, targs);
    lex_select(gen.file);
    lex_restore(&gen.at);
    instance_name = name;                   // "max[i64]"
    decl_function();
    instance_name = "";
    bound = saved;
    lex_select(file);                       // Back to where we were.
    lex_restore(&here);
```

`decl_function` reads `a: T` as `a: i64`: the entry it makes has the
instance's parameters, its results, even its choice of registers (it
counts the names in the body). That's done in the middle of
compiling the call: the call needs the entry, now. The body itself is
compiled at the end of the program, in `compile_instances`, the same way:
bindings, lexer at the `fn`, `compile_function`. An instance may use other
generics (`biggest[T]` calls `max[T]`, `reverse` calls `swap`): that makes
more instances, and the loop reaches them too.

Each set of types is made once: `instances` remembers them, and the next
`max(a, b)` of two `i64`s calls the same `max[i64]`.

## Finding the types

`max[i64](a, b)` says them. `max(a, b)` doesn't: the arguments must be
compiled to know their types. But compiling them emits their code, and
that code is for parameters whose types aren't known yet.

So they're compiled twice. Once for their types only (`infer_types`),
then everything that compiling them changed is put back: the code
position, the lexer, the lists the code adds to (calls, labels, strings,
the stack trace's sites...). Step 67 made that easy for errors: one per
line, so an argument's error isn't printed twice. Then the call is
compiled for real, with the instance.

The arguments' types are matched with the parameters':

```
a: T,      an i64          T = i64
xs: []T,   a []u8          T = u8
p: *T,     a *Point        T = Point
less: fn(T, T) -> bool,
           fn(f64, f64) -> bool    T = f64
a: T,      7               T = i64, unless another argument said
```

A number says least: `max(c, 100)`, with `c` a `u8`, is `max[u8]`, and
100 must fit in a `u8`. A type that no argument tells is an error:

```
generic_cant_tell.hob:5:12: error: can't tell what T is from the arguments: say it, size[i64](...)
```

## Errors in an instance

`max` of two `Point`s is `max[Point]`, and `a > b` doesn't work on
structures. The error is in max's body, but which use made it? A line
under it says:

```
generic_bad_type.hob:6:10: error: this comparison doesn't work on Point
    if a > b {
         ^
    (in max[Point], used at generic_bad_type.hob:14)
```

(`error_note`, a line the lexer prints after each error, when it's set.)

## 1024 names

hobc's own sources had about 1020 names (functions, constants, globals,
structures), and its table of globals held 1024. This step's functions
didn't fit. The table grows to 2048, but hobc is compiled by the seed,
whose table is still 1024. So the step comes in two parts, as step 66
did: part 1 grows the table, and that compiler becomes the seed (`make
seed`, docs/19-self-hosting.md); part 2, compiled by the new seed, adds
the generics. hobc's own sources don't use generics: the seed doesn't
know them.

## Tests

- `programs/generics`: `max` on i64, u8, f64; `swap` on i64 and strings;
  `reverse`; `sort` with a comparator, on numbers, strings (by length),
  and structures; `find`; two type parameters and two results; `biggest`
  calling `max[T]`; `size[T]()`, said; `max[i64]` as a function value.
- `programs/generic_panic`: generics from another file (`lib_generic.hob`,
  one through its file's name, step 76), and a panic in `at[u8]`.
- `errors/generic_cant_tell`, `generic_bad_type`, `generic_no_types`
  (`f = same;`), `generic_count` (`same[i64, u8]`).

## Try it

In hobby_os, `edit pairs.hob`:

```
import "std";

fn count[T](xs: []const T, x: T) -> i64 {
    n: i64 = 0;
    for y: T in xs {
        if y == x {
            n += 1;
        }
    }
    return n;
}

fn main() -> i64 {
    print_int(count("hobby_os", 'o'));
    print("\n");
    return 0;
}
```

then `hobc pairs.hob` and `pairs`.

### Exercises

- **Generic structures**: `struct List[T] { items: []T, count: i64 }`,
  and `List[i64]` as a type. An instance of a structure: read its
  declaration again with `T` bound, as for a function. When must it be
  made? (`decl_layout` lays the structures out before any code.)
- **Methods on them**: `fn List[T].push(l: *List[T], x: T)`.
- **Constraints**: `max[Point]` fails inside `max`. Rust says up front
  what `T` must allow (`T: Ord`). What would Hob need to check that at the
  call?
- **Less code**: `max[i64]` and `max[u64]` differ by one instruction;
  `swap[*Point]` and `swap[*Node]` not at all. Find instances whose code is
  the same, and keep one.

## Next

Step 79: `nc`, "netcat": a network program in Hob.
