# Step 53: pulling the plug

**Goal:** see what a crash does to the file system. Every change to it is
several writes to the disk, one sector at a time: creating a 6-byte file
takes 34. Between the first and the last, the file system is half
changed. If the power goes out there, the disk stays that way, and the
next boot finds it so.

Two new commands in the shell:

```
powercut [n]    the power goes out after n more disk writes
check           check the file system: is anything broken?
```

```
hobby> powercut 2
powercut: after 2 more disk writes
hobby> mkdir d

[powercut: the power is out]
```

QEMU quits, as a computer unplugged would stop. Boot again:

```
hobby> ls
  ...
  d/                      folder   (first block 4194)
hobby> check
check: d: block 4194 is free in the FAT, but in its chain
check: 141 files, 1 folder, 3998 blocks free
check: 1 problem
```

## What mkdir writes

`fs_mkdir` (step 29) makes a folder in three steps:

1. it takes a free block in the FAT, in memory, and writes zeros there:
   the new folder, empty (write 1);
2. it writes the entry, `d`, in the folder above (write 2);
3. it writes the FAT back to the disk: `fs_flush`, all 32 of its blocks
   (writes 3 to 34).

The power went out after write 2. The entry is on the disk, but the FAT
on the disk is still the old one, where block 4194 is free. Nothing looks
wrong: `ls` shows `d`, and `ls d` shows an empty folder. Until the next
file is written:

```
hobby> write x hello
Wrote 6 bytes to x
hobby> ls d
  hello
                  0 bytes   (first block 0)
hobby> check
check: x: block 4194 is in another chain too (or twice in this one)
```

`fs_write` looks for a free block in the FAT, and finds 4194: free, it
says. It writes `hello` there, and the folder `d` now holds what reads as
an entry named `hello` and a line break. `mkdir d/e` would write an entry
into that block, which is `x`'s. One write that never happened,
and two things share a block. Each change to one changes the other, and
the damage spreads.

That's a crash: not a program that stops, but the disk stopping in the
middle of a change made of several writes.

## powercut

The cut is in `disk.s`, at the device, where every write goes through,
the file system's and anybody else's:

```
disk_device_write:
    la      t0, powercut        # A power cut on the way? It counts
    ld      t1, 0(t0)           # the writes left, + 1: 0 = none.
    beqz    t1, 1f
    addi    t1, t1, -1
    sd      t1, 0(t0)
    beqz    t1, power_out       # This one never reaches the disk.
1:  ...the write, as before
```

`power_out` prints `[powercut: the power is out]` and asks the firmware
to power the machine off (`sbi_shutdown`, as `shutdown` does). The write
that was coming never reaches the disk, nor any after it.

Two assumptions about the disk, which real disks make true with some
effort:

- a sector is written whole or not at all: never half. Disks promise it,
  mostly; file systems that don't trust them add checksums;
- the writes reach the disk in the order they were made, and each one is
  there when the device says it's done. A real disk keeps writes in a
  cache of its own, and may write them in another order: the OS asks it to
  write its cache out (a FLUSH request) where the order matters. QEMU's
  virtio disk writes each one to the image file before it answers.

## check

`check` reads the whole file system, from the root down, and checks that
the folders and the FAT agree. It's `check.hob`, a part of the kernel in
Hob, like the block cache:

- each file's chain, from its first block: blocks for contents, each one
  marked used in the FAT (not 0), ending with `0xFFFF`, as many as its
  size needs;
- each folder's chain the same way, then each entry in its blocks;
- no block in two chains, or twice in one (a loop);
- no block that the FAT marks used, and that no chain went through: a
  **lost** block, never free again.

The heart of it follows a chain, with a bit for each block of the disk
(1 KiB for 8192 blocks, in a page from the page allocator):

```
fn check_chain(w: *Work, e: i64, length: i64, first: i64) -> (i64, bool) {
    b: i64 = first;
    count: i64 = 0;
    while b != FAT_END {
        if b < w.data_start || b >= w.blocks {
            ...("block 5 isn't a block for contents")
        }
        if check_seen(w, b) {
            ...("block 230 is in another chain too (or twice in this one)")
        }
        check_mark(w, b);
        count += 1;
        next: i64 = fat_get(b);
        if next == 0 {
            ...("block 230 is free in the FAT, but in its chain")
        }
        b = next;
    }
    return count, true;
}
```

