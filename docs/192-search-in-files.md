# Step 192: Search in Files

`find` (step 190) looks through folders from the shell. Files, the file
browser (step 107), gets the same thing for the desktop: **Edit, Find**,
or Ctrl-F, and a name to look for. Files looks in the folder shown and
in every folder below it, and shows what it found as its rows, each by
its path from the folder:

```
Files - "needle" in /
  fs1/deep/needle.txt        14   2026-12-15 10:04
```

What Files does to a row works on these: Enter opens the file (in the
Editor, as always), or goes into the folder; Delete, Copy and Cut, a drag
to another window. Esc, or Backspace, goes back to the folder as it is.
(Rename doesn't: the name typed would be a path, and could move the file
elsewhere. It says to rename it in its own folder.)

## Typing on the status bar

Files has no text box: what to find is typed on the status bar, which
shows it as it's typed:

```
Find: needle_
```

`finding` is true meanwhile, and `key` gives every key to `find_key`
first, as it gives them to `rename_key` while a name is edited (step
110): letters go into `query`, Backspace takes one back, Esc gives up,
Enter looks. `/` can't be typed: it would be a path, and only names are
matched.

## What matches

A word without `*` or `?` matches any name that holds it: `note` finds
`notes.txt` and `my-notes`, the way a search box usually works. With a
`*` or `?`, it's a pattern, as in sh (step 183) and find (step 190):
`*.txt`, `step-??.md`. Both go through std's `name_matches`; a word is
just turned into a pattern first, `note` into `*note*`.

Capitals don't matter: the pattern and each name are lowered before
they're compared, so `*.TXT` finds `hay.txt`. That's what people expect
from a file browser, though sh's wildcards and find do care about
capitals, as on Unix.

## A walk without recursion

find walks with recursion: `walk` calls itself for each folder. Files
does it with a **queue** instead, an array of paths waiting to be looked
in:

```
waiting:  ""          first = 0, last = 1
          "fs1"       added when "" is listed
          "fs1/deep"  added when "fs1" is listed
```

`search_into` takes the path at `first`, lists that folder, adds each
folder in it at `last`, and goes on while `first < last`. The folder
itself is `""`. This goes through the folders level by level
(breadth first), and needs no stack for the levels: Files' main loop
keeps arrays of 256 rows of 48-byte names, and a few levels of recursion
with such arrays on the stack would be a lot of room for a small
program.

The queue has room for 256 folders. A disk with more under the folder
shown has its last folders not looked in; that's a limit, not a crash.

Like find, the walk doesn't go into links (step 189). A link to `..`
would make the queue fill with `up/up/up/...`.

## Paths as names

A row's name is up to 47 characters, as an entry's is (step 137). What
Files found is named by its path from the folder: `fs1/deep/needle.txt`.
Paths longer than 47 characters aren't shown; most aren't.

Why from the folder, and not the whole path? Because all of Files already
works with a row's name joined to the folder: `path_of(name)` gives
`/` + `fs1/deep/needle.txt` = `/fs1/deep/needle.txt`, and that's what
Open, Delete, Copy, Cut and a drag use. Nothing there had to change to
work on found files: paths go through the kernel, which doesn't mind a
name with `/` in it, since that's what a path is.

`go_into` works the same way: Enter on `fs1/deep` makes the folder
`/fs1/deep`, and Files is a file browser again, in that folder.

## Not every second

Files reads its folder again each second, so that a file made in a
Terminal appears without a click (step 107). It doesn't while showing
what Find found: that's every folder below, which on `/` is the whole
disk, each second. The results stay as they were found, until something
Files does itself changes them (a Delete, a Paste: then it looks again),
or Esc.

## The title, with Format

The title says what was looked for, and where:

```
Files - "needle" in /fs1
```

It's built with std's `Format` (step 186): `"Files - \"{}\" in "` takes
the query, and the folder comes after.

## Trying it

```
sh> mkdir a a/b
sh> echo hi > a/b/c.txt
sh> desk
```

Then in Files: Ctrl-F, `c.txt`, Enter; then Enter to open it, or Esc.

## What's next

Steps 189 to 192 grew files: links, find, df and du, and this. The next
four are things to make and play with, starting with shapes and fill in
Sketch.
