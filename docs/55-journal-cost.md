# Step 55: the journal's cost

**Goal:** get back the writes the journal cost. Step 54 made every change
whole or not at all, and doubled the writes: 69 for a 6-byte file. Most
of them weren't needed even before the journal. Counted with `cache`
(its count of writes), on `disk.img`:

| Disk writes | Step 53 (no journal) | Step 54 | Step 55 |
|---|---|---|---|
| `write a.txt hello` | 34 | 69 | 7 |
| `mkdir d` | 34 | 70 | 8 |
| `rm a.txt` | 33 | 68 | 6 |
| `hobc primes.hob` | 55 | 90 | 28 |
| `cp hobc h2` (111 KiB) | 251 | 286 | 226 |
| `asm @kernel.args` (the kernel, 128 KiB) | 323 | 325 | 271 |

Ten times fewer for a small change than with the journal before, five
times fewer than without one. A big file is mostly its contents, written
once whatever we do: 218 blocks of `cp`'s 226.

## Where the writes went

A new file, step 54: 1 block of contents, then 33 blocks of the file
system, each twice (into the journal, then in place), and the header
twice. 33 blocks: one of the root folder (the entry), and the FAT's 32.

`fs_flush` (step 6) writes the whole FAT back, after every change:

```
fs_flush:
    la      t0, fs_fat_start
    ld      a0, 0(t0)
    la      t0, fs_fat_blocks
    ld      a1, 0(t0)           # all 32 of its blocks
    la      a2, fs_fat
    la      a3, fs_meta_write
    call    transfer_blocks
```

Simple, and correct: whatever changed in the FAT in memory, the disk
gets it. But a 6-byte file changes one entry of the FAT: 2 bytes, in one
of its 32 blocks. The 31 others were written as they already were on
the disk. Before step 54, that was 31 wasted writes; with the journal,
62.

## Only the blocks that changed

The FAT changes in memory in two places only: `fat_set` (a chain gets a
next block, a block becomes free) and `alloc_block` (a block taken, the
end of a chain). Each of them now marks the block of the FAT it changed,
in `fs_fat_dirty`: a bit for each of the 32 blocks of the FAT, a block
being 256 entries. ("Dirty" is the usual word: changed in memory, not on
the disk yet.)

```
fat_set:
    la      t0, fs_fat
    slli    t1, a0, 1
    add     t0, t0, t1
    sh      a1, 0(t0)           # The entry, as before.
    srli    t1, a0, 8           # 256 entries per block of the FAT:
    li      t2, 1               # its bit in fs_fat_dirty.
    sll     t2, t2, t1
    la      t0, fs_fat_dirty
    ld      t1, 0(t0)
    or      t1, t1, t2
    sd      t1, 0(t0)
    ret
```

`fs_flush` writes the marked blocks, and clears the marks:

```
fs_flush:
    la      t0, fs_fat_dirty    # s0 = a bit for each block that changed
    ld      s0, 0(t0)
    sd      zero, 0(t0)
    li      s1, 0               # s1 = which block of the FAT
1:  beqz    s0, 3f
    andi    t0, s0, 1
    beqz    t0, 2f
    ...                         # fs_meta_write(fat_start + s1, fs_fat + 512 x s1)
2:  srli    s0, s0, 1
    addi    s1, s1, 1
    j       1b
```

