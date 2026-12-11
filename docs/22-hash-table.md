# Step 22: A hash table for names

**Goal:** make the compiler find names in a few comparisons instead of
hundreds. Step 21's profiler showed that half of hobc's own time went into
looking up names: is this word a keyword? which symbol is this? which
global is this name? Each answer came from a loop comparing the name with
every candidate. Now three **hash tables** answer them. hobc compiles
itself almost 4 times faster, and writes exactly the same bytes as before.

**Code:**
[`user/hob/lexer.hob`](../user/hob/lexer.hob) (the end: `name_hash`,
`text_slot`, the keyword and symbol tables; `read_token`, `find_keyword`),
[`user/hob/symbols.hob`](../user/hob/symbols.hob) (`global_slots`,
`find_global`, `sym_add_global`)

## What you'll see

The instructions hobc runs to compile a file, counted by QEMU (`-icount`),
from the first pass to the last byte of the program, without the time
spent reading the files:

| Compiling | Step 21 | Step 22 | |
|-----------|--------:|--------:|--:|
| `hobc.hob` (and its 9 parts) | 468 million | 122 million | 3.8× faster |
| `edit.hob` | 42 million | 15 million | 2.8× faster |

(Step 21's lesson said 391 million: it started counting after the first
pass. Names are looked up in the first pass too, so this time it's
counted.)

The programs it writes don't change at all, not one byte: this step
changes how the compiler finds things, not the code it writes. hobc itself
gets 1.8 KB bigger (95,700 bytes), for the new functions.

## Counting the comparisons

The profiler said `equal` took 21% of the time, `find_global` 10%,
`starts_with` 3.5%. But a profiler only sees where `pc` is. It says
`equal` is busy, not who keeps calling it. So I counted, in a copy of
step 21's hobc compiling itself:

| What | How many times | Comparisons |
|------|---------------:|------------:|
| A name: is it a keyword? (`find_keyword`) | 45,516 | 648,672 `equal` |
| A symbol: which one? (`read_token`) | 60,456 | 1,555,388 `starts_with` |
| A global name: where is it? (`find_global`) | 6,660 | 2,646,788 `equal` |

Almost 5 million comparisons, and nearly all of them fail. A name that
isn't a keyword is compared with all 16 keywords. A symbol is compared
with all 43 symbols (to find the longest one that matches). And a global
name is compared with the globals one after another, about 400 of them on
average: hobc has 630, and a name that's new (each declaration checks
that its name is free) is compared with all of them.

The fix isn't to make `equal` faster. It's to call it less.

## Hash tables

Look up a word in a dictionary: you don't read it from the first page.
The word's first letters tell you where to open it. A **hash table** does
the same with any text: a **hash function** turns the text into a number,
and the number says where in a table to look.

```
                   name_hash             & 63
"false"  ──────────────────────>  ...  ───────>  slot 60
```

The table has a number of **slots**, a power of 2 (64 for the keywords),
and the hash's low bits choose one: `hash & 63` is the remainder of the
division by 64, without the division. To put the keywords in the table,
each one goes in its slot. To look up a name, compute its slot and look
there: either the name is there, or it isn't a keyword. One comparison
instead of 16.

A slot holds a number: the index of the text in its list, plus 1. So 0
means empty, and the tables need no other marker.

### Collisions

Two texts can land in the same slot: that's a **collision**. With 16
keywords spread over 64 slots, it happens: `while` and `in` both get 58,
`const` and `false` both 60. The second one goes in the next free slot.
Here is the end of the keyword table:

```
slot   holds     its hash's slot
 58    while     58
 59    in        58   (58 was taken)
 60    const     60
 61    return    59   (59 and 60 were taken)
 62    false     60   (60 and 61 were taken)
 63    -
```

A lookup does the same: start at the name's slot, and go on to the next
one while the slot holds another text. It stops at the text, or at an
empty slot, which means the text isn't in the table. `false` lands on 60
and looks at three slots (`const`, `return`, `false`). `count` lands on 62
(`false`, not it), then 63 is empty: not a keyword, in 2 steps. `x` lands
on 36, which is empty: not a keyword, without comparing anything.

This is called **open addressing** (everything is in the table itself)
with **linear probing** (on a collision, try the next slot). It's the
simplest kind of hash table, and one of the fastest: the slots it looks at
are next to each other in memory.

```
fn text_slot(slots: []i64, texts: [][]const u8, name: []const u8) -> i64 {
    mask: i64 = slots.len - 1;
    i: i64 = name_hash(name) & mask;
    while true {
        n: i64 = slots[i];
        if n == 0 || equal(texts[n - 1], name) {
            return i;
        }
        i = (i + 1) & mask;                 // Taken by another: the next one.
    }
}
```

It returns the slot where the name is, or the empty slot where it would
go. Looking up and adding are then the same call: look at what the slot
holds, or write into it. The loop always ends because the table is never
full.

