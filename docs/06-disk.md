# Step 6: A disk and a file system

**Goal:** store files that survive a reboot: a driver for QEMU's virtual
disk, and a file system to organize named files on it.

**Code:**
[`src/disk.s`](../src/disk.s) (the virtio disk driver),
[`src/fs.s`](../src/fs.s) (HobbyFS, the file system),
[`tools/mkfs.py`](../tools/mkfs.py) (creates the disk image on your computer),
[`disk/`](../disk) (files copied onto a new disk),
[`src/shell.s`](../src/shell.s) (new commands `ls`, `cat`, `write`, `rm`, `sector`)

## What you'll see

```
hobby_os 0.6 - booted on hart 0
RAM: 128 MiB at 0x0000000080000000, 32243 pages of 4 KiB free
Virtual memory on (Sv39), page tables use 69 pages
Disk: 2048 KiB (virtio)
File system: HobbyFS, 2 files, 2035 KiB free

hobby> ls
  hello.txt               67 bytes   (first block 21)
  hobbyfs.txt             1305 bytes   (first block 22)
2 files, 2035 KiB free
hobby> write notes.txt Buy milk, then write an OS
Wrote 27 bytes to notes.txt
hobby> cat notes.txt
Buy milk, then write an OS
```

Shut down, run `make run` again: `notes.txt` is still there.

## The disk image

The disk is a file on your computer, `disk.img`: QEMU presents it to our OS
as a disk. `make run` creates it the first time, with
[`tools/mkfs.py`](../tools/mkfs.py), copying in the files from the
[`disk/`](../disk) folder. After that it's kept: whatever you write from
inside hobby_os stays, across reboots, and even `make clean` doesn't touch it.
`make newdisk` starts over from `disk/` (and erases what you wrote).

`mkfs.py` is the one part of this project that isn't assembly: it runs on
your computer, to prepare a disk before the OS ever sees it. "mkfs" means
"make file system": Linux's tool to format a disk has the same name.

## Part 1: the disk driver (virtio)

### What a disk offers

A disk is very simple from the outside: an array of **sectors** of 512 bytes,
numbered from 0. You can do two things: read sector N into memory, or write
memory to sector N. No names, no files: that's the file system's job.

### virtio

Real disk controllers (SATA, NVMe, SD cards) are complicated, each in its
own way. Virtual machines use **virtio** instead: a standard designed for
emulators, where the device and the driver communicate through data
structures in ordinary RAM. QEMU's virt board has 8 virtio slots, at
`0x10001000`, `0x10002000`, ...; the Makefile attaches `disk.img` to the
first one (interrupt 1).

### Setting it up

[`disk_init`](../src/disk.s) follows the handshake from the virtio
specification, writing bits into the `Status` register one at a time:

1. Reset.
2. `ACKNOWLEDGE`: "I see a device."
3. `DRIVER`: "I know how to drive it."
4. Agree on **features**, optional abilities numbered by bits. We only
   accept `VERSION_1` ("I speak modern virtio").
5. `FEATURES_OK`, and check that the device agrees.
6. Set up a **queue** (below), and tell the device its address.
7. `DRIVER_OK`: ready.

It also reads the disk's size from the device's configuration area.

### Requests: descriptors and rings

The queue lives in one page of RAM, in three parts:

```
descriptor table           available ring             used ring
┌───┬──────────────────┐   (driver → device)          (device → driver)
│ 0 │ header ──► next 1│   idx: 5                     idx: 5
│ 1 │ data   ──► next 2│   ring: [0, 0, 0, 0, 0, ...] ring: [0, 0, 0, ...]
│ 2 │ status           │
└───┴──────────────────┘
```

A **descriptor** points to a buffer in memory: its address, its length,
flags, and the number of the next descriptor in the chain. A disk request is
a chain of three:

| Descriptor | Buffer | Direction |
|------------|--------|-----------|
| 0 | header: read or write, and which sector | device reads it |
| 1 | the 512 bytes of data | device writes it (read request) or reads it (write request) |
| 2 | one status byte | device writes it: 0 = success |

To send a request, [`disk_request`](../src/disk.s):

1. fills in the three descriptors,
2. puts descriptor 0's number in the **available ring** and increases its
   `idx`: "a new request is ready",
3. writes 0 to the `QueueNotify` register: "look at queue 0".

The device then does the work, puts descriptor 0's number in the **used
ring**, increases *its* `idx`: "done", and raises an interrupt. The driver
waits until the used ring's `idx` changes, using the same sleep pattern as
the keyboard (interrupts off, check, `wfi`).

### DMA

The device copies the data between the disk and RAM **by itself**, without
the CPU moving a single byte. That's **DMA** (direct memory access), and
it's how all fast devices work: while a big transfer happens, the CPU is free
to do something else.

One consequence: devices don't go through the CPU's page tables. The
addresses in the descriptors are **physical**. Our kernel's memory is mapped
to itself (step 5), so its virtual addresses are physical addresses too, and
we can hand them over as they are.

### Memory ordering

```asm
    sh      zero, Q_AVAIL + 4(t5)   # ring[...] = 0
    fence   rw, rw
    addi    t4, t4, 1
    sh      t4, Q_AVAIL + 2(t3)     # idx = idx + 1
    fence   rw, rw
    sw      zero, VIO_QUEUE_NOTIFY(t0)
```

A CPU may reorder memory writes when it thinks no one can tell the
difference. A program running on that CPU can't, but a device reading RAM
can. If the new `idx` reached memory before the descriptors, the device
would process a half-written request. **`fence`** forbids that: every memory
access before it completes before any access after it.

## Part 2: the file system (HobbyFS)

### The problem

The disk only knows sector numbers. We want to say "the file `notes.txt`".
A file system needs to answer:

