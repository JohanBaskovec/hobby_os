# Step 212: sort, rewritten

Steps 80 and 187 rewrote `sort` with what Hob had just learned:
generics, namespaces, std's List. Steps 209 to 211 gave Hob closures,
interfaces and iterators; this step tries them on the same program, to
see what they change in code that already worked.

## The order, before

`sort` takes options: `-r` reverses the order, `-n` compares numbers,
`-k 2` compares from the second word on. `order.sort` takes the order as
a function, `before(a, b)`, and calls it with two lines: nothing else.
So the options had to reach `before` some other way: globals.

```
reverse: bool;                          // -r
numeric: bool;                          // -n
field: i64;                             // -k

fn before(a: Line, b: Line) -> bool {
    if reverse {
        return comes_first(b, a);
    }
    return comes_first(a, b);
}

fn comes_first(a: Line, b: Line) -> bool {
    if numeric {
        return a.number < b.number;
    }
    ...
}
```

Every comparison, a million of them for a big file, asked the same
questions again: reversed? numbers?

## The order, now

The options are main's locals, and main makes the order from them, once:

```
before: fn(Line, Line) -> bool = fn(a: Line, b: Line) -> bool {
    return text_before(a.key, b.key);
};
if numeric {
    before = fn(a: Line, b: Line) -> bool { return a.number < b.number; };
}
if reverse {
    forward: fn(Line, Line) -> bool = before;
    before = fn(a: Line, b: Line) -> bool { return forward(b, a); };
}
order.sort(lines.all(), before);
```

The reversed order is a closure around the other one: it captures
`forward`, the order it reverses, and calls it with the lines swapped.
The globals are gone, and each comparison does only its own work.

(`forward` is a copy: `before` changes afterwards, and the closure
keeps the order it was made with. Capturing `before` itself would have
made a closure that calls itself.)

## The lines

`split_lines` went through the bytes looking for `\n`, with the special
case of a last line without one. std's `Lines` (step 211) does exactly
that, so the loop that fills the list is now:

```
each: Lines = lines_of(data.all());
for text: []const u8 in &each {
    k: []const u8 = key(text, field);
    lines.push(Line { text: text, key: k, number: number(k) });
}
```

`key` takes `field` as a parameter now, since it's no longer a global.

## And interfaces?

Nothing in `sort` wanted one: there's one kind of line, and one order
at a time. An interface is for values of different types used the same
way (step 210's shapes); a closure is enough when it's one function.
Rewriting a program is also a way of finding out which new tool fits
it, and which doesn't.


## What hobc left out

The first build of the new sort stopped: `hobc: Lines.next is called,
but its code was left out (a bug in hobc)`. Step 83 drops the functions
nothing names, and nothing names `Lines.next`: the `for` calls it. In
step 211's tests an interface had a `next`, which keeps every method of
that name (step 210), so they didn't see it. Now `scan_body` counts each
`in` as a use of any type's `next`, as `x.next` would be.
tests/programs/iterator_alone.hob is an iterator with no interface in
sight.

## Trying it

The shell tests of steps 80 and 90 (`sort`, `-r`, `-n`, `-k`, `-c`, a
last line without `\n`, the same keys staying in order) pass unchanged:
the program does what it did. `sort` is 15 lines shorter.