Folders are read one after the other, from a list: the root, then the
folders found in it, then the ones found in those. (Not recursion: each
call would keep a 512-byte block on the kernel's stack.) Once all of
them are read, every block marked used and not seen is lost.

It runs with the file system's lock (step 51): nothing changes while it
reads. And it only reads. Repairing is another matter: of two files that
share a block, which one is right? Unix's `fsck` asks, and puts the lost
blocks it can make sense of in `lost+found`; Windows 95's ScanDisk made
`FILE0000.CHK` files out of them. Either way, someone has to look.

## Every cut, one after the other

A cut after write 2 of `mkdir` breaks the file system. What about the
others? `tests/crash.py` tries them all. For each of four changes, it cuts
the power after 0 writes, then 1, then 2... up to the last; boots again
each time, and runs `check` and `ls`:

| The change | Its writes | A cut after them breaks it |
|---|---|---|
| `write new.txt hello` | 34: its block, its entry, the FAT | 2 |
| `mkdir new` | 34: its block, its entry, the FAT | 2 |
| `rm hobbyfs.txt` | 33: the entry cleared, the FAT | 1 |
| `write hello.txt bye`, over the old one | 67: the old one deleted, the new one written | 1 and 35 |

One cut out of 34 does damage: that's how little it takes. The others
show the two kinds of damage there are:

- **the entry before the FAT** (`write`, `mkdir`): the entry points to
  blocks the FAT says are free. The worst kind: the next file gets them
  too.
- **the FAT after the entry** (`rm`): the entry is gone, but the FAT still
  marks its 4 blocks used. They're lost: 2 KiB of space, never free
  again, but nothing else is hurt.

And the cuts that break nothing aren't all fine. Replacing `hello.txt`
deletes the old one first (writes 1 to 33), then writes the new one (34
to 67). A cut anywhere from write 2 to write 34 leaves a whole file system,
and no `hello.txt` at all: neither the old text nor the new. `check`
finds nothing wrong: nothing is.

Open files (step 35) work the same way. `echo hi > e.txt` takes 67 writes:
the empty file created (entry, FAT), then its block, then the entry
updated and the FAT again.

## Better orders, and their limit

Some of that is the order of the writes. Write the FAT before the entry,
in `mkdir` and `fs_write`, and the worst a cut can do there is lose
blocks: taken in the FAT, in no file yet. Two owners for a block, never.
That's the rule careful file systems follow: never point to something
before it's ready (the FAT before the entry), never free something
before nothing points to it any more (the entry before the FAT, as `rm`
does). BSD's "soft updates" are built on it.

But orders only choose which damage, not whether. Lost blocks pile up, and
need a `check` that repairs. And replacing a file still goes through a
moment with no file at all. A change made of 67 writes can't happen all
at once just by putting them in a good order.

Unless we write it down first. Before changing anything, write the
change itself somewhere else on the disk: "the entry of `hello.txt` will
hold this, and these 32 blocks of the FAT, that". Then, and only then,
the real places. If the power goes out while writing the note, nothing
was changed: forget it. If it goes out after, the note is complete: the
next boot does it again, from the note. All or nothing. That's a
**journal**, step 54.

## Testing

`tests/crash.py`:

- `check` on a new disk: 3 files, no problems; `powercut` says what's
  coming, and counts the writes down;
- the writes of the four changes above, counted (`cache` counts them);
- each of their cuts, from 0 to the last: 168 of them, 3 machines at a
  time. Each one leaves what the order of the writes predicts: damage
  after write 2 of `write` and `mkdir`, lost blocks after write 1 of
  `rm`, the old file or the new one or neither when replacing one, and
  its contents right;
- the damage spreads: after the cut in `mkdir`, the next file written
  gets the folder's block;
- `check` on disks broken on purpose (in Python, before booting): a size
  its chain doesn't match, a chain that loops, a block that isn't for
  contents, a lost block, an unknown type, a name without an end.

## The cost

| | |
|---|---|
| `disk.s` | `powercut`, counted down in `disk_device_write`; `power_out` |
| `check.hob` (new) | the shell's `check` |
| `fs.s` | `fs_check` (with the lock), `fs_layout` for `check.hob` |
| `shell.s` | `check` and `powercut` in the list |
| `tests/crash.py` (new) | 168 power cuts |

## Try it

```
make run
hobby> check
hobby> powercut 2
hobby> mkdir d
```

`make run` boots `disk.img` itself: after that, the damage is yours
(`make newdisk` makes a new one). Boot again, and see it spread:

```
make run
hobby> check
hobby> write x hello
hobby> check
hobby> ls d
```

### Exercises

- **A better order**: in `fs_mkdir` and `fs_write`, call `fs_flush`
  before `fill_entry`. Change `tests/crash.py`'s predictions to match,
  and run it. What does a cut after write 2 leave now?
- **Repair**: make `check -f` fix what it can: a block free in the FAT
  but in a chain gets marked used (if only one chain has it); lost blocks
  get freed. Which problems can't it fix alone?
- **Fewer writes**: `fs_flush` writes all 32 blocks of the FAT, even when
  one entry changed. Write only the blocks that changed. How many writes
  does `write new.txt hello` take then? (Step 54 needs that.)
- **At boot**: run `check` as the kernel starts, and say so if the file
  system is broken. How long does it take on a full disk?

## Next

Step 54: a journal. Every change to the file system, whole or not at all.
