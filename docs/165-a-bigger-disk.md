# Step 165: a 32 MiB disk

**Goal:** room to grow. The disk goes from 8 MiB to 32 MiB less a block,
as big as HobbyFS can number.

```
hobby> check
check: 4 files, 2 folders, 64926 blocks free
check: no problems
hobby> journal
Journal: blocks 321 to 595, room for a change of 272 blocks
Changes: 0 since the boot, 0 blocks; the last one, 0 blocks
```

## How big a FAT can be

A FAT entry is 16 bits, and 0xFFFF means "the chain ends here": the
blocks a FAT can number are 0 to 65534, so 65535 blocks, 32 MiB less 512
bytes. Bigger would need 32-bit entries, a new format: FAT16 became FAT32
for the same reason. So the disk tools/mkfs.py makes is that big now:

| blocks | what |
|---|---|
| 0 | the superblock |
| 1-256 | the FAT: 65535 entries (one block of 256 entries is a 128th of the disk) |
| 257-320 | the root folder: 512 entries |
| 321-595 | the journal: a header of 3 blocks, then 272 |
| 596-65534 | file contents and folders |

Nothing reads those numbers as constants: the kernel, the boot loader and
`check` read the layout in the superblock (step 44). What had to grow is
what they keep in memory.

## The kernel

fs.s keeps the whole FAT in memory: 256 blocks, 128 KiB, instead of 64.
Two bitmaps go with it:

- `fs_freed`, a bit per block of the disk: freed by the change being
  made, so not given out again before it's written (step 54). 8 KiB now.
- `fs_fat_dirty`, a bit per block of the FAT: changed, to be written
  (step 55). It was a dword, 64 bits, set with one shift and an `or`;
  it's 32 bytes now, and `fat_dirty` sets the bit: byte `block >> 11`,
  bit `(block >> 8) & 7`. `fs_flush` walks the FAT's blocks and writes
  those whose bit is set.

`check` had a bit per block in its page of work, 2048 bytes for 16384
blocks; 65536 bits take two pages of their own now.

## A journal of 272

A change can touch every block of the FAT: `rm` of a file as big as the
disk frees a block in each of them. The journal must hold such a change
whole, or the kernel stops (better than half of it on the disk): 254
blocks of the FAT have contents, with the root's block that's 255. It
holds 272 now.

Its header gives the count, then where each block goes: 32-bit numbers,
128 in a block. 273 numbers take 3 blocks. A change is made in one
write, the header's: until then, the disk is the old file system. With a
header of 3, which write is that? The first block, the one with the
count: its others are written before it. A cut between them leaves the
first block saying 0, or an older count with the older blocks behind it,
already in place: nothing to do. A small change (127 blocks or fewer)
writes one header block, as before, so a small change costs what it did.

How many header blocks a journal has follows from its size: room for a
number for each of its blocks, and the count. 1 for the journals of 81
blocks before this step, 3 for today's 275. The boot loader (it reads
through the journal, step 54) and mkfs.py (it finishes a change before
touching a disk) follow the same rule.

## Older disks

A disk of steps 137 to 164 has a journal of 80 blocks: too small for a
change to 256 blocks of FAT, but its FAT has 64. The kernel uses a
journal if it has room for a change to the whole FAT, and 16 blocks of
folders: so that disk keeps its journal, and so does a 4 MiB disk of
steps 44-121 (65 blocks, a FAT of 32). Step 122 had stopped using those;
a journal is used again wherever it's big enough. `make run` (mkfs.py)
makes the disk today's, with the same files, as it has since step 122.

## The test

tests/fs.py: a full disk, then `rm` of the file filling it: a change of
255 blocks; disks of steps 44-121, 137-161 and 162-164, each read and
written with its own journal, then made 32 MiB. tests/crash.py: the same
`rm`, its power cut after the header's second block (nothing happened),
then after its first (the change, finished at boot from the journal, by
the kernel the boot loader found through it, and by mkfs.py).

## What's next

Step 166: Pictures reads compressed BMPs.
