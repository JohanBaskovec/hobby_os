# Step 201: diff

Two versions of a file: what changed? `cmp` says whether two files are
the same, byte for byte. `diff` says which lines went and which came,
all through the file:

```
sh> diff list.txt list2.txt
--- list.txt
+++ list2.txt
@@ -1,5 +1,5 @@
 milk
-eggs
+bread
 tea
 apples
 bread
@@ -8,3 +8,4 @@
 rice
 oil
 salt
+pepper
[exited with code 1]
```

A line that starts with a space is in both files, `-` only in the
first, `+` only in the second. The exit code says what it found: 0 the
same, 1 different, 2 a file it couldn't read. So a script can ask:

```
if diff -q a.txt b.txt
    echo the same
end
```

(`-q` says only "a.txt and b.txt differ", or nothing.)

## Which lines changed?

That's not as plain as it looks. Comparing line 1 with line 1, line 2
with line 2 and so on works until one line is added near the top: then
every line after it is "different", one place off. What we want is the
most lines that are in both, in the same order. Those are kept; the
others were removed (from the first) or added (in the second).

Lines of both, in the same order but not necessarily next to each
other, are a *common subsequence*; we want a **longest common
subsequence** (LCS). For `a b c d e` and `b c x e y` it's `b c e`:

```
-a
 b
 c
-d
+x
 e
+y
```

There can be several (`x a x` and `a x x` have `a x` and `x x`); any
one of them gives the fewest changes.

## A table

Let `long(i, j)` be the length of the longest one from line `i` of the
first file and line `j` of the second, to their ends. Then:

```
long(i, j) = 0                                   at the end of either
           = 1 + long(i + 1, j + 1)              if a[i] == b[j]
           = max(long(i + 1, j), long(i, j + 1)) if not
```

If the two lines are the same, keeping them is never wrong. If not, one
of them has to go, and the table says which way keeps more. Each cell
needs only cells below and to the right of it, so the table fills from
the ends back:

```
    i: i64 = n;
    while i >= 0 {
        j: i64 = m;
        while j >= 0 {
            v: i64 = 0;
            if i < n && j < m {
                if equal(a[a0 + i], b[b0 + j]) {
                    v = 1 + _cell(table, (i + 1) * w + j + 1);
                } else {
                    v = max(_cell(table, (i + 1) * w + j), _cell(table, i * w + j + 1));
                }
            }
            _set_cell(table, i * w + j, v);
            ...
```

Then a walk from (0, 0) writes the steps: the same lines, kept, and on
to (i + 1, j + 1); else a removal (i + 1) if that keeps at least as
many, or an addition (j + 1). Removals come first in a change, which is
how diff prints them: the old lines, then the new.

This is *dynamic programming*: a problem made of smaller ones of the
same kind, each solved once and kept in a table rather than worked out
again and again. Without the table, the recursion would try both ways
at every difference: 2 to the power of the number of differences.

## Not too big

The table has (n + 1) x (m + 1) cells. Two files of 3,000 lines would
need 9 million. But two versions of a file are usually mostly the same,
and the same at the start and at the end most of all. So before the
table, `compare_lines` walks over the lines the same at the start, and
those the same at the end, and only the middle goes into the table:
one line changed in a long file is a table of 4 cells.

A cell is 2 bytes (a count of lines below 65,536) and the table comes
from the heap, at most 4 Mi cells (8 MiB). If the middle is bigger than
that, or there's no memory, all of the middle is "removed" and then
"added": a correct diff, only not the smallest.

## compare.hob

That's all in a library, `disk/compare.hob`, because two more programs
will want it: `patch` (step 202) and the Editor (step 204), to mark the
lines changed since the file was saved.

```
import "compare";

old: List[[]const u8] = split_lines(before);
new: List[[]const u8] = split_lines(after);
steps: List[LineStep] = compare_lines(old.all(), new.all());
for s: *LineStep in steps.all() {
    // s.kind: KEPT, REMOVED or ADDED; s.a: the old line, s.b: the new one
}
```

`split_lines` doesn't copy anything: its lines are slices of the text.
A last line without a `\n` counts the same as one with it.

Its tests (step 71) check small cases, among them the LCS above:

```
test "the longest common subsequence" {
    out: [64]u8;                        // b c e kept: 3, the most.
    expect(equal(steps_text("a\nb\nc\nd\ne\n", "b\nc\nx\ne\ny\n", out[..]),
                 "-a b c-d+x e+y"));
}
```

## Hunks

Printing every line of both files with a mark would be long. diff
prints a **unified diff**, as Unix's `diff -u`: only the changes, in
*hunks*, each with up to 3 lines kept around it, its *context*. A
header tells where the hunk is:

```
@@ -8,3 +8,4 @@
```

3 lines of the old file from line 8, 4 of the new file from line 8. One
line is just `-9` (no `,1`); no lines (only additions) is the line they
come after: `-5,0`. Two changes with 6 or fewer kept lines between
them share a hunk: their contexts would overlap.

The context is for whoever reads it, and for `patch` (step 202): it
checks the lines around a change are still there before it changes
anything.

## Trying it

```
sh> echo one > a.txt; echo two >> a.txt; echo three >> a.txt
sh> echo one > b.txt; echo 2 >> b.txt; echo three >> b.txt
sh> diff a.txt b.txt
--- a.txt
+++ b.txt
@@ -1,3 +1,3 @@
 one
-two
+2
 three
[exited with code 1]
```

## What's next

Step 202: patch, which takes a diff and makes the change.
