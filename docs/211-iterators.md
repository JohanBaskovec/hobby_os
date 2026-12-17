# Step 211: Iterators

A `for` loop could go through numbers, `for i: i64 in 0..n`, and
through a slice or an array, `for x: T in s` (step 57). Anything else,
the lines of a text, the entries of a folder, the numbers a calculation
gives, meant a `while` loop and the bookkeeping by hand: where am I,
is there another, take it, move on.

Now a `for` loop takes an **iterator**: anything with a `next` that
gives the next value and `true`, or `false` when there are no more.

```
struct Countdown {
    left: i64,
}

fn Countdown.next(c: *Countdown) -> (i64, bool) {
    if c.left == 0 {
        return 0, false;
    }
    c.left -= 1;
    return c.left + 1, true;
}

c: Countdown = Countdown { left: 3 };
for i: i64 in &c {
    print_int(i);                   3 2 1
}
```

Three kinds of things can be iterators:

- a pointer to a structure with a method `next(p: *T) -> (V, bool)`,
  as above;
- an interface (step 210) with a method `next() -> (V, bool)`: the loop
  doesn't know what's behind it;
- a function value `fn() -> (V, bool)`. A closure (step 209) keeps where
  it is in its captures:

```
fn squares(limit: i64) -> fn() -> (i64, bool) {
    n: *i64 = alloc(8).ptr as *i64;
    *n = 0;
    return fn() -> (i64, bool) {
        *n += 1;
        if *n * *n >= limit {
            return 0, false;
        }
        return *n * *n, true;
    };
}

for sq: i64 in squares(50) { ... }      1 4 9 16 25 36 49
```

## In std

std gets two iterators, for what programs do most with text:

```
ls: Lines = lines_of(text);
for line: []const u8 in &ls {           each line, without its \n
    ws: Words = words_of(line);
    for word: []const u8 in &ws {       each word, spaces skipped
        ...
    }
}
```

They're small structures, a text and where the next one starts, and
copy nothing: each line is a slice of the text.

## The code

The iterator is computed once and kept in a hidden variable, like a
slice's position in step 57 (the same hidden name, so the first pass
counts it for a register). Each turn calls `next`, tests the `bool` it
gave after the value, and stores the value in the loop's variable:

```
top:
  mv    a0, s1          the iterator
  call  Countdown.next  (an interface's: through its box; a function's:
                         through its value)
  beq   a1, zero, exit  no more
  mv    s2, a0          i = the value
  <the block>
  jal   zero, top       continue: here too
exit:                   break: here
```

The `bool` comes after the value: in `a1` for an `i64`, in `a2` for a
slice (`a0` and `a1`). `compile_for_next` in stmt.hob writes it;
`compile_for_each` sends it there when what follows `in` is a pointer,
an interface or a function value, instead of a slice or an array.

`break` and `continue` work as in any loop. After a `break`, the
iterator is where it stopped: a `Countdown` broken at 3 still has 2
left.

## Trying it

`tests/programs/iterators.hob` goes through a structure's iterator, a
closure's, one behind an interface, std's lines and words (a line with
no words, a last line without a `\n`), and breaks and continues one.


## A field named like a file

`Lines.next` reads `l.text.len`. The Editor wouldn't build with it:
`Lines has no field with this name`. The Editor imports text.hob, and
since step 76 the lexer reads `text.len` as one name: `len`, of the
file text.hob. Here it comes after `l.`, so it's a field's name, and
the next `.len` is that field's length. The lexer now qualifies a name
only when there's no `.` just before it: `l.text.len` is `l`, `text`,
`len`; `text.len` alone is still text.hob's. (A bug since step 76,
found because std is imported everywhere and now has a field called
`text`. tests/programs/field_like_file.hob has a field called `std`.)

## What's next

Step 212 rewrites `sort` with closures and an iterator.
