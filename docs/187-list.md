# Step 187: a list that grows

How many lines will sort read? It can't know until it has read them.
Programs here have answered that question in two ways. Most choose a
number: sh keeps 32 history lines, top shows 20 processes, Files shows
256 files of a folder. That's fine when the number is the program's own
choice, but a file can always be longer than you thought. sort did the other thing:
it doubled its buffer by hand with `resize`, then counted the lines in a
first pass so it could allocate exactly that many `Line`s. That's
twenty-odd lines of code in sort, and every other program that needs
the same thing would write them again.

std now has `List[T]`, a generic structure (step 81), with the doubling
written once:

```
names: List[[]const u8];                // empty, with no memory yet
names.push("ada");
names.push("grace");
for name: *[]const u8 in names.all() {
    print(*name);
}
names.free();
```

## Room, and count

```
struct List[T] {
    items: []T,                         // the room: the list is the first
    count: i64,                         // count of them
}
```

`items` is a block from the heap with room for more than the list has:
the list is `items[0..count]`, and the rest waits for the next pushes.
A List with nothing in it has no block at all: `l: List[i64];` is zero,
so it is ready to use, with no `init` to call (the Map needs one, for
its hash and its comparison).

When the room is full, `push` calls `_grow`, which asks `resize`
(step 133) for twice as much, or 8 items the first time. resize grows
the block where it is if the next bytes are free, and otherwise moves it
and copies the items.

## Why twice

Growing by one item each time would copy the whole list at each push:
1 + 2 + 3 + ... + n copies for n pushes, about n²/2. A million pushes
would mean half a million million copies.

Doubling copies at 8 items, 16, 32, ..., up to n: at most 8 + 16 + ... +
n, which is less than 2n. Spread over n pushes, that's under two copies
for each push, whatever n is: the pushes are *amortized* constant time.
In return, up to half the room can be empty. Go's `append` and Rust's
`Vec` do the same (Go grows big slices by a quarter, not double, to waste
less).

The test pushes 100000 numbers. The room goes 16, 32, ..., 131072:
14 moves at most, not 100000.

## Indexes are checked

```
fn List[T].get(l: *List[T], i: i64) -> T {
    return l.items[0..l.count][i];
}
```

`l.items[i]` would be wrong for an `i` between `count` and the room: it
is inside the block, so the slice's check (step 14) passes, but it isn't
in the list. Cutting the slice to `count` first makes the check the
list's: `get(5)` on a list of 3 is "panic: index 5 out of bounds
(length 3)", with the line in std.hob and the stack trace (step 68) up
to the caller's line. `set`, `pop` and `remove` do the same. Hob has no
`panic()` for a program to call; a slice index is one.

`insert` moves the items after `i` one further, from the end back, so
none is written over before it has been moved. `remove` moves them one
back, from the front. Both take time in proportion to the items after
`i`: a List is fast at its end, not at its start.

## all(): a slice, for a while

`l.all()` is `items[0..count]`: the List's own memory, not a copy. So
everything that takes a slice takes a List: `for x in l.all()`,
`order.sort(l.all(), less)`, `order.is_sorted`. But the next push can
move the block, and an old slice would point to freed memory. Take
`all()` again after you've added items.

## sort, again

sort read everything into a block that doubled by hand, then counted
the lines, allocated that many `Line`s and filled them in a second pass.
Now:

```
data: List[u8];
read_all(&data, input.fd);              // data.append(chunk[0..n]), until the end
lines: List[Line];
split_lines(data.all(), &lines);        // lines.push(Line { ... }), one pass
order.sort(lines.all(), before);
```

The second pass over the data is gone, and so are `read_all`'s `resize`
and its `ok`. One thing changes: out of memory, sort used to say
"sort: out of memory" and exit with 2. A List stops the program as
`alloc` does: "out of memory", and 99.

## The test

tests/programs/std_list.hob watches the room (0, 8 after one push, 16
after nine), uses `get`, `set` and `pop`, inserts and removes at the
start, in the middle and at the end, appends four numbers and sorts the
list with `order.sort`, clears it (the room stays 16), pushes 100000
numbers and adds them up, frees it and checks the heap has 1 MiB back,
and keeps texts and structures in Lists too. sort's own tests in
tests/shell.py run as before.

## Exercises

1. Add `List[T].try_push(x: T) -> bool`, which says false when there's no
   memory instead of stopping the program. Which programs would want it?
2. `remove` keeps the order. Write `swap_remove(i)`, which puts the last
   item in i's place: no items move. When is that fine?
3. A List never gives back room, even when it holds 3 items after a
   million. Make `pop` halve the room when the list fills a quarter of
   it. Why a quarter, and not a half?
4. sh's history keeps 32 lines in a ring (step 181). Would a List be
   better there? What would it cost after a long day?
