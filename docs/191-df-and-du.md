# Step 191: df and du

Two questions come up as a disk fills: *how much room is left?* and *what
took it?* Unix answers them with two little programs, and so do we:

```
sh> df
    size        used        free   use
 32607 K      5310 K     27297 K   17%
sh> du dt
       5 K  dt/sub
       6 K  dt
```

`df` ("disk free") asks the kernel about the whole disk. `du` ("disk
usage") adds up what the files in a folder take. They come at the same
number from opposite ends, and, as on Unix, they don't agree. Why is the
most interesting part of this step.

## Blocks

HobbyFS (step 29, and fs.s's first comment) cuts the disk into blocks of
512 bytes. A file takes whole blocks, a chain of them in the FAT: a file
of 1 byte takes a block, one of 513 bytes takes two. So the room a file
*takes* is not its size:

```
blocks = (size + 511) / 512
```

`count 1000 > dfa.txt` writes the numbers 1 to 1000, a line each: 3893
bytes, so 8 blocks (4096 bytes; 203 of them unused, in the last block).
That's the test: `df -b` shows exactly 8 more blocks used after it.

Both programs show K by default, a KiB of 1024 bytes, which is two
blocks. `-b` shows blocks instead, with no rounding.

## df: from the kernel

The kernel has known how full the disk is since the About box (step 132):
system call 42, `system_info`, counts the FAT's free entries (0 means
free) and gives the number of blocks for contents beside it. df only has
to print them:

```
used    = blocks - free
use %   = used * 100 / blocks, rounded up
```

Rounded up, as Unix's df does: a disk shown as `100%` really is full, not
99.6% full.

The four numbers come out through one `Format` (step 186):

```
"    size        used        free   use\n{8} K  {8} K  {8} K  {3}%\n"
```

`{8}` is a number padded on the left to 8 characters, so the columns
line up under their titles whatever the sizes.

## du: from the files

du walks the folders as find does (step 190): list a folder, add up its
files' blocks, call itself on each folder in it, add what that returns.
Each folder gets a line once everything under it is counted, so a
folder's line comes *after* the folders in it:

```
sh> du dt
       5 K  dt/sub          n.txt: 8 blocks; sub's own entries: 1 block
       6 K  dt              a.txt: 1 block; dt's entries: 1; sub: 9
```

### A folder's own blocks

A folder is a chain of blocks too (step 29), of 64-byte entries, 8 to a
block. It starts with one block, even when it's empty, and gets another
each time it fills up. du counts them: `ceil(n / 8)`, and at least 1.

That's an estimate from the outside. A folder that once held 9 entries
has two blocks; delete 8 of them and it still has two (fs.s doesn't give
a folder's blocks back), but du counts one. A program can only see what
`list` tells it, and `list` gives the entries, not the chain.

### Links

A link (step 189) is an entry whose contents are a path: it takes the
blocks of that path, usually one. du counts that, and doesn't go through
the link: a link to `..` would have it count the folder above, inside
itself, again and again.

`-s` prints only the total for each folder given; nothing else changes.

## Why they don't agree

Add up `du /` and you'll get less than df's `used`. The differences:

- **The journal.** Every change to the file system goes through a
  journal first (step 54): blocks 321 to 595, in the contents' part of
  the disk. They're marked used in the FAT, so df counts them; no file
  holds them, so du can't see them.
- **The root.** The root folder has fixed blocks, 257 to 320, before the
  contents begin. df doesn't count them (they're not "for files"); du
  counts the root as any folder, a block for each 8 entries.
- **Folders that shrank**, as above.

Unix has its own list: blocks for indirect pointers, space reserved for
root, files that were deleted while a program still had them open (df
sees their blocks; du can't find their names). "df and du disagree" is a
question every Unix administrator meets once.

Neither number is wrong. df says what you have left to use. du says
where the rest went, as far as files can tell.

## Trying it

```
sh> df
sh> count 1000 > big.txt
sh> df -b
sh> du -b .
sh> rm big.txt
sh> du -s /
```

## What's next

Step 192 brings finding files to the desktop: Find in Files, looking
through a folder and all those below it.
