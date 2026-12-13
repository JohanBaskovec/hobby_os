# Step 90: uniq, sort -k, wc -l

**Goal:** three small tools that make pipes say more:

```
hobby> sort names.txt | uniq -c | sort -n -r | head -3      the 3 most frequent
hobby> sort -n -k 2 scores.txt                              by the 2nd word, a number
hobby> ls | grep bytes | wc -l                              how many files
```

Each does one thing, reads its input, writes its output. None knows the
others. Together they answer questions none of them was written for:
that's Unix's idea, and our shell has had pipes since step 37.

## uniq

`uniq` prints its lines, but a line the same as the one before only
once:

```
a a b a c c c   ->   a b a c
```

Only the line before counts: the second `a` after `b` is printed again.
That's why uniq comes after sort, which puts the same lines together.
And it's cheap that way: uniq keeps one line, the one before, and prints
as it reads. sort must read everything before printing anything (step
38); uniq can't be fooled into needing more memory than two lines.

Two buffers of 4 KiB: the line before, and the one being read. When a
new line differs, it becomes "the one before", and the next one is read
into the other buffer. They take turns, and nothing is copied. A line
longer than 4 KiB comes in pieces (`read_line`, step 38), compared one
piece at a time.

Options, as Unix's:

| | prints |
|---|---|
| (none) | each line once |
| `-c` | each once, after how many times it came, in 7 columns: `      3 c` |
| `-d` | only the lines that came more than once |
| `-u` | only those that came once |

Seven columns, as GNU's uniq: the counts line up, and `sort -n` skips
the spaces before a number.

## sort -k

`sort -k 2` sorts by the line from its second word on: a KEY. Words are
separated by spaces. `-k 1` is the whole line, less the spaces before it.
With `-n`, the key's number:

```
bob 7                       sort -n -k 2
alice 12          ->        dave 3
carol 7                     bob 7
dave 3                      carol 7
                            alice 12
```

`bob 7` and `carol 7` have the same key: they stay in the order they came
(order.hob's merge sort keeps it, step 80). Unix's sort would compare
the whole lines then; ours keeps the order, as it always has for lines
that compare the same.

A `Line` (sort.hob) had its text and its number; now it has a `key`
too, a slice of its text (no copy), and the number is the key's.
`before` compares the keys. `-k 2` and `-k2` both work, as Unix's.

`ls | sort -n -r -k 2` lists the files, the biggest first: each of ls's
lines is a name, then a size ("hello.txt  67 bytes"), and `number` stops
at the space after 67. (A word is a word: ps's STATE is "sleeping", or
"hart 2", two words. `ps | sort -k 3` sorts some lines by MEMORY and
others by NAME.)

## wc -l

`wc` said "1 lines, 10 words, 67 bytes": for us. A program, or a shell
script, wants the number alone. `-l`, `-w` and `-c` say which, and print
only those, in that order:

```
hobby> wc -l hello.txt
1
hobby> wc -c -l hello.txt
1 67
```

## No data

sort's options were globals with a value: `reverse: bool = false;`. A
value means data, and since step 88, data means a page of its own, and
up to 4 KiB of zeros in the file. A global without a value is 0, false,
in the bss: the same, for free. So sort's and uniq's options have none.
(sort still has data: `order.hob`'s tables for its own tests, which
every program that imports it gets. hobc leaves out functions nobody
calls, step 83, but not globals.)

## Tests

`tests/shell.py`, with uniq on its disk:

- `sort -k 2`, as bytes ("12" before "3"); `-n -k 2`; `-n -r -k2`; `-k 3`
  on lines with two words (all keys empty: the order they came in); `-k`
  without a number, `-k 0`, `-k x`: usage;
- `uniq`, `-c`, `-d`, `-u` on "a a b a c c c"; `sort | uniq -c | sort -n
  -r`, the most frequent first; uniq of its input, a missing file;
- `wc -l`, of a file and of a pipe; `wc -c -l -w` (in the order lines,
  words, bytes); `count 1000 | uniq | wc -l`.

## Try it

In hobby_os:

```
hobby> ls | grep bytes | wc -l
hobby> ls | sort -n -r -k 2 | head -3
hobby> echo pear > f.txt
hobby> echo fig >> f.txt
hobby> echo pear >> f.txt
hobby> sort f.txt | uniq -c
```

How many files, the three biggest, and each fruit with its count.

### Exercises

- **tr**: `tr ' ' '\n'` changes each space into a new line. Then
  `cat notes.txt | tr ' ' '\n' | sort | uniq -c | sort -n -r`: each
  word, and how many times.
- **sort -u**: sorted, each line once: `sort | uniq` in one program. Why
  is it easy, once the lines are sorted?
- **Unused globals**: leave out of the data the globals nobody uses, as
  step 83 does for functions. Then sort has no data. (A global's place
  in the data is given in pass 1, before hobc knows who uses it.)
- **cut**: `cut -d ' ' -f 1`, the first word of each line. Then, for a
  chat log (step 89): who spoke most?

## Next

This was the last of the ten steps planned after step 80. Next, a new
series: a desktop, with windows, a taskbar and a start menu. It starts
with what every window needs: a mouse.
