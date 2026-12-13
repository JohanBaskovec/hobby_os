# Step 74: programs read from the disk as they run

**Goal:** a program starts without its file being read. Each page of it
is read from the disk when the program first touches it: its code when it
first runs there, its data and strings when it first reads them. A file
that changes while its program runs (`hobc hobc.hob`) keeps its old blocks
for the program, until it ends.

## Reading what's used

Until now `proc_spawn` read the whole file into the program's memory
before its first instruction: 237,448 bytes for hobc, 58 pages, 464 reads
of a 512-byte block. To print its usage, hobc needs 4 of those pages.

Step 73 made the stack's pages arrive at a page fault. The file's pages
can do the same: a page fault in the file's room, `USER_BASE` up to the
end of its last page, reads that page from the disk, maps it, and the
program goes on. A jump to code not read yet is an **instruction page
fault** (`scause` 12): its page is read, and the jump is done again.

The kernel, counting pages as it reads them (by hand, once):

| command | pages read | of |
|---|---|---|
| `hello` | 2 | 3 |
| `hobc` (its usage) | 4 | 58 |
| `hobc primes.hob` | 48 | 58 |
| `hobc hobc.hob` | 48 | 58 |

Most of the compiler's code is used to compile anything: 10 pages are
saved. A program with many options, an editor with many commands, does
better. But the main gain is elsewhere: a program starts at once, its
first page read, and the reads are spread over its run. And step 75 builds
on it.

## Where the file is

The kernel needs to find a page of the file without its name: the name
may change, the program runs in another folder. A file in HobbyFS is a
chain of blocks (step 6): its first block, then the FAT says which one
follows. So `proc_spawn` keeps the first block and the size, in the
process's slot:

```
.equ P_EXE,         736         # Its file (step 74): the first block of its
                                # chain on the disk (0: empty, or none)
.equ P_EXE_SIZE,    744         # ... its size, when the program started
.equ P_EXE_KEPT,    752         # 1: the file changed since (or is gone),
                                # its blocks are kept for the program
```

`fs_open_entry` (step 35, made for `open`) gives both, where `fs_read`
gave only the size. The heap still starts after the file's last page:
the room is there, empty.

## fault.hob reads a page

`page_fault` looks at the file's room first:

```
fn page_fault(cause: i64, address: i64) -> i64 {
    if address >= USER_BASE && address < file_end() {
        return file_page(address);      // Its file: code, or its data.
    }
    ...
```

`file_page` takes a zeroed page, reads into it, and maps it, R W X U:

```
fn read_part(first: i64, offset: i64, size: i64, memory: i64) {
    fs_lock();
    block: i64 = first;
    for i: i64 in 0..offset / BLOCK {   // Along the chain, to the block at
        ...                             // offset (the FAT, in memory: no
        block = fat_get(block);         // disk read).
    }
    at: i64 = 0;
    while at < PAGE && offset + at < size && is_data_block(block) != 0 {
        disk_read(block, memory + at);
        block = fat_get(block);
        at += BLOCK;
    }
    for i: i64 in size - offset..at {   // The last block's end, past the
        *((memory + i) as *u8) = 0;     // file's: what was there before.
    }
    fs_unlock();
}
```

A page is 8 blocks, read through the block cache (step 50) with the file
system's lock, as every read of the disk. The last block of a file holds
what an older file left past its end: zeros there, or a program could read
another's data.

The trap handler now SLEEPS, for the disk: other programs run meanwhile.
A system call does that already; a page fault, from a program, is no
different. Since step 51, a process that waits for the disk gives its hart
to the others.

## The kernel's side, again

`check_user_range` maps the stack's pages before the kernel touches them
(step 73). It reads the file's now: `print("hello\n")` passes a string
that's in the file's last page, maybe not read yet. `user_range` does both,
page by page. That may sleep, which `check_user_range` couldn't before:
every caller runs with the kernel lock, as a system call, before taking
any other lock.

But one doesn't: `getcwd` runs without the kernel lock (step 52), and
can't sleep. `syscall_unlocked` asks first whether the buffer's pages are
all there (`user_range_mapped`). If not, the call takes the lock, like any
other.

## A file that changes under its program

```
hobby> hobc hobc.hob
```

hobc writes a new `hobc`, at the end, while it runs. `write_file` frees
the old file's blocks, and writes the new one, perhaps in the same blocks.
If hobc then touches a page it hasn't read yet, a page of its error
messages, it reads it from blocks that are now another file's: the new
hobc's, garbage at that offset. Or another file entirely.

Unix has the same situation with files a program has open, and with the
program's own file: a file removed (or replaced) while it's open stays on
the disk, with no name, until the last program using it closes it. The
same here: `free_chain`, which every removal goes through, asks first:

```
free_chain:
    ...
    call    exe_keeps
    bnez    a0, 2f
```

`exe_keeps` (`proc.s`) looks for a running program whose `P_EXE` is that
chain. If there's one, it's marked `P_EXE_KEPT`, and the chain stays as it
is: marked used in the FAT, in no folder. The new file goes to other
blocks. When the program ends, `proc_exit` calls `exe_exit`: if its
chain was kept, and no other program runs from it, it's freed then, with
the file system's lock, through the journal (step 54) as any change.

`check` (step 53) would call those blocks lost: used, in no file. It asks
`proc_kept` for each slot, and counts them apart:

```
hobby> spin > dots.txt &
[started in the background: pid 1]
hobby> cp hello spin
11911 bytes copied.
hobby> check
check: 24 blocks kept for running programs
check: 6 files, 0 folders, 7474 blocks free
check: no problems
```

If the power goes out meanwhile, they are lost: the journal never heard of
them. `check` finds them on the next boot. Linux's ext4 keeps a list of
such files, "orphans", on the disk, to free them at the next boot.

## Testing

- `programs/exe_rewrite`: a program that replaces its own file with X's,
  goes on, and panics. A panic reads the stack trace's table (step 68),
  the file's last page, read for the first time after the change: from
  the old blocks, the names are right. Without `exe_keeps` (tried once, by
  hand), its output is garbage.
- `fs.py`: `spin` in the background, its file replaced with `cp`: `check`
  counts its blocks as kept, with no problems; when it's killed, they're
  freed, with no problems.
- Every test runs programs, read page by page now.

## Try it

```
make run
hobby> hobc hobc.hob > out.txt &
hobby> ps
  PID  STATE      MEMORY  NAME
    0  hart 0         0K  shell (kernel)
    1  ready       1344K  hobc  (background)
```

(Most of that is its heap: the compiler's tables.) `cp hobc hobc.old`
first, as in step 19, and `cmp hobc hobc.old` after: the same.

### Exercises

- **Read ahead**: when a page of the file is read, read the next one too,
  if it isn't there: the disk is faster with long reads. Count the faults,
  before and after.
- **Read-only code**: map the code's pages R X, without W: a program can't
  overwrite its own code by mistake. hobc would have to say where its code
  ends (and its data starts).
- **Orphans**: write the chains kept for programs to a block of the disk,
  and free them at the next boot, as ext4 does.
- **Give pages back**: a page of the file that the program never wrote is
  still on the disk. When memory runs out, the kernel could free it, and
  read it again at the next fault. That's what Linux does with programs:
  their pages are a cache of their files.

## Next

Start `sh` three times: each one reads its pages from the disk, the same
pages, into three copies in memory. Step 75 shares them.
