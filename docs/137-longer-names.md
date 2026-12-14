# Step 137: longer names, a new disk format

**Goal:** a file's name could have 23 characters, at most. That was
enough for `hello.txt` and `kernel.s`, not for
`notes-from-the-week-the-disk-format-changed.txt`. Since this step a
name can have 47. That changes what is written on the disk: a new
format, HobbyFS 2. The kernel reads only the new one, and says so when
it's given an old disk; tools/mkfs.py turns an old disk into a new one,
keeping its files.

## An entry of 64 bytes

A folder is a list of ENTRIES, one per file or folder in it (step 29).
Until now an entry was 32 bytes:

```
  0  name           24 bytes, zeros after it ("" = a free entry)
 24  first block    16 bits
 26  type            8 bits: 0 = a file, 1 = a folder
 27  (unused)        8 bits
 28  size           32 bits
```

The name had 24 bytes, its terminating zero included: 23 characters.
It's now 64 bytes:

```
  0  name           48 bytes: 47 characters, and the zero
 48  first block    16 bits
 50  type            8 bits
 51  (unused)        8 bits
 52  size           32 bits
 56  (unused)       64 bits, 0: for step 138
```

The fields after the name are the same, 24 bytes further. The last 8
bytes are free for now: step 138 puts in them when the file was last
changed.

Twice the bytes per entry, so half as many per block: 8 entries in a
block of a folder, not 16. A folder grows by a block every 8 files,
not every 16; a folder of 22 files takes 3 blocks. The root keeps 256
entries: it takes 32 blocks now (65-96), not 16, so the journal moves to
97-177 and the files start at block 178.

## A new magic

The superblock starts with 8 bytes that say "this is HobbyFS": its
MAGIC. It was "HOBBYFS" and a zero. A kernel that reads entries of 64
bytes on a disk of 32-byte entries would see half names, sizes taken for
names, nonsense; and the other way round. So the format gets a new
magic, "HOBBYFS2", and each side checks it. The kernel reads the 8 bytes
as one little-endian number, as the boot loader does (src/boot.s, step
26):

```
    la      t0, fs_super        # Does it start with "HOBBYFS2"? The 8
    ld      t1, SB_MAGIC(t0)    # bytes, read as one little-endian number.
    li      t2, 0x3253465942424f48
    beq     t1, t2, 1f
    li      t2, 0x0053465942424f48  # "HOBBYFS" and a zero: the older format.
    beq     t1, t2, .Lold_hobbyfs
    j       .Lnot_hobbyfs
```

0x48 is "H", the lowest byte, first in memory; 0x32 is "2", the highest,
last. An old disk gets a message of its own at boot, which says what to
do:

```
File system: an older HobbyFS, with names of 23 characters: make the disk again
```

and the shell then says, as for no disk at all:

```
hobby> ls
There's no file system (no disk, or not HobbyFS).
```

## Making the disk again

`python3 tools/mkfs.py disk.img` with a disk of the old format reads
its files, with the old entries, and writes them on a new disk, with the
new ones:

```
disk.img: an older layout: copying its files to a new one
disk.img: HobbyFS, 173 files, 11022 blocks free
```

It already did that for the layouts of steps 44 and 122 (bigger disks,
a bigger FAT, the journal): a disk's FORMAT, what an entry is, is now
one more thing it checks. `make run` and `make screen` run it on
disk.img, so a disk made before this step is upgraded the next time.

mkfs.py knows both formats: `Disk.use_layout(layout, wide)` picks the
size of an entry, its `struct` format and the longest name:

```python
ENTRY = "<48sHBxIQ"         # name, first block, type, (unused), size, (time)
OLD_ENTRY = "<24sHBxI"
```

## The seed kernel

hobby_os builds itself (steps 26 and 121): hobc and asm, hobby_os
programs, compile and assemble its kernel inside QEMU. The first time,
make runs them on seed/kernel, a kernel kept in the repository, so that
a fresh clone can build without a kernel of its own. seed/kernel is
from before this step: it reads the old format only, and doesn't need
to learn the new one. tools/machine.py says which disk the kernel that
runs wants:

```python
LAYOUT_ARGS = (["--old-layout"] if os.path.exists(KERNEL) and os.path.exists(SEED_KERNEL)
               and os.path.samefile(KERNEL, SEED_KERNEL) else [])
```

and tools/hobbuild.py and tools/asmbuild.py pass it to mkfs.py. The
second build, with the new kernel (stage 2), makes disks of the new
format, and checks that the kernel it makes is the same, byte for byte.

## Everything that knew 24

The size of a name was in more places than the file system:

- **src/fs.s**: the entry's offsets; clearing an entry (64 bytes, not
  32: the first try left the last 32 bytes of the old entry, and the
  root's made-up entry, fs_root_entry, read as a file of no name);
  the name copied for `list` and for an open file.
- **src/boot.s**: the boot loader finds "kernel" in the root: its
  offsets, its magic.
- **src/check.hob**: `check` reads every entry: 8 per block.
- **src/file.hob**: an open file remembers its name, to find its entry
  again when it's written (step 35): 48 bytes.
- **src/shell.s**: a program typed without a path is looked for in the
  root: "/" and the name, in a buffer of 64 bytes, not 32.
- **src/proc.s**: a process has a name of 24 bytes, for `ps`. A
  program's file name can now be longer: its first 23 characters.
- **disk/std.hob**: `Entry`, what `list` gives, has a name of 48 bytes:
  it's 64 bytes now (syscall.s's LIST_SIZE), and `FILE_NAME_MAX` is 47.
- **user/files.hob, user/pictures.hob**: their names, and their paths,
  in bigger buffers.
- **user/ls.hob**: `size_of(Entry)` rather than 40; and a space at least
  after a long name, before its size.

The kernel shell's `ls` does the same: sizes in a column, unless a name
is too long for it.

```
hobby> ls
  hello.txt               67 bytes   (first block 178)
  notes-from-the-week-the-disk-format-changed.txt 67 bytes   (first block 179)
```

## The tests

- **tests/fs.py**: a name of 47 characters is taken, one of 48 refused;
  paths of 127 characters, from 2 folders of 47 and a name of 30; a file
  and a folder of 47-character names made by mkfs.py, read by the
  kernel, written in, and read back by `mkfs.py --get`; a disk of steps
  122 to 136 refused, then made again by mkfs.py, its files there.
- **tests/crash.py, tests/boot.py**: entries found at their new
  offsets. A disk without a journal is made by mkfs.py's `Disk`, of the
  new format.
- Every other test runs on disks of the new format, made by make.

## What's next

Step 138 uses the 8 bytes left: when a file was changed, shown by Files
and by `ls -l`.