### How full?

The fewer the empty slots, the longer the runs of taken ones, and the
longer a search walks. The **load factor** α is how full the table is:
taken slots / all slots. With a good hash, Knuth computed the average
number of slots a search looks at:

| α | finds the name | doesn't |
|--:|---------------:|--------:|
| 0.25 | 1.17 | 1.39 |
| 0.5 | 1.5 | 2.5 |
| 0.75 | 2.5 | 8.5 |
| 0.9 | 5.5 | 50.5 |

(½(1 + 1/(1 − α)) and ½(1 + 1/(1 − α)²).) Up to half full, a search is
about as fast as a single comparison. Past that, it gets slow quickly. So
hobc's tables are at most half full:

| Table | Texts | Slots |
|-------|------:|------:|
| keywords | 16 | 64 |
| symbols | 43 | 128 |
| globals | 1,024 at most (630 in hobc) | 2,048 |

A table that can grow needs to grow when it gets half full: make one twice
as big, and put every text in it again (their slots change with the size).
hobc doesn't need that: a program has at most 1,024 globals, a limit that
was already there.

## The hash function

```
fn name_hash(name: []const u8) -> i64 {
    h: i64 = 0;
    for i: i64 in 0..name.len {
        h = h * 31 + (name[i] as i64);
    }
    return (h * 0x2545F4914F6CDD1D) >> 40;
}
```

The loop is the classic: `h = h * 31 + byte`. Every byte changes `h`, and
so does its place: "ab" is 97 × 31 + 98 = 3105, "ba" is 98 × 31 + 97 =
3135. For long names, `h` overflows: the multiplication wraps around,
keeping the low 64 bits. That's fine: a hash doesn't need to mean
anything, only to be the same for the same bytes, and different for
different ones, most of the time.

My first version stopped there, with `return h`, and it worked: the
output was right and hobc 3.7 times faster. But a counter showed that a
search in the lexer's tables looked at almost 2 slots on average. With
tables a quarter or a third full, it should be about 1.3. The table of
symbols, slot by slot (`#` taken, `.` empty):

```
###............................###...##.##########......#.############.......
```

Long runs. A one-character text's hash is its byte: `(` is 40, `)` 41, `*`
42, up to `/` 47, and `:` `;` `<` `=` `>` are 58 to 62. They fill slots
in a row, and any search that lands on a run walks along it. Two-character
symbols aren't much better: `h * 31 + byte` is a small number, and
similar texts get similar numbers. The low bits are not random enough.

The last line **mixes the bits**. Multiplying by a big odd number makes
each bit of `h` change many bits of the product, the high ones most of
all; `>> 40` takes some of those high bits down to where `& mask` will see
them. (The number is one used by a well-known random number generator.
Any big odd number with its bits well spread does the job.) Now:

```
.#....#.#....#......#..#....#..#.#..##.....##.....#..###...#...###.#..#.....
```

| Lexer lookups (hobc compiling itself) | Slots looked at |
|---------------------------------------|----------------:|
| `return h` | 434,358 for 222,335 searches: 1.95 each |
| with the mixing | 318,671: 1.43 each |

As the table above predicts for random hashes. And hobc: 127 million
instructions, then 122.

## The three tables

**Keywords.** The lexer reads a name, then asks `find_keyword` if it's a
keyword:

```
fn find_keyword(name: []const u8) -> i64 {
    n: i64 = keyword_slots[text_slot(keyword_slots, keyword_texts[..], name)];
    if n == 0 {
        return T_NAME;
    }
    return T_FIRST_KEYWORD + n - 1;
}
```

**Symbols.** Here the lexer doesn't know where the text ends: in `a<<=b`,
is it `<`, `<<`, or `<<=`? It wants the longest symbol that matches. The
longest are 3 characters, so it looks up the next 3, then 2, then 1:

```
length: i64 = 3;
while length > 0 {
    if pos + length < src.len {     // (Not past the 0 at the end.)
        n: i64 = symbol_slots[text_slot(symbol_slots, symbol_texts[..], src[pos..pos + length])];
        if n != 0 {
            kind = T_FIRST_SYMBOL + n - 1;
            break;
        }
    }
    length -= 1;
}
```

For a `(`, that's 3 searches, and the first two fail (often without a
single comparison: an empty slot). Still far fewer than 43 `starts_with`.

Both tables are filled the first time a file is read (`lex_tables_init`,
called by `lex_add_file`), from the lists the lexer already had.

**Globals.** `find_global` was the loop over the 630 globals. Now:

```
fn find_global(name: []const u8) -> *Global {
    n: i64 = global_slots[text_slot_global(name)];
    if n == 0 {
        return null;
    }
    return &globals[n - 1];
}
```

