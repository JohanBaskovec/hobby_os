# Step 202: patch

`diff` (step 201) says how one file became another. `patch` does it
again: given the diff, it makes the same changes to a file.

```
sh> diff list.txt list2.txt > list.diff
sh> patch list.txt list.diff
patch: list.txt: 2 hunks
sh> diff list.txt list2.txt
sh>
```

That's how changes travel: not the whole new file, but the diff, which
is short and says what changed. Whoever has the old file makes it new
with `patch`, and can read the diff first to see what it will do. The
Linux kernel was made that way for years: diffs sent by email, and
`patch` applying them.

```
patch notes.txt changes.diff       the changes, made to notes.txt
patch changes.diff                 to the file the diff's "---" names
patch -R notes.txt changes.diff    undone: "+" lines taken away, "-" put back
```

## Reading a diff

A diff, read by `read_hunks`, is lines. Until the first `@@`, they're
the header: `--- list.txt` says which file the diff was made from, and
that's the file `patch changes.diff` changes. Each `@@ -8,3 +8,4 @@`
starts a hunk, and its numbers say how many lines follow: 3 of the old
file (kept or removed), 4 of the new (kept or added). A hunk becomes:

```
struct Hunk {
    at: i64,                            // where its old lines start: from 0
    old: List[[]const u8],              // the lines it expects: kept, removed
    new: List[[]const u8],              // and what they become: kept, added
}
```

A line ` tea` goes in both lists, `-eggs` only in `old`, `+bread` only
in `new`. Making the hunk is then taking `old`'s lines out of the file
and putting `new`'s in. Its lines are slices of the diff's text, read
into memory once: nothing is copied until the end.

`-R` reads the diff the other way round: `+` lines are the ones
expected, `-` lines what they become, and the numbers after `+` are the
old file's. Undoing a patch is applying it backwards.

## Does it fit?

The file may not be quite what the diff was made from. Someone added
two lines at the top, say: every hunk is now two lines further down.
The context, the lines kept around each change, is what lets patch see
that. It looks for a hunk's `old` lines where the hunk says, then one
line further on, one back, two on, two back... and takes the nearest
place they all are:

```
fn fits(file: [][]const u8, from: i64, near: i64, want: [][]const u8) -> i64 {
    for d: i64 in 0..file.len + 1 {
        if same_at(file, from, near + d, want) {
            return near + d;
        }
        if d > 0 && same_at(file, from, near - d, want) {
            return near - d;
        }
    }
    return -1;
}
```

It says so (`hunk 1: 2 lines further on`), and the next hunks are
looked for that much further on too. A hunk is never looked for before
the end of the one before it (`from`): hunks are in the file's order.

If a hunk's lines aren't anywhere, patch stops, and writes nothing: the
file is left as it was rather than half changed. It also checks one
common reason: the hunk's `new` lines are there instead. Then the
change was made already, and it says so:

```
sh> patch list.txt list.diff
patch: list.txt: hunk 1 is made already (-R undoes it)
```

## Writing it

The new file is a list of lines: those of the old file up to each hunk,
the hunk's `new` lines, and so on, then the rest. They're joined with
`\n` into one buffer from the heap, and written with one `write_file`.
A file can't be half-written by patch failing in the middle: all its
checks are over before the first byte is written.

## What it doesn't do

- One file per diff. (Unix's diff can compare folders, and its patch
  change many files from one diff.)
- When a hunk doesn't fit, Unix's patch can still make the other hunks
  and save the one that didn't fit in a `.rej` file for a person to do
  by hand. Ours stops.
- The context must match exactly: Unix's patch can also try with fewer
  lines of context ("fuzz") when the ones around a change were edited
  too.

## Trying it

```
sh> echo hello > a.txt; echo world >> a.txt
sh> echo hello > b.txt; echo there >> b.txt
sh> diff a.txt b.txt > ab.diff
sh> patch a.txt ab.diff
patch: a.txt: 1 hunk
sh> cat a.txt
hello
there
sh> patch -R a.txt ab.diff
patch: a.txt: 1 hunk
sh> cat a.txt
hello
world
```

## What's next

Step 203: Find and Replace in the Editor.
