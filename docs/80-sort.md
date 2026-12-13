# Step 80: sort, again

**Goal:** a program written again with what Hob learned since it was
written. `sort` (step 38) had a merge sort of its own, for lines only;
`words` (step 15's structures, on the disk) had an insertion sort of its own, for
words only. Now both use one, in a library, `disk/order.hob`: a generic
`sort[T]` (step 78), called as `order.sort` (namespaces, step 76). And
`sort` gets what step 38 left as an exercise: `-n`, numbers in order. And
`-c`: is it sorted already?

```
hobby> sort -n sizes.txt            9 before 10, -1 before 0
hobby> sort -n -r sizes.txt         the biggest first
hobby> sort -c names.txt            nothing printed: in order (exit code 0)
```

## order.hob

```
import "order";

order.sort(lines, before);          // T = Line
order.sort(t.words[0..t.used], more_frequent);     // T = Word
```

```
fn sort[T](xs: []T, before: fn(T, T) -> bool) {
    n: i64 = xs.len;
    other: []T = (alloc(n * size_of(T) + 8).ptr as *T)[0..n];
    width: i64 = 1;
    while width < n {
        i: i64 = 0;
        while i < n {                   // Merge xs[i..mid] and
            mid: i64 = min(i + width, n);   // xs[mid..end] into other.
            end: i64 = min(i + 2 * width, n);
            merge(xs[i..mid], xs[mid..end], other[i..end], before);
            i = end;
        }
        for j: i64 in 0..n {
            xs[j] = other[j];
        }
        width *= 2;
    }
}
```

The same merge sort as step 38's, bottom up, with what it sorts and the
order as parameters. The order is a function (step 63): `before(a, b)`,
must `a` come before `b`? `merge` is generic too, and `sort[Line]`
calls `merge[Line]`: the types are found from the arguments (step 78),
`T` is known inside an instance. `size_of(T)` is the size of a `Line` in
`sort[Line]`: 24 bytes. In `sort[i64]`, 8.

It's **stable**: when neither of two things is before the other, they
keep their order. In `merge`, `a` (the first half) wins a tie:

```
if j == b.len || i < a.len && !before(b[j], a[i]) {
    to[k] = a[i];
```

Stable matters for `sort -n`: "7 cats" and "7 dogs" are the same
number; they stay in the order they came in. And for `words`: the words
seen as often stay in the order they were first seen, as with its
insertion sort. Its output is byte for byte the same as before.

`is_sorted[T]` is the third function: `sort -c` is one call of it.

## Lines, as values

Step 38's sort sorted line NUMBERS: an `[]i64`, and `compare` found the
lines with `starts[i]` and `ends[i]`. "Moving a number is cheaper than
moving a line." But a line was never moved: a line is a slice, 16
bytes, pointing into what was read. Now a line is a structure, and the
structures are sorted:

```
struct Line {
    text: []const u8,                   // without its "\n"
    number: f64,                        // the number it starts with (-n)
}
```

24 bytes, copied whole (step 60). `number` is found once per line,
when the lines are split, not at each comparison: 10,000 lines are
compared 140,000 times.

## The order

`order.sort` calls `before` with two lines, nothing else. So how does
`before` know about `-r` and `-n`? Hob's functions are not closures (a
function value is an address, nothing more, step 63): what it needs that
isn't an argument has to be a global.

```
reverse: bool = false;                  // -r
numeric: bool = false;                  // -n

fn before(a: Line, b: Line) -> bool {
    if reverse {
        return comes_first(b, a);
    }
    return comes_first(a, b);
}
```

`-r` swaps the arguments: `b` before `a`. Lines that are the same are
still not "before" each other, either way: they keep their order with
`-r` too. (Step 38's sort negated the comparison: the same.)

## -n: f64, not f32

```
fn number(text: []const u8) -> f64 {
```

"-2.5 kg" is -2.5. A line without a number counts as 0, as in Unix's
sort. Why f64, now that there's f32 (step 77)? An f32 has 24 bits:
16,777,217 is the first integer it can't hold. `sort -n` on file sizes
would see 16777216 and 16777217 as the same number. An f64 holds every
integer up to 2^53. f32 is for many numbers that need little precision
(pixels, sound); a sort compares numbers someone wrote, all their
digits.

## Two sorts

`words` has its own `sort`, which sorts a `Table`. It still has it:

```
fn sort(t: *Table) {
    order.sort(t.words[0..t.used], more_frequent);
}

fn more_frequent(a: Word, b: Word) -> bool {
    return a.count > b.count;
}
```

Two functions named `sort`: words.hob's and order.hob's. Before step
76, that was an error: one table of names for all the files. Now
`sort` in words.hob means words.hob's, and `order.sort` the other. Its
tests (step 71) didn't change, and pass.

## What it cost

```
              before   after
sort.hob      172      181 lines   (with -n and -c)
order.hob       -      133 lines   (half of them its tests)
```

`sort` is no faster or slower: 10,000 lines in about 0.12 s either
way. The program is a little bigger, 17,479 bytes instead of 15,106:
`-n` and `-c`, and `order.hob`'s test helpers (`less`, `Pair`...),
which are compiled into every program that imports it, used or not.
hobc compiles what it reads.

## Tests

- `tests/programs/disk_order.expect`: `hobc -t order.hob`, then
  `order_test` (`DISK_TESTED`, step 71): numbers, slices (`T = []const
  u8`), structures with the same keys (stable), nothing and one thing,
  and `is_sorted` seeing what isn't.
- `disk_words.expect`: words' tests, unchanged, now through `order.sort`.
- `tests/shell.py`: `sort -n`, `sort -n -r` (the same numbers keep their
  order), `sort -c` both ways, a wrong option; and step 38's: bytes, `-r`,
  pipes, 10,000 lines.

## Try it

```
hobby> echo 10 > n.txt
hobby> echo 9 >> n.txt
hobby> echo -1 >> n.txt
hobby> sort n.txt
-1
10
9
hobby> sort -n n.txt
-1
9
10
hobby> sort -c n.txt
hobby> sort -n -c n.txt
sort: not in order
[exited with code 1]
```

(`sort -c n.txt` says nothing: by the bytes, it's in order.)

And a sort of your own: `import "order";`, a structure, a `before`, and
`order.sort(things[..], before)`.

**Exercises.**

- `sort -k 2`: by the second word of each line.
- `uniq` (step 38's other exercise): `sort | uniq`.
- `mandel.hob` in f32 (step 77): is the picture the same? Where does it
  change, if you zoom in?

## Next

That's the end of steps 76-80: namespaces, f32, generics, nc, and a
program written again with them.
