# Step 54: a journal

**Goal:** make every change to the file system whole, or not at all,
wherever the power goes out. Step 53 cut it after each write of four
changes, and found the file system broken after some of them, and a file
gone after many others. Now:

| Every cut of... | Step 53 | Step 54 |
|---|---|---|
| `write new.txt hello` | 34 writes; broken after 1 of them | 69 writes; never broken |
| `mkdir new` | 34; broken after 1 | 70; never |
| `rm hobbyfs.txt` | 33; broken after 1 | 68; never |
| `write hello.txt bye`, over the old one | 67; broken after 2, no `hello.txt` after 33 more | 69; never, always a `hello.txt`: the old one or the new |

A cut before one write in the middle (the 35th, for a new file) leaves
the file system as if nothing had happened; a cut after it, the change
made, entirely. Nothing else. The price: twice as many writes. Step 55
gets most of them back.

## Write it down first

A change is several blocks: a folder's (the entry), the FAT's. Written
to their places one after the other, there's always a moment when some
are new and some old. No order of the writes avoids it (step 53).

So don't start with their places. Write the whole change somewhere else
first, in a **journal**: "block 33 will hold this, block 1 that, ...".
Then one small write that says "the journal holds a change": the
**header**. Then the blocks to their places. Then the header again, to
say it's done:

```
1.  blocks  -> the journal            (a cut: the header says nothing;
                                       the journal is ignored. No change.)
2.  header: "33 blocks: 33, 1, 2..."  <- THE write. Before it, no change;
                                         after it, the change.
3.  blocks  -> their places           (a cut: the next boot does it again)
4.  header: "0 blocks"                (done)
```

After a power cut, the next boot reads the header. 0 blocks: the cut came
before step 2 (nothing to do: the old file system is whole, its places
weren't touched) or after step 4 (nothing to do either). Some blocks:
the cut came after the change was decided, maybe in the middle of
putting it in its places. Do step 3 again, then 4. Blocks put in place
twice are the same blocks: no harm.

It works because of one thing about the disk: a sector is written whole
or not at all (step 53). The header is one sector. The change hangs on
it.

Databases have done this since the 1970s (a write-ahead log). File
systems took longer: ext3, Linux's, got a journal in 2001, after years of
`fsck` running for an hour at boot after each crash. NTFS, ext4 and XFS
have one. xv6, MIT's teaching OS, has one much like ours.

## On the disk

`tools/mkfs.py` makes room for it after the root folder:

```
block 0          the superblock: now with where the journal is
blocks 1-32      the FAT
blocks 33-48     the root folder
blocks 49-113    the journal: its header, then 64 blocks
blocks 114-8191  file contents, and the other folders
```

The header holds 32-bit numbers: how many blocks the change has, then
where each one goes. The superblock says where the journal is (its
fields 32 and 36); a disk made before has 0 there, and the kernel writes
to it directly, as before. `mkfs.py` given such a disk makes a new one
with the same files, with a journal (as it did for the 4 MiB disks of
step 44): `make run` does that for `disk.img`.

## What goes through it

`journal.hob`, a part of the kernel in Hob, keeps the change being made
in memory: up to 64 blocks, with where each goes.

```
fn journal_write(j: *Journal, block: i64, buf: i64) -> bool {
    slot: i64 = journal_find(j, block);
    if slot < 0 {                       // A block not in the change yet:
        if j.used == SLOTS {            // one more place.
            return false;
        }
        slot = j.used;
        j.target[slot] = block;
        j.used += 1;
    }
    journal_copy(journal_data(j, slot), buf);   // Written twice: the
    return true;                                // newest wins.
}
```

In `fs.s`, the writes of the file system's own blocks (`fs_flush` for the
FAT; `fill_entry`, `delete_entry`, `fs_update_entry` for entries;
`fs_mkdir` for the new folder's block) call `fs_meta_write`, which goes
there. A block written twice in a change takes one place: replacing a
file writes the FAT twice (once the old file is deleted, once the new
one is written) and the entry's block twice. The journal holds each once.
That's why replacing a file costs 69 writes, no more than a new one.

Meanwhile, the change must see itself: after `fill_entry` writes an entry
into the journal, `find_in_folder` reads that folder's block, and must
find the entry. So `disk_read` (in `disk.s`) asks the journal first:

```
disk_read:
    ...
    la      a0, journal         # In the change being made?
    call    journal_read
    bnez    a0, 1f
    ...                         # No: the cache, or the disk.
```

## When a change is done

What's a change? Everything done with the file system's lock (step 51),
from the first `fs_lock` to the last `fs_unlock`. `fs_write` takes it,
deletes the old file, writes the new one, and lets it go: one change.
`fs_open_entry` creating a file calls `fs_write` inside it: still one.
So `fs_unlock` commits, when its count of levels reaches 0, before the
lock is free:

```
fs_unlock:
    ...                         # The last level:
    la      a0, journal         # (with the lock still: the disk wants it)
    call    journal_commit      # the four steps
    ...                         # then the lock is free
```

A change that only read (`ls`, `cat`, a program starting) has no blocks:
`journal_commit` returns at once. No writes.

## File contents: straight to the disk

A file's contents don't go through the journal: a 100 KiB file would
need 200 places in it, and writing them all twice would double the time
to write a file. They go to the disk directly, as before, before the
header.

That's safe for new blocks. Blocks the FAT says are free belong to no
file: writing into them changes nothing anyone can see, until the change
that gives them to a file is made, in the header. A cut before the
header: the contents are in blocks still free, as if never written.

But one kind of free block is a trap: a block freed by the change being
made. Replacing `hello.txt` frees its block, then takes a free block for
`bye`... the same one, the first free. Its contents go to the disk
directly: over the old `hello.txt`'s. And a cut before the header leaves
the old `hello.txt`, as it should, but holding the new text: with the
rule below removed, `tests/crash.py` finds

```
FAIL   cut after 1 writes
     (... 'bye\n\x00\x00\x00\x00\x00...')
```

`cat hello.txt`: 67 bytes, `bye` and zeros. So a block freed by a change
is free only once the change is made. `free_chain` marks it in
`fs_freed`, a bit for each block; `alloc_block` and `count_free_blocks`
skip the marked ones; `fs_unlock` clears them after the commit. (On a
disk almost full, replacing a file now needs room for both, for a
moment.)

ext3 and ext4 do the same by default (`data=ordered`): the file
system's blocks in the journal, file contents written first, directly.

## Everyone reads through it

Three programs read the disk, and each one must finish, or see, a
change the power cut in the middle of:

- **the kernel**: `fs_init` calls `journal_init` before reading the FAT.
  It does step 3 again, then 4, and says so:

  ```
  File system: a change the power cut, finished from the journal (34 blocks)
  ```

- **`tools/mkfs.py`**, on your computer: given a disk whose header lists
  blocks, it puts them in place too, before adding a file. Otherwise it
  would add one to the old FAT, and the kernel, booting next, would put
  the journal's FAT over it.

- **the boot loader** reads the root folder and the FAT to find `kernel`,
  before the kernel runs. A change to `kernel` that the power cut after
  its header: the entry and the FAT are in the journal, not all in their
  places. So `read_buffer`, in `boot.s`, looks for the block in the
  header, and reads it from the journal if it's there. (Only for the file
  system's blocks: the kernel's contents never go through the journal.)

