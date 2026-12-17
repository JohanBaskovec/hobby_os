# Step 210: Interfaces

A function that draws a square wants a `*Square`. One that draws a
rectangle wants a `*Rect`. A list of things to draw, some squares and
some rectangles, had no type at all: Hob's slices hold one type.

Step 209's closures could fake it, a structure of function values for
each thing. This step gives it a name:

```
interface Shape {
    fn area() -> i64;
    fn name() -> []const u8;
}
```

An **interface** lists methods, without code. Any structure that has
them can be a `Shape`:

```
struct Square {
    side: i64,
}

fn Square.area(s: *Square) -> i64 {
    return s.side * s.side;
}

fn Square.name(s: Square) -> []const u8 {
    return "square";
}
```

Nothing says "Square is a Shape": having the methods is enough. Give a
pointer to one where a Shape is wanted, and it becomes one:

```
fn describe(s: Shape) {
    print(s.name());
    print(": ");
    print_int(s.area());
}

describe(&sq);              square: 9
describe(&r);               rectangle: 10

shapes: [2]Shape;
shapes[0] = &sq;
shapes[1] = &r;
```

`s.area()` calls `Square.area` for a square, `Rect.area` for a
rectangle: which one is decided when the program runs, by what `s`
holds.

## The box

A Shape's value is one word: the address of a **box**, made when the
pointer becomes a Shape:

```
 0    the object's address          &sq
 8    its first method's value      Square.area
 16   the second's                  Square.name
```

The methods' values are function values, the cells of step 209. So
calling `s.area()` is loading two words and a call through a value,
with the object as the first argument, as `Square.area(&sq)` would
have:

```
ld   a1, 0(a0)          the object
ld   t3, 8(a0)          the method
mv   t4, a1
...                     the other arguments, as for any call
mv   a0, t4
mv   t6, t3
ld   t5, 0(t6)
jalr ra, 0(t5)
```

The box is made where `&sq` becomes a Shape, `to_interface` in
expr.hob. hobc knows both types there: it finds `Square.area` and
`Square.name`, checks they take and give what the interface says, and
writes the code that fills the box:

```
li    a0, 24            the box's size
call  alloc
mv    t0, a0
sd    t3, 0(t0)         the object (kept in t3 across the call)
auipc a1, ...           Square.area's cell
sd    a1, 8(t0)
auipc a1, ...
sd    a1, 16(t0)
mv    a0, t0
```

A method may take the object as a pointer, `s: *Square`, or as a copy,
`s: Square`: a structure is passed as its address either way, so the
box's call works for both.

A missing method is an error where the conversion is:

```
t.hob:11:16: error: Circle has no method area: it can't be a Shape
    s: Shape = &c;
               ^
```

## Where it's checked

The conversion happens in `compile_expr_to`, which every place that
knows the type it wants goes through: a variable's value, an argument,
an assignment, a `return`. A Shape can also be `null`, like a pointer
or a function value; calling a method of a null one panics.

Like a closure's record, the box is on the heap and isn't freed. Make
the Shapes once, keep them in a list, use them many times.

## Inside hobc

`interface` is a new keyword. The interface becomes a symbol of a new
kind, `Sym.iface`, whose type is of a new kind too, `TypeKind.iface`:
one word, like a pointer. (Not `Sym.interface`: hobc is compiled by
hobc, and `interface` is a keyword now, so it can't be a name, not even
an enumeration's value.) Its methods are kept as
its fields, each one's type a function type with the object first (a
`*u8`: any object) and its offset its place in the box. They're read
in `decl_layout`, with the structures' fields, so their parameters can
be structures declared further down. An error message shows a method
as the interface writes it, without the object: `fn() -> i64`.

Step 83 drops the functions nothing calls. A method reached only
through an interface is never called by name, so `mark_used` now keeps
every method whose name an interface lists.

## Trying it

`tests/programs/interfaces.hob` makes squares and rectangles into
Shapes, puts them in an array, sums their areas, changes one through
its Shape (the square itself grows: the box holds its address, not a
copy), returns one from a function, and checks a null one. Three
programs in tests/errors try a missing method, a method that gives the
wrong type, and calling a method the interface doesn't have.

## What's next

Step 211 lets a `for` loop go through anything that can give its values
one at a time: an iterator.
