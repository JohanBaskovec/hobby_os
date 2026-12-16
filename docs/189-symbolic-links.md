# Step 189: symbolic links

A file lives in one folder, under one name. But sometimes it belongs in
two places: notes you keep in `/disk`, but want at hand in `/work`; a
program's newest version, under a name that doesn't change. Copying it
makes two files that drift apart. A **symbolic link** is a third kind of
entry, beside files and folders: a small file whose contents are a path,
and which the kernel follows wherever a path goes through it.

```
sh> ln -s /disk/notes.txt notes
sh> cat notes                           what /disk/notes.txt holds
sh> ls
  notes -> /disk/notes.txt   link
sh> rm notes                            the link goes; /disk/notes.txt stays
```

Unix has had them since 4.2BSD (1983). Its older **hard links** are
something else: two entries for the same file. HobbyFS can't have those:
an entry is where a file's first block and size are kept (step 29), so
two entries would be two copies of them, which a write to one would not
update in the other. Unix keeps them in the inode, apart from the names.
So `ln` here needs `-s`.

## A third type

An entry's type byte was 0 for a file, 1 for a folder. A link is 2, and
its contents, in its blocks like a file's, are the path it points to:

```
entry:  "notes", type 2, first block 912, 15 bytes
912:    /disk/notes.txt
```

`ln -s` calls system call 48, `symlink(target, path)`, and the kernel's
`fs_symlink` writes it as any file is written: `locked_write`, told by
`fs_write_type` to put `T_LINK` in the entry instead of `T_FILE`. The
target needn't exist when the link is made: links can point nowhere.

A lot of fs.s asked "is it a folder?" as "is its type not 0?". With a
third type that's wrong, so those places compare with `T_FOLDER` now:
deleting (a link isn't an empty folder to check), writing (replacing a
file, not a folder), and the kernel shell's own `ls`.

## Following

A path was turned into an entry in two stages (step 44):

1. `fs_normalize`: as text, from the current folder, without `.`, `..`
   and doubled `/`: `../src/./a.s` -> `/src/a.s`;
2. `fs_walk`: from the root, a name at a time, each one found in the
   folder before it.

A link can be anywhere on the way, so there's a stage between: links.hob's
`fs_follow` walks the path a name at a time too, `/lk`, then `/lk/b`; when
one is a link, it reads its contents and builds a new path: the link's
folder (if the contents don't start with `/`), the contents, then the
rest of the path after the link.

```
/lk2/b         lk2 -> /lk           /lk + /b       = /lk/b
/lk/b          b -> a.txt           /lk + /a.txt   = /lk/a.txt
/lk/a.txt      no link: done
```

The new path is normalized again (the contents may have `..`), and the
walk starts over from the root. When no name is a link, the path is
where everything really is, and `fs_walk` finds it as before.

`fs_lookup`, which reading, opening, listing and `cd` use, follows them
all. A new `fs_lookup_link` follows all but the last name: `rm`, `mv`
and `read_link` act on the link itself. `fs_parent`, which finds the
folder a new name goes in, takes a flag: writing to a link writes where
it points (`echo more >> notes` adds to `/disk/notes.txt`), but `mkdir`,
`mv`'s new name and `ln` itself don't follow one there.

`cd` through a link goes where it points: the current folder is the path
`fs_follow` made, so `pwd` says `/lk`, not `/lk2`. (Unix shells pretend
otherwise, keeping the path you typed, with `pwd -P` for the truth.)

## Loops

```
ln -s y x
ln -s x y
cat x
```

x is y, which is x, which is y... `fs_follow` counts: after 8 links in
one path, it gives up with a new error, -27, "too many links (a loop?)".
Linux allows 40 and calls it `ELOOP`. A legitimate path rarely needs more
than two or three.

## Seeing them

`list` gave an Entry with `folder: bool`, filled from the type byte. The
type is 2 now, and a bool that holds 2 breaks: `!folder` is computed as
`folder xor 1`, which is 3, true. So the kernel writes 1 or 0 for folder,
and another 1 or 0 in the byte after it, `link`, in what was padding:
the Entry is still 72 bytes, and programs compiled before it still read
`folder` right.

`ls` shows a link's target, from system call 49, `read_link`:

```
  a.txt                   6 bytes
  b -> a.txt              link
```

`check` (step 53) checks a link's chain of blocks as a file's.

## The test

tests/shell.py makes a folder, a file in it and a link to the file, and
reads the file through the link; makes a link to the folder and goes
through both links at once; goes into a folder by its link; writes
through a link; makes a link to nothing, and two links to each other;
moves a link with mv; deletes the links with rm, and finds the file still
there.

## Exercises

1. `ls -L` would list what links point to instead. Which system call has
   what it needs?
2. A link's target is read from the disk each time a path goes through
   it. Where could the kernel keep the last few, and when would it have
   to forget them?
3. Files (step 107) shows a link as a file. Opening one that points to a
   folder fails. Make Files go into it instead.
4. `cp -r` (if you write it) must decide: copy a link as a link, or copy
   what it points to? What goes wrong with each, given a loop?
