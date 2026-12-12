# Step 38: small tools that fit together

**Goal:** five small programs, each doing one thing: `cat`, `grep`,
`head`, `sort` and `tee`. Each reads a file, or its standard input, and
writes its standard output. On their own they're not much. With pipes,
they answer questions no single one of them was written for:

```
hobby> ls | grep .hob | sort -r | head -5
```

**Code:** [`user/cat.hob`](../user/cat.hob),
[`user/grep.hob`](../user/grep.hob), [`user/head.hob`](../user/head.hob),
[`user/sort.hob`](../user/sort.hob), [`user/tee.hob`](../user/tee.hob),
[`disk/std.hob`](../disk/std.hob) (`open_input`, `read_line`,
`parse_int`), [`tests/shell.py`](../tests/shell.py)

## What you'll see

```
hobby> ls | grep .hob | sort -r | head -5
  words.hob               2655 bytes   (first block 73)
  wc.hob                  1545 bytes   (first block 690)
  virtio.hob              22562 bytes   (first block 2475)
  upper.hob               878 bytes   (first block 688)
  types.hob               16575 bytes   (first block 1125)
hobby> grep FAT hobbyfs.txt | head -3
Blocks 1 to 16 hold the FAT, the File Allocation Table: one 16-bit number for
continues. A file is a chain: start at its first block, then follow the FAT.
four. Try "ls" to find its first block, then "sector 1" to look at the FAT
hobby> ls | grep .hob | tee hobs.txt | wc
39 lines, 234 words, 2239 bytes
hobby> cat hello.txt hobs.txt | wc
40 lines, 244 words, 2306 bytes
hobby> grep main hobc.hob
...
```

## One thing each

That's the Unix way, as Doug McIlroy summed it up: write programs that
do one thing and do it well; write programs to work together; make text
their common language. None of these five knows the others, or `ls`, or
the shell. They agree on two things only: text comes in lines, and it
comes in on descriptor 0 and goes out on descriptor 1.

| | |
|---|---|
| `cat [files]` | the files, one after the other, or its input |
| `grep [-v] <text> [file]` | the lines with the text in them (`-v`: without) |
| `head [-n] [file]` | the first n lines, 10 if no n is given |
| `sort [-r] [file]` | the lines, in order (`-r`: the other way) |
| `tee [-a] <file>` | its input, to its output *and* into a file |

Plus `wc`, which counts its input since step 36.

## A file, or the standard input

The tools all start the same way. `std.hob` has what they share:

```
input: Input;
if !open_input(&input, "grep", name) {
    return 2;
}
line: [1024]u8;
while true {
    n: i64 = read_line(&input, line[..]);
    if n <= 0 {
        break;                  // The end.
    }
    ...line[0..n], with its "\n" at the end...
}
```

`open_input` opens the file if there's a name, else takes `STDIN`, and
when the file can't be opened it says so on the error output:
`grep: notes.txt: no such file or folder`. `read_line` reads 512 bytes
at a time into `input.buf`, and hands them out a line at a time: one
system call for many lines. A line longer than `line` comes in pieces,
and the last line of a file may have no `"\n"`.

## cat, now a program

Until now `cat` was one of the shell's own commands. It leaves the shell
and becomes `user/cat.hob`:

- as a command of the shell, it had no input: `hello | cat` printed
  nothing. Now it reads its input when it has no file's name;
- the shell's commands can't wait for a full pipe (step 37): their
  output into a pipe stops at 16 KiB. `cat big.txt | wc` would count
  16 KiB at most. A program waits for its reader, as long as it takes;
- it takes several files, and prints them one after the other. That's
  its name: con*cat*enate.

The kernel's `fs_cat`, which only the command used, is gone too.

Its messages change: `cat work` said "That's a folder.", the file
system's message. Now it's `cat: work: that's a folder`, from `std`'s
`error_text`, on the error output, and an exit code of 1. And since they
go to descriptor 2, `cat nothere > x.txt` shows the error on the screen
and leaves `x.txt` empty. With the old `cat`, the message went into the
file (step 36).

## grep

`grep hob notes.txt` prints the lines of `notes.txt` that have `hob` in
them. `contains` tries each place in the line where the text could
start. `-v` prints the others.

Its exit code says if it found any: 0 if it did, 1 if not, 2 for an
error. So `grep` can answer a question: "is there a line with...?".

The name comes from `ed`, Unix's first editor, whose command `g/re/p`
printed (`p`) every line (`g`, globally) that matched a regular
expression (`re`). Ours looks for plain text; a regular expression,
with `.`, `*`, `^`, is an exercise.

## head, and stopping early

`head -3` prints 3 lines, then ends. If its input was a pipe, its read
end goes when `head` ends, and the program writing into it gets a broken
pipe and is stopped (step 37). So:

