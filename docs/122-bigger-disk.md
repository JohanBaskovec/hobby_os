# Step 122: an 8 MiB disk

**Goal:** room to rebuild hobby_os inside hobby_os. Step 121's `mk` can
make the kernel and the compiler, but the disk was too small to hold the
result.

```
hobby> mk compiler
hobc -o hobc2 hobc.hob
hobc: wrote hobc2 (281450 bytes)
hobc2 -o hobc3 hobc.hob
hobc: can't write the program (disk full?)
```

## Where the room went

The disk has been 4 MiB since step 44: 8192 blocks of 512 bytes. Since
then it filled up with everything `make newdisk` puts on it: every
program, every source of every program, the kernel's sources (step 25's
`asm` can assemble the kernel inside), and the compiler's. On a fresh
disk, 209 files left 941 blocks free: 470 KiB.

Rebuilding the compiler and checking it, the way the Makefile does
(stage 2, then stage 3, then compare), needs two more copies of hobc:
550 blocks each. It doesn't fit.

## Why not 16 MiB, or 32?

A HobbyFS disk says its own size, in the superblock: the
number of blocks, where the FAT starts and how long it is, where the
root and the journal are. The boot loader and the kernel read those
numbers, so a bigger disk is mostly a bigger number in `tools/mkfs.py`.
Mostly. Each limit in the kernel is a table with a size:

| | 4 MiB | 8 MiB | why it has that size |
|---|---|---|---|
| FAT entries | 8192 | 16384 | 16 bits each: 65536 blocks (32 MiB) at most |
| FAT blocks (`MAX_FAT_BLOCKS`) | 32 | 64 | the kernel keeps the FAT in memory: 32 KiB now |
| `fs_fat_dirty` | 32 bits used | 64 bits used | one bit per FAT block, in one 64-bit word |
| `fs_freed` | 1 KiB | 2 KiB | one bit per block (step 54) |
| `check`'s `seen` | 1024 bytes | 2048 bytes | one bit per block |

`fs_fat_dirty` is the one that decides. Step 55 made the kernel write
only the FAT blocks a change touched, and it remembers which in one
`dword`, a bit each: `fat_set` does `or` with `1 << (block / 256)`, and
`fs_flush` shifts the word right until it's 0. Sixty-four bits, sixty-four
FAT blocks, 16384 blocks: 8 MiB. More would mean an array of words and a
loop around the loop. 8 MiB is enough room for now, so the word stays.

## The layout

```
            4 MiB (steps 44-121)    8 MiB (step 122)
superblock  0                       0
FAT         1-32                    1-64
root        33-48                   65-80
journal     49-113 (65 blocks)      81-161 (81 blocks)
contents    114-8191                162-16383
```

The root moved, so its first block, which names it as a folder (step
29), is 65 now. Nothing has 33 written in it: fs.s reads it in the
superblock, like everything else. (The comment at the top of fs.s did
say 33. Comments are the only part that never reads the superblock.)

## The journal grows too

Step 54's journal holds a change in memory until it's whole, then writes
it: 64 blocks at most. A change is the folder blocks it touched and the
FAT blocks it touched. On a 4 MiB disk, the FAT is 32 blocks: any change
fits, even one touching all of them.

With 64 FAT blocks, it doesn't. Fill the disk with one file and delete
it: the file's chain goes through every block of the FAT, so the change
is 64 FAT blocks and the root's block: 65. `journal_write` returns false
on the 65th, and fs.s stops the kernel. That's what `tests/fs.py` now
does, and it's why the journal has 80 places (`SLOTS`, in journal.hob;
`LOG_SLOTS` in the boot loader, which reads through it):

```
hobby> rm big
hobby> journal
Journal: blocks 81 to 161, room for a change of 80 blocks
Changes: 1 since the boot, 65 blocks; the last one, 65 blocks
```

A test failed on its own, too: `crash.py` copied the kernel and counted
the change: 3 blocks, the entry's and 2 of the FAT. On the new disk, the
copy lands elsewhere, across 3 blocks of the FAT. The test now counts
them itself, from the disk, with mkfs.py's `Disk`: where the copy's chain
goes, which FAT blocks that is.

## Old disks

A 4 MiB disk still boots: the kernel reads its layout. Its journal has 65
blocks, fewer than the kernel wants for a change (81), so the kernel
doesn't use it: changes go straight to their places, as on the 2 MiB disks
from before step 54. `journal` says so:

```
Journal: none on this disk (changes go to their places directly)
```

And `make run` upgrades it: the Makefile runs `mkfs.py disk.img` with
what changed, and mkfs.py, given a disk of any other layout, makes a new
one and copies every file and folder into it (step 44). Your files stay.

## What it costs

Memory, in the kernel: the FAT's copy grows by 16 KiB, `fs_freed` by
1 KiB, the journal by 8 KiB (80 blocks of 512 bytes, in memory until the
change is whole). 25 KiB of `.bss`: the kernel file doesn't grow, it's
zeroes the loader doesn't need to read.

`check`'s work fits in one page: `seen` doubled to 2 KiB, so its list of
folders waiting to be read went from 256 to 128. That's folders waiting,
not folders: a folder is taken off the list when it's read.

And the rebuild fits:

```
hobby> mk compiler
hobc -o hobc2 hobc.hob
hobc: wrote hobc2 (281450 bytes)
hobc2 -o hobc3 hobc.hob
hobc: wrote hobc3 (281450 bytes)
cmp hobc2 hobc3
the same (281450 bytes)
hobby> ls
...
212 files, 0 folders, 3991 KiB free
```

That `Mkfile` is step 123.

## Tests

- `tests/fs.py`: a full disk is now 16221 blocks of one file. Deleting
  it is a change of 65 blocks; `check` finds the disk whole after. A
  disk of the step-44 layout: read, written without a journal, and
  upgraded to 8 MiB.
- `tests/crash.py`: the journal's place on the disk (81 to 161, 80
  blocks), and `cp k2 kernel`'s change counted from the disk.

## Exercises

- Make `fs_fat_dirty` an array of words, and the disk 32 MiB, the most a
  16-bit FAT can number. What else has to grow? (`check`'s `seen` won't
  fit in its page.)
- The kernel keeps the whole FAT in memory. At 32 MiB that's 128 KiB.
  Keep only the FAT blocks in use, in the block cache (step 50), instead.
- `mkfs.py` copies an old disk file by file. Could it grow a disk in
  place, moving only the root and the journal?