## What it costs

Each block of a change is written twice, plus the header twice. A new
file: 1 block of contents, then 33 blocks (its entry's, the FAT's 32):
1 + 33 + 1 + 33 + 1 = 69 writes, against 34. Most of them are the FAT:
`fs_flush` writes all 32 of its blocks, though a small file changes one
entry, in one of them. Step 55 writes only what changed.

## What it doesn't do

Each change is whole. But a program writing a file makes several
changes: `echo hi > e.txt` creates `e.txt`, empty (one change), writes
its contents (directly, into blocks taken in the FAT in memory), then
closes it, giving the entry its first block and size (another change).
A cut between them leaves an empty `e.txt`: whole, but not what `echo`
wrote. That's what system calls promise, on Unix too: each one, not a
program's work.

And one hole: the blocks an open file took are in the FAT, in memory,
until it's closed. If another program makes a change meanwhile, the FAT
it writes holds them; a cut then, before the file is closed, leaves them
used, in no file: lost. ext3 keeps a list of such files (the "orphans")
in its journal, to free their blocks at the next boot.

## Testing

`tests/crash.py`, again, every cut of the four changes: 276 of them, 3
machines at a time. Each one must leave no problem for `check`, the old
file system before the header's write and the new one from it on (with
`hello.txt` holding its old text, or `bye`), and the boot must say it
finished the change exactly when the header was written. Then:

- a cut in the middle of `mkdir`, then more files and folders: nothing
  broken (in step 53, the damage spread);
- `mkfs.py` adding a file to a disk the power cut after a header: it
  finishes the change first, and the boot finds nothing to do;
- the boot loader: `cp k2 kernel` cut right after the header of its last
  change (closing the file). The loader finds `kernel` whole, through
  the journal, and the kernel it loads finishes the change. With the
  loader not looking in the journal, it doesn't boot;
- a disk of the old layout, with no journal: 18 writes for a new file
  (its FAT is 16 blocks), directly, as before;
- `check`'s problems, on disks broken on purpose.

`tests/fs.py`'s full disk has one block less of contents: the journal
takes 65.

## The cost

| | |
|---|---|
| `journal.hob` (new) | the journal: `journal_init`, `journal_write`, `journal_read`, `journal_commit` |
| `fs.s` | `fs_meta_write`; the commit in `fs_unlock`; `fs_freed`; `journal_init` in `fs_init` |
| `disk.s` | `disk_read` asks the journal first |
| `boot.s` | `read_buffer` reads through the journal |
| `tools/mkfs.py` | the journal on new disks; a change in it finished |
| `tests/crash.py` | every cut: whole or not at all |

## Try it

```
make run
hobby> powercut 40
hobby> mkdir d
```

`make run` again: `mkfs.py` runs first (it puts `kernel` back on the
disk if it's missing), and finishes the change itself, quietly. To see
the kernel do it, boot without `make`:

```
qemu-system-riscv64 -machine virt -bios default -nographic -m 128M \
    -kernel build/kernel -global virtio-mmio.force-legacy=false \
    -drive file=disk.img,if=none,format=raw,id=disk0 \
    -device virtio-blk-device,drive=disk0,bus=virtio-mmio-bus.0
```

Then `check`, and `ls`: `d` is there.

### Exercises

- **The orphans**: at boot, find the blocks the FAT marks used that no
  file has (`check` knows how), and free them. Is it safe? When isn't it?
- **Bigger changes**: what's the biggest change the file system makes?
  Make one that needs more than 64 blocks (the kernel stops: "a change of
  more than 64 blocks"). Could a change be split in two, safely?
- **A checksum**: put a checksum of the journal's blocks in the header.
  Then step 1 and step 2 can be written together, in any order: a header
  whose checksum doesn't match its blocks is a change not made. (ext4's
  `journal_checksum`.)
- **Without step 4**: give each change a number, in the header and in
  the superblock once it's in place. Which writes can go?

## Next

Step 55: the journal's cost. Writing only the blocks of the FAT that
changed, and a few other savings: how few writes can a change take?