```
hobby> count 100000000 | head -2
1
2
```

takes no time, although `count` would print 100 million lines. `head`
asks for 2 lines and stops; the pipe stops `count`. (`count` is the
tests' program, in `tests/shell/`.)

## sort

`sort` can't print a single line before it has read them all: the last
one could come first. So it keeps everything in memory:

1. **Read it all.** The program's heap grows with `sbrk` (step 7), a
   piece at a time, right after the last piece: 4 KiB pieces make one
   block. `sort` reads into it, adding a piece when it's full.
2. **Find the lines**: where each one starts and ends, in two arrays.
3. **Sort the line numbers**, not the lines: moving a number is cheaper
   than moving a line. Then print the lines in that order.

The sort is a **merge sort**, from the bottom up. Two sorted lists merge
into one by taking, each time, the smaller of their first two. So: sort
each pair of lines (two lists of one), then merge the pairs into sorted
4s, the 4s into 8s... For n lines, log2(n) rounds of n steps:
10,000 lines take 14 rounds, about 140,000 comparisons. Sorting with
insertion, like a hand of cards, would take up to 50 million.

```
round 1:  [pear] [apple] [fig] [Zucchini]
          [apple pear]   [Zucchini fig]
round 2:  [Zucchini apple fig pear]
```

It's also **stable**: two equal lines keep their order (`take_a` when
they're equal). The order is the bytes': `Z` (90) before `a` (97), and
`10` before `9`. A numeric sort, `-n`, is an exercise.

## tee

`tee list.txt` copies its input to its output and into a file, like a T
fitting on a pipe: one way in, two ways out. In the middle of a line, it
keeps a copy of what goes by:

```
hobby> ls | grep .hob | tee hobs.txt | wc
```

## The arguments are one string

A program gets its arguments as one string (step 7), and `split_word`
cuts it at the spaces. The shell has quotes since step 36, but by the
time a program starts, they're gone: `grep 'a b' notes.txt` gives
`grep` the string `a b notes.txt`, and it looks for `a` in the file `b`.

Unix gives a program its arguments already cut up: an array of strings,
`argv`, one per word, made by the shell with its quotes. Doing the same
here means changing how `proc_spawn` puts the arguments in a program's
memory, and `main`'s parameter. That's an exercise; meanwhile, where the
shell does the work itself, quotes work: `cat < 'my file'`.

## Testing

`tests/shell.py` adds the five tools to its disk. `cat`: two files, a
missing one then a good one (exit code 1), its input, 48,894 bytes
through 3 pipes, the keyboard up to Ctrl-D. `grep`: with and without
`-v`, in a file, none found (exit code 1), no text, a missing file.
`head`: `-3`, 10 lines by default, a file, `count 100000000 | head -2` in
less than 10 seconds, `-x`. `sort`: by bytes, `-r`, its input, `10`
before `2`, 10,000 lines, one line, `<` a missing file. `tee`: to the
next command and into a file, `-a`, no file. And four of them in a row.

`cat` is a program now, so the other tests' disks have it:
`tests/fs.py` checks its new messages, for paths that go into a file or
nowhere.

## The cost

| | |
|---|---|
| the five tools | 366 lines; 6 to 9 KiB each |
| `std.hob` | 246 → 336 lines |
| the kernel | 65,568 bytes: `fs_cat` and the command `cat` are gone (about 90 lines of assembly), but it still fills the same pages |

## Try it

```
hobby> ls | grep .hob | sort -r | head -5
hobby> grep FAT hobbyfs.txt
hobby> grep -v the hobbyfs.txt | head -3
hobby> ls | grep .hob | tee hobs.txt | wc
hobby> cat hobs.txt | sort | head -3
hobby> sort -r hobs.txt | head -1
hobby> cat
type something
(Ctrl-D)
```

### Exercises

- **`grep -c`**: print how many lines, not the lines. And `-i`, which
  ignores capitals.
- **`sort -n`**: in the order of the numbers: `9` before `10`.
- **`uniq`**: print each line once when it's repeated: `sort | uniq`
  lists each different line once.
- **`tail`**: the last n lines. It can't know which they are before the
  end: what must it keep?
- **Regular expressions**: `grep 'h.b'`, `grep '^fn'`, `grep 'x*y'`.
  Rob Pike's 30-line matcher, from *The Practice of Programming*, is a
  good start.
- **`argv`**: give programs their arguments as an array of strings, so
  quotes work for them too. What should `main` receive?

## Next

That closes the arc of steps 35 to 38: descriptors, redirection, pipes,
and tools. The shell now combines programs that don't know each other,
the way Unix has for fifty years.
