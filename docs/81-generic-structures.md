# Step 81: generic structures

**Goal:** structures with type parameters. `struct List[T]`, and
`List[i64]`, `List[Point]`, `List[[]const u8]` as types, each a structure
of its own. Their methods, `fn List[T].push`, work for all of them. Step
78 gave Hob generic functions; this is the other half: what Go got in
1.18, C++ calls class templates, and Rust has had since the start.

```
struct List[T] {
    items: []T,
    count: i64,
}

fn List[T].push(l: *List[T], x: T) {
    if l.count == l.items.len {             // Full: twice the room.
        room: i64 = l.items.len * 2;
        if room == 0 {
            room = 4;
        }
        bigger: []T = (alloc(room * size_of(T)).ptr as *T)[0..room];
        for i: i64 in 0..l.count {
            bigger[i] = l.items[i];
        }
        l.items = bigger;
    }
    l.items[l.count] = x;
    l.count += 1;
}

numbers: List[i64];
words: List[[]const u8];
numbers.push(7);
words.push("seven");
```

## Before

A list of numbers was an array and a count; a list of words, another
array and another count. hobc has a dozen of them: `globals` and
`globals_count`, `fields` and `fields_count`, `instances` and
`instances_count`... each with its own "too many" check. Step 78's
generic functions could take a `[]T`, but a structure that HOLDS a `T`
had to be written once per type.

## One structure per set of types

`List[i64]` and `List[Point]` can't be the same structure: an `i64` is 8
bytes, a `Point` 16. `items` is a slice either way (16 bytes), but in

```
struct Pair[A, B] {
    first: A,
    second: B,
}
```

`Pair[u8, u8]` is 2 bytes and `Pair[u8, i64]` 16 (the `i64` goes at
offset 8). So, as for a generic function, each set of types gets an
INSTANCE: a structure of its own, named `Pair[u8, i64]`, laid out from
the same text with `A` standing for `u8` and `B` for `i64`. It's an
entry in the table of names like any structure's, with its fields, its
size, its alignment. Everything that works on a structure (fields,
literals, copies, `size_of`, pointers, arrays of them) works on it,
unchanged: it IS a structure.

The first pass records `struct List[T] { ... }` as a generic structure:
where it starts (its `struct`), and its type parameters' names. It isn't
laid out: `T` isn't a type.

```
struct Generic {
    global: *Global,
    file: i64,              // where it is: its file...
    at: LexState,           // ...and its fn (a structure's: its struct)
    names: [MAX_TYPE_PARAMS][]const u8,     // T, U...
    count: i64,
    owner: i64,             // a generic structure's method (step 81): the
                            // structure, in generics (-1: not a method)
    short: []const u8,      // ...and the method's name: push
}
```

The same table as step 78's generic functions: a generic structure is a
generic function's cousin. `parse_type`, meeting a generic structure's
name, reads its types, and asks for the instance:

```
if g != null && g.kind == Sym.generic_type {    // (List[i64]: step 81.)
    s: *Global = struct_named(g);
    lex_next();                         // (])
    return s.type;
}
```

`struct_instance` finds it, if `List[i64]` was written before, or makes
it: a new entry named `List[i64]`, a new type for it.

## When is it laid out?

A structure is laid out by `decl_layout` (step 15): round after round,
each structure whose fields' sizes are all known gets its offsets, until
none is left. An instance needs the same, and its fields can be anything:

```
struct Holder {
    pairs: List[Pair[u8, i64]],
    tag: Pair[bool, Point],         // Point: declared further down
}
```

Reading `Holder`'s fields makes `List[Pair[u8, i64]]`, which makes
`Pair[u8, i64]`; then `Pair[bool, Point]`, which needs `Point`'s size.
So an instance made during `decl_layout` waits for a round, like the
structures do: each round lays out the structures it can, then the
instances it can (`instances_round`). Here, round 1: `Holder` waits for
`List[Pair[u8, i64]]` (it stops at its first field not ready), `Point`
is laid out, then the two instances. Round 2: `Holder` again, whose
second field makes `Pair[bool, Point]`: it waits, the instance is laid
out. Round 3: `Holder`.

After `decl_layout`, an instance is made by a function's parameters, a
local's type, a literal in the code. Then every plain structure is laid
out, and the instance is laid out at once (`layout_instances`).

Laying out an instance is reading the structure's text again, with the
bindings (step 78): `T` is `i64`. The lexer jumps there and back:

```
here: LexState;                         // Where we are: back here after.
lex_save(&here);
...
bind(inst.generic, inst.types[..gen.count]);
lex_select(gen.file);
lex_restore(&gen.at);
lex_next();                             // (struct)
lex_next();                             // (Name)
skip_type_params();                     // ([T])
r: i64 = layout_fields(g, report);
...
lex_select(file);
lex_restore(&here);
```

`layout_fields` is the second half of `layout_struct`, unchanged: the
fields of a plain structure and of an instance are read by the same code.