A new file is now 1 + 2 + 1 + 2 + 1 = 7 writes: its contents, its two
blocks into the journal (the entry's, the FAT's), the header, the two in
place, the header. The disk without a journal (step 54's old layout)
gains too: 3 writes, from 18.

The danger of such a saving is a change that isn't marked: the FAT in
memory right, the disk's out of date, and nothing shows it until the next
boot reads the disk's. A block a file has, free on the disk: step 53's
worst damage, without even a power cut. With `alloc_block`'s mark
removed, `tests/crash.py` sees it at once: `write new.txt hello` takes 5
writes, not 7 (the FAT isn't written: the file's one block was taken by
`alloc_block`, and no `fat_set` came after). And a test makes many kinds
of changes (a folder that grows, a file written through `>` and `>>`,
deleted ones), boots again, and asks `check`.

## journal

The shell's `journal` says what went through the journal since the
boot:

```
hobby> write a.txt hello
Wrote 6 bytes to a.txt
hobby> journal
Journal: blocks 49 to 113, room for a change of 64 blocks
Changes: 1 since the boot, 2 blocks; the last one, 2 blocks
```

Room for 64 blocks was a lot before: a change wrote the FAT's 32, and a
few of folders. It's a lot more now: the biggest changes are a few
blocks. (`tests/crash.py` uses
the last one's size to find where to cut `cp k2 kernel`: right after its
header.)

## What a write costs

On QEMU, little: the disk image sits in the computer's memory, and a
write is a copy and an interrupt, tens of microseconds. That's why the
times of `hobc` or `asm` hardly change from step 53 to 55: they're spent
computing. On a real disk, a write costs more: a hard disk turns, and its
head moves, milliseconds for each write somewhere else on the disk. 69
writes there: half a second for a 6-byte file. 7 writes: a twentieth.

## What's left

7 writes, against 3 without a journal: the two blocks twice, and the
header twice. Real file systems save more of it:

- **Without step 4.** The header is cleared so that the next boot doesn't
  copy an old change again over newer blocks. Instead, number the changes
  and add a checksum of the blocks to the header: a header whose
  checksum doesn't match is a change that was never made. Then the next
  change can go after it in the journal, which goes round (a circular
  log), and the header isn't cleared at all. ext4 and XFS work so.
- **Several changes at once** ("group commit"). Ten small files written
  one after the other are ten changes, each writing the same block of
  the FAT and of the folder; together, they'd write each once. ext4
  gathers changes for 5 seconds before writing them: a crash then loses
  the last 5 seconds' changes, but each whole. Our changes are on the
  disk when the system call returns: slower, and nothing lost.
- **One request for several blocks.** The blocks of step 1 follow each
  other in the journal: one request to the disk could write them all,
  rather than one each. A disk is faster at that, and virtio allows it.

## Testing

`tests/crash.py`, with the new numbers: every cut of the four changes
(28 of them now: 7, 8, 6 and 7 writes) leaves the old file system before
the header and the new one after; `mkfs.py` finishing a change of 2
blocks; the loader through the journal, after `cp k2 kernel` (a change
of 3 blocks: its entry, 2 blocks of the FAT), and the disk booted again
holding `kernel` whole; `journal`'s two lines; the disk without a
journal, 3 writes. And many changes, then a boot: `check` finds nothing,
the files hold what was written.

## The cost

| | |
|---|---|
| `fs.s` | `fs_fat_dirty`, marked by `fat_set` and `alloc_block`; `fs_flush` writes the marked blocks |
| `journal.hob` | `journal_command`, the shell's `journal` |
| `shell.s` | `journal` in the list |
| `tests/crash.py` | the new numbers; many changes, then a boot |

## Try it

```
make run
hobby> cache
hobby> write a.txt hello
hobby> cache
hobby> journal
hobby> time hobc primes.hob
hobby> journal
```

### Exercises

- **The busiest block**: which blocks of the FAT does `hobc primes.hob`
  write? (Print them in `fs_flush`.) Why the first ones?
- **Group commit**: commit only every 10 changes, or at `sync`, a new
  system call. How many writes does `asm @kernel.args` take then? What
  does `tests/crash.py` say?
- **Folders**: a folder block is written whole for one entry of 32
  bytes. Could it be less? (Not with a disk that writes 512 bytes at a
  time: why?)

## Next

That's the end of the arc: 53, the power cut, and what it broke; 54, a
journal, so that it breaks nothing; 55, the journal's cost, paid back.