- Which files exist? (a **directory**)
- Where on the disk is a file's content?
- Which sectors are free?

### The layout

HobbyFS uses blocks of 512 bytes (one sector each). A 2 MiB disk holds 4096:

```
block 0      superblock    "HOBBYFS", disk size, where the parts below are
blocks 1-16  FAT           one 16-bit number per block of the disk
blocks 17-20 directory     64 entries of 32 bytes: name, first block, size
blocks 21-   data          the files' contents
```

### The FAT: chains of blocks

The **File Allocation Table** has one 16-bit entry per block:

| Entry | Meaning |
|-------|---------|
| `0` | the block is free |
| `0xFFFF` | last block of a file |
| `n` | the file continues in block n |

A file is a **chain**. The directory gives its first block, and the FAT
leads from each block to the next:

```
directory: "hobbyfs.txt", first block 22, 1305 bytes

FAT:  ... [21]=0xFFFF  [22]=23  [23]=24  [24]=0xFFFF  [25]=0 ...
                         │        │        │
                         ▼        ▼        ▼
data:                 block 22 block 23 block 24 (end)
```

To read a file ([`fs_cat`](../src/fs.s)): find its name in the directory,
read the first block, look up the next one in the FAT, and so on, until the
size is reached.

To write one ([`fs_write`](../src/fs.s)): take free blocks (entry `0`) one at
a time, link each to the previous one, write the data, then add the
directory entry. A file's blocks don't need to be next to each other. In the
tests, a file written after deleting `hello.txt` got the chain
`21 → 26 → 27`: it filled the hole, then continued further away. With a FAT,
fragmentation costs nothing. (On a spinning hard disk it would cost speed,
since the head has to move between blocks: that's what "defragmenting" a
Windows disk used to fix.)

To delete one ([`fs_delete`](../src/fs.s)): follow the chain, setting each
entry back to `0`, then clear the directory entry. The data itself isn't
erased, just marked as free. That's why deleted files can often be
recovered, and why erasing a disk for real takes overwriting it.

This is exactly how **FAT**, the file system of USB sticks and SD cards,
works. It was invented in 1977. The real one adds folders, long names, dates
and bigger disks, but the chain of blocks is the same.

### Keeping the FAT in memory

The FAT and the directory together are only 10 KiB, so
[`fs_init`](../src/fs.s) reads them into memory at boot. Looking up a file or
following a chain is then instant: only file contents are read from the disk.
After any change, [`fs_flush`](../src/fs.s) writes them back.

### Order matters: surviving a crash

What if the power goes out in the middle of `write`? `fs_write` writes in a
careful order:

1. the file's contents, into blocks still marked free on disk,
2. then the FAT and the directory.

If the machine stops during 1, the disk still says those blocks are free and
the file doesn't exist: nothing is lost except the new file. If the order
were reversed, the directory could point to blocks full of old garbage.
Real file systems take this much further (*journaling*: writing down what
you're about to do before doing it), but the idea is the same.

### Little-endian, this time

The device tree was big-endian, so we had to rebuild numbers byte by byte.
HobbyFS was designed for our OS, so its numbers are little-endian, like
RISC-V: a plain `lhu` reads a FAT entry. When you design a format, you choose.

## Look at the raw disk

`sector <n>` shows a raw 512-byte sector, with offsets:

- **`sector 0`**: the superblock. `48 4f 42 42 59 46 53 00` is "HOBBYFS",
  then the layout: `00 10 00 00` = 4096 blocks, `01 00 00 00` = FAT at block
  1, `10 00 00 00` = 16 FAT blocks, `11 00 00 00` = directory at block 17...
- **`sector 1`**: the start of the FAT, 2 bytes per block. Blocks 0 to 20
  (the superblock, FAT and directory) are `ff ff`, so they never look free.
  Then you can read the chains: at offset `0x2c` (block 22) is `17 00` =
  block 23, and so on.
- **`sector 17`**: the directory. Names in clear, followed by the first block
  and the size. After an `rm`, the entry is all zeros.
- **`sector 22`**: the first block of `hobbyfs.txt`, readable text.

## Try it

```bash
make run
```

- `ls`, `cat hobbyfs.txt`, `write test.txt Hello disk`, `cat test.txt`,
  `rm test.txt`.
- **Persistence:** write a file, `shutdown`, `make run` again, `ls`.
- **Follow a chain by hand:** `ls` gives `hobbyfs.txt`'s first block. Read
  the FAT with `sector 1`: the entry for block N is at offset N × 2. Follow
  the chain to the end, then check each block with `sector`.
- **Put your own files on the disk:** copy a text file into `disk/` (name of
  23 characters at most), run `make newdisk` (this erases what you wrote from
  inside the OS), then `make run`, `ls`, `cat`.
- **Look from the outside:** after writing a file in hobby_os, find it in
  `disk.img` from your computer, for example with
  `hexdump -C disk.img | less`, at offset block × 512.
- **Exercise: `append <file> <text>`.** Add a line at the end of an existing
  file. You'll need to follow the chain to its last block, fill it, and add
  a new block when it's full.
- **Exercise: `cp <from> <to>`.** Read a file into memory (pages from
  `page_alloc`) and write it under a new name.
- **Exercise: damage the disk and see what happens.** `fs_cat` checks that
  every block number in a chain is a real data block, so a broken chain is
  reported instead of reading random places. Corrupt a FAT entry from your
  computer (for example with a small Python script) and try `cat`.

## Next

Step 7: **user mode, programs and system calls**. Programs will live on this
disk as files. The kernel will load one into memory, give it its own page
table, and run it in user mode, where it can't touch the hardware or the
kernel. To print or read a file, it will ask the kernel with `ecall`: a
system call.