`text_slot_global` is `text_slot` again, but the names are in the
`Global` structures (`globals[n - 1].name`), not in a list of texts.
`sym_add_global` checks the name is free with `find_global`, as before,
then puts the new global's number in its slot.

**And the locals?** They're still found by a loop. A function has a few
dozen at most, and they come and go with the blocks: at the end of a
block, its locals disappear. Removing from a table with open addressing
isn't simple. An emptied slot would cut the run of slots a later search
walks along, so it needs a special mark ("deleted": skip me, but don't
stop). For a few dozen names, the loop is fine. The profile agrees:
`find_local` doesn't show up in it.

## A table that made hobc bigger

The first version declared the tables like any array:

```
global_slots: [GLOBAL_SLOTS]i64;
```

hobc got 3.7 KB bigger, much more than the new functions. Comparing the
size of each function before and after showed it: about 40 functions
this step didn't touch had grown by 12 bytes, or 24, or 36..., like
`emit_word` and `put_word`.

A global without a value lives in the **bss**, found from the register
`gp`: `ld a0, 24(gp)`. The offset must fit in 12 bits, up to 2,047. A
global further than that costs 3 more instructions at each use:
`li t1, offset` (2 instructions) and `add t1, gp, t1`. The tables, 1.5
KB of them in `lexer.hob` and 16 KB in `symbols.hob`, pushed the globals
declared after them past that limit: `code_buf`, for one, which every
emitted instruction uses.

So the tables live on the heap, like the compiler's other big buffers,
and only a slice of 16 bytes stays in the bss:

```
fn slot_table(count: i64) -> []i64 {
    slots: []i64 = (alloc(count * 8).ptr as *i64)[0..count];
    for i: i64 in 0..count {
        slots[i] = 0;
    }
    return slots;
}
```

`alloc` returns bytes. `.ptr as *i64` turns their address into a pointer
to `i64`s, and `[0..count]` makes it a slice of `count` of them.

## Checking it

The best check for this step: the new compiler must write **the same
bytes** as step 21's, for the same source.

- **hobc itself**: step 21's hobc and step 22's compile `hobc.hob` into
  the same 95,700 bytes. And the fixed point: hobc compiles itself into
  itself.
- **Every test program**: `tests/run.py --save DIR` keeps the 151
  programs the tests compile. With step 21's hobc (`--hobc`) and step
  22's: `diff -r` finds no difference.
- **The tests**: 289/289. Three of them check a name declared twice (in
  one file, in `std.hob`, and a built-in), which goes through the new
  `sym_add_global`.
- **[`make fuzz`](../tests/fuzz.py)**: 500 random programs, the same.

## Faster, and where the time goes now

The profile of hobc compiling itself, again:

```bash
python3 tools/profile.py user/hobc.hob "hobc hobc.hob" user/hobc.hob user/hob/*.hob
```

```
hobc: wrote hobc (95700 bytes)
226 samples
 52.7%  (the kernel)
  8.4%  read_token
  5.3%  text_slot
  3.1%  compile_cmp
  2.2%  lex_next
  1.8%  equal
  ...
```

`equal` went from 21% to 2%, `find_global` and `starts_with` are gone.
There are about half as many samples: the whole command takes about half
as long (the samples come every few milliseconds of your computer's
time). And
half of what's left is the kernel: reading 11 files and writing one,
sector by sector. The compiler's own work is now spread out, with no
function far ahead of the others.

Steps 20 and 21 made each of hobc's instructions do more. This one made
hobc do fewer things, and gained more than both together. A better
algorithm usually beats a better code generator.

## Try it

```bash
make
```

```bash
make newdisk
```

```bash
make run
```

```
hobby> hobc hobc.hob
```

It's quicker than before. Then on your computer, the profile:

```bash
python3 tools/profile.py user/hobc.hob "hobc edit.hob" user/edit.hob
```

### Exercises

- **One lookup per symbol**: the lexer does up to 3 searches for a symbol.
  Every symbol's first character is enough to know which symbols are
  possible. A table of 256 entries, one per byte, could give the longest
  symbol starting with that byte. Does it make a difference?
- **Count it yourself**: add a counter to `text_slot` (searches, slots
  looked at) and print it at the end of `main`. Then make the tables
  smaller: 32 slots for the keywords, 64 for the symbols. What happens to
  the average? And with a table of exactly 16 slots for the 16 keywords?
  (Careful.)
- **Another hash**: FNV-1a starts with `h: u64 = 0xcbf29ce484222325` and
  for each byte does `h = (h ^ byte) * 0x100000001b3`. Try it with and
  without the final mixing.
- **Growing**: write a table that doubles when it's half full. What does
  each name cost on average, with the copies counted?
- **The locals**: put them in a hash table too, with a "deleted" mark for
  the names whose block ended. Is it faster? (Measure.)

## Next

Back to the code generator: `if a < b` still computes 0 or 1 with `slt`,
then tests it. RISC-V can compare and jump in one instruction.