One thing can't be allowed: making an instance while another structure's
fields are being added to the table of fields (they'd mix). That's why
instances made while laying out wait for `instances_round`, which runs
between structures, never inside one.

A structure that contains itself is an error, as before, and the message
says which instance:

```
struct Chain[T] {
    value: T,
    rest: Chain[T],
}
```

```
generic_struct_self.hob:5:11: error: this structure would contain itself, through this field: use a pointer (*T)
        rest: Chain[T],
              ^
    (in Chain[i64], used at generic_struct_self.hob:9)
```

With a pointer, `next: ?*Node[T]`, it's fine: a pointer is 8 bytes,
whatever it points to, and `Node[T]` with `T` bound is the instance
being made, found in the table.

## Methods

```
fn List[T].push(l: *List[T], x: T) { ... }
```

A method of a generic structure is a generic function whose types are
its structure's. `numbers.push(7)` looks for the method `push` of
`List[i64]`: "List[i64].push", in the table. The first time, it isn't
there; `find_method` sees that `List[i64]` is an instance, and asks for
the generic method `List.push`, for `List[i64]`'s types:

```
m = find_global(key);
if m == null && s.instance != 0 {           // List[i64].push: made from
    return generic_method(s, name);         // List[T].push (step 81).
}
```

`generic_method` makes its instance with step 78's `generic_instance`,
named `List[i64].push`. Nothing has to be found from the arguments: the
structure says what `T` is. From then on, "List[i64].push" is in the
table, an ordinary method; its body is compiled at the end, with the
other instances.

The method names its type parameters itself, `fn List[T].push`, as
many as the structure has (they could have other names: `fn
List[E].push(l: *List[E], x: E)` is the same method).

## Generic functions on them

```
fn sum[T](l: *List[T]) -> T { ... }

sum(&numbers)                   // T is i64
```

A generic function finds its `T` by matching its parameters' types with
the arguments' (step 78, `match_type`). Now one more case: two instances
of the same generic structure, `List[T]` and `List[i64]`, match type by
type:

```
if pg.instance != 0 && ag.instance != 0 {
    pi: *Instance = &struct_insts[pg.instance - 1];
    ai: *Instance = &struct_insts[ag.instance - 1];
    if pi.generic == ai.generic {
        for i: i64 in 0..generics[pi.generic].count {
            match_type(pi.types[i], ai.types[i], targs, numbers);
        }
    }
}
```

(`sum`'s parameter `*List[T]` is itself an instance: `List` with `T`
standing for `sum`'s `T`, a type parameter. It's laid out too, with 8
bytes for `T`; nobody uses its layout.)

## In the code

`List[i64] { items: ..., count: 0 }` is a literal, and `List[i64].f`
names a method, as `Point { ... }` and `Point.f` do. `compile_name`
reads the name and its types, and goes on with the instance as if its
name had been written: the current token is the `]`, where the existing
code expects the name.

One more place reads names: the scan that chooses the locals in
registers (step 21). It skips a literal's fields (`x: 1` isn't a
variable named `x`) by looking for `Name {`; now `Name[...] {` too. And
`x: List[i64]` is a structure: never in a register.

## Errors

```
b: Box;
```
```
error: Box is generic: say its types, Box[T]
```

```
p: Pair[i64];
```
```
error: expected 2 types and ]: Pair[A, B]
```

and an error in an instance's method says which instance, as step 78's
did:

```
generic_method_bad.hob:8:20: error: mismatched types: Point and a number
        return b.value * 2;
                       ^
    (in Box[Point].doubled, used at generic_method_bad.hob:20)
```

A panic in one names it too: `at Stack[u8].push`.

Not done: generic unions (`union Maybe[T]`: an error says so), and
generic structures in a part of the kernel (its `.inc` file, step 69,
names each structure; `List[i64]` isn't a name assembly can use).

## Tests

- `programs/generic_structs`: `List[T]` with `push`, `get` (by pointer)
  and `last` (by value), for `i64`, `[]const u8`, `Point` and `f64`;
  `Pair[A, B]` and its sizes; `Node[T]`, which points to its own kind;
  `Holder`, a plain structure holding instances of a structure declared
  after it; generic functions on instances (`sum`, `swap_pair`,
  `length`), their `T` found from a `List[T]`, a `Pair[A, B]`, a
  `?*Node[T]`.
- `programs/generic_struct_trap`: a panic in `Stack[u8].push`.
- `errors/generic_struct_bare`, `generic_type_count`,
  `generic_struct_self`, `generic_method_bad`, `generic_method_tps`,
  `generic_union`: the mistakes.

## Try it

In hobby_os, `edit queue.hob`:

```
import "std";

struct Queue[T] {
    items: [8]T,
    first: i64,
    count: i64,
}

fn Queue[T].put(q: *Queue[T], x: T) {
    q.items[(q.first + q.count) % 8] = x;
    q.count += 1;
}

fn Queue[T].take(q: *Queue[T]) -> T {
    x: T = q.items[q.first];
    q.first = (q.first + 1) % 8;
    q.count -= 1;
    return x;
}

fn main() -> i64 {
    q: Queue[[]const u8];
    q.put("first");
    q.put("in,");
    q.put("first out");
    while q.count > 0 {
        print(q.take());
        print(" ");
    }
    print("\n");
    return 0;
}
```

then `hobc queue.hob` and `queue`.

### Exercises

- **Use it in hobc**: `globals` and `globals_count`, `fields` and
  `fields_count`... as `Table[Global]`s, with one "too many" check. hobc
  is compiled by the seed (step 19), which knows no generics: the seed
  must be made again first (`make seed`, as step 78 did).
- **Generic unions**: `union Maybe[T] { some: T, none: bool }`. A union
  is laid out by `layout_union`: what would it need?
- **Constants as parameters**: `struct Ring[T, N]`, with `items: [N]T`.
  Then `Ring[u8, 64]`.
- **Default methods for every instance**: `fn List[T].len(l: *List[T])`
  is made once per instance that calls it, even when the code is the same
  (it doesn't use `T`). Spot those, and keep one.

## Next

Step 82: private names, and `import ... as`.
