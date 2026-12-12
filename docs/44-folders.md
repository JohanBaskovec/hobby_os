# Step 44: folders and pipes, for programs

**Goal:** a shell that is an ordinary program (step 45) has to do what the
kernel's shell does with its own hands: make pipes, change folder, list
them, create and remove them. Until now, programs couldn't. This step
gives them six system calls, and five small programs that use them: `ls`,
`mkdir`, `rm`, `echo` and `pwd`.

```
hobby> /mkdir work
hobby> /echo first note > work/notes.txt
hobby> /ls work
  notes.txt               11 bytes
1 file, 0 folders
```

(The kernel's shell has its own `ls`, `mkdir`, `rm` and `echo`, and its
commands win over programs: `/ls` is the program, in the root folder.
Step 45's shell will have nothing but programs.)

The disk gets bigger too: 4 MiB, and 256 entries in the root folder. With
every program and its source on it, the root had 3 free entries left.

**Code:** [`src/syscall.s`](../src/syscall.s) (calls 20 to 25),
[`src/fs.s`](../src/fs.s) (`fs_entries`), [`src/file.hob`](../src/file.hob)
(`file_pipe_fds`), [`disk/std.hob`](../disk/std.hob) (`pipe`, `list`,
`Entry`, `chdir`, `getcwd`, `mkdir`, `remove`),
[`user/ls.hob`](../user/ls.hob), [`user/mkdir.hob`](../user/mkdir.hob),
[`user/rm.hob`](../user/rm.hob), [`user/echo.hob`](../user/echo.hob),
[`user/pwd.hob`](../user/pwd.hob), [`tools/mkfs.py`](../tools/mkfs.py)
(the new layout), [`tests/programs/folders.hob`](../tests/programs/folders.hob)

## Six system calls

```
20  pipe    a0 = room for 2 numbers                -> 0, or < 0
21  chdir   a0, a1 = a path                        -> 0, or < 0
22  getcwd  a0, a1 = a buffer                      -> the path's length
23  list    a0, a1 = a path, a2 = a buffer,        -> how many entries
            a3 = how many entries fit there           the folder holds, or < 0
24  mkdir   a0, a1 = a path                        -> 0, or < 0
25  remove  a0, a1 = a path                        -> 0, or < 0
```

Most of them are a few lines: the work was done long ago, in `fs.s`, for
the kernel's shell. `chdir`, `mkdir` and `remove` share their code in
`syscall.s`: copy the path into the kernel (`copy_name`, as `open` does),
call `fs_chdir`, `fs_mkdir` or `fs_delete`, and make its error code
negative:

```
sys_chdir:
    la      a2, fs_chdir
    j       path_call
sys_mkdir:
    la      a2, fs_mkdir
    j       path_call
sys_remove:
    la      a2, fs_delete
path_call:
    ...
    call    copy_name
    la      a0, name_buf
    jalr    s0                  # the function
    neg     a0, a0
```

`chdir` changes the **calling program's** current folder: since step 29,
each process has its own (`P_CWD`), copied from its parent's when it
starts. That's why there can't be a `cd` program: it would change its own
folder, then end, and the shell would be where it was. A shell's `cd` must
be the shell's own command, and step 45's will be. (On Unix too, `cd` is
built into every shell.)

`getcwd` copies the current folder's path ("/work") into the program's
buffer, as much as fits, and returns its whole length: a program that
sees a length larger than its buffer knows what's missing. The kernel
keeps "" for the root; it gives "/".

## list

`fs_list`, the kernel's `ls`, prints. A program wants the entries
themselves, to print them its way: sorted, or only some of them, or to
count them. `fs_entries` walks the folder's blocks as `fs_list` does, and
copies each entry into the program's buffer, in a format of its own:

```
struct Entry {
    name: [24]u8,   // its name, then zeros
    size: i64,      // in bytes (0 for a folder)
    folder: bool,
}
```

Not the disk's 32-byte entries: Hob has no 16- and 32-bit numbers to read
them with, and where a file starts on the disk is none of a program's
business. (A program shouldn't depend on the disk's layout: this step
changes it.)

How big must the buffer be? A folder can hold any number of files. So
`list` copies what fits, and returns how many there are: `ls` asks with
room for 32, and if the answer is more, it makes room for all of them and
asks again. (Unix's `getdents` goes the other way: it reads the next few
entries each time, as `read` reads the next bytes.)

Given a file, `list` says -7, "not a folder". `ls notes.txt` then lists
the file's folder, and shows just its line.

## pipe

`pipe(&ends)` makes a pipe, as the shell does for `|` (step 37), and
gives the program two descriptors: `ends[0]` reads what `ends[1]` writes.

```
ends: [2]i64;
_ = pipe(&ends);
pid: i64 = spawn("wc", ends[0], STDOUT);    // wc reads the pipe
_ = close(ends[0]);
_ = write(ends[1], "one\ntwo\n");
_ = close(ends[1]);                         // wc sees the end
_ = wait(pid);                              // "2 lines, 2 words, 8 bytes"
```

Closing matters: `wc` sees the end when no write end is left open. A
program that keeps `ends[1]` open by mistake makes `wc` wait forever. The
kernel's `file_pipe` (step 37) made the pipe; `file_pipe_fds` finds two
free descriptors for it, the lowest ones.

With `spawn` (step 43), that's all a shell needs for `ls | wc`: a pipe,
`ls` spawned with the write end as its output, `wc` with the read end as
its input, and both ends closed in the shell.

## The programs

`ls` sorts the names (an insertion sort: a folder isn't big), pads them to
a column, and counts:

```
hobby> /ls
  asm                     65608 bytes
  asm.hob                 87397 bytes
  ...
125 files, 0 folders
```

It sorts the entries by swapping their 40 bytes, through `*u8`: Hob copies
numbers and pointers, but not whole structures.

`mkdir` and `rm` take several names, and go on after an error, saying what
it was: "rm: work: the folder isn't empty". `echo` prints its arguments,
and `pwd` the current folder. Five programs, 270 lines of Hob, most of it
in `ls`.

`std.hob`'s `error_text` learns the file system's last errors: -5 "no
file system", -9 "the folder isn't empty", -10 "that name is taken", and
-3, which said "the disk is full", now says "the root folder is full".

## A bigger disk

HobbyFS's layout is in its superblock (step 6): how many blocks, where
the FAT and the root folder are. The kernel and the boot loader read it
there, so changing the layout only takes `mkfs.py`, and room for the
bigger FAT in the kernel:

| | before | now |
|---|---|---|
| the disk | 4096 blocks: 2 MiB | 8192 blocks: 4 MiB |
| the FAT | blocks 1 to 16 | blocks 1 to 32 |
| the root folder | blocks 17 to 24: 128 entries | blocks 33 to 48: 256 entries |
| files | from block 25 | from block 49 |

Your `disk.img` holds your files. So `mkfs.py`, given a disk of the old
layout, makes a new disk and copies every file and folder onto it (the
`make` that follows this step does). The kernel still reads old disks:
it only needs the FAT to fit in its 16 KiB (`MAX_FAT_BLOCKS`, 32 now).

One kernel doesn't read the new disks: `seed/kernel`, from step 26,
which the build boots first, to assemble the kernel and compile the
compiler (docs/26-seed-kernel.md). It has room for 16 FAT blocks. Rather
than a new seed, the build gives it disks of the old layout:
`mkfs.py --old-layout`, in `tools/hobbuild.py` and `tools/asmbuild.py`.

## Testing

- [`tests/programs/folders.hob`](../tests/programs/folders.hob), with
  `tests/run.py`: `mkdir` (and a name that's taken, a folder that isn't
  there), `list` of a folder, of a file, of nothing; `chdir` and
  `getcwd`, with `..` and `/`; a spawned `cat` starting in our folder;
  `remove` of a folder that isn't empty, of the root; `list` and `getcwd`
  with no room; addresses that aren't the program's; a pipe to ourselves,
  then to `cat`; and pipes until there are no descriptors left.
- `tests/shell.py`: the five programs from the kernel's shell: sorting,
  `ls` of a file and of several, `pwd` after `cd`, paths from there,
  every error message, `ls | grep`.
- `tests/fs.py`: a full root at 256 entries, a full disk at 8192 blocks;
  then a disk of the old layout, which the kernel reads, and which
  `mkfs.py` turns into a new one with the same files and folders.

## The cost

| | |
|---|---|
| `syscall.s` | 6 system calls, 117 lines |
| `fs_entries` | 90 lines of assembly |
| `file_pipe_fds` | 23 lines of Hob |
| the programs | 270 lines of Hob |

## Try it

```
hobby> /mkdir work work/old
hobby> /echo a first note > work/notes.txt
hobby> /ls work
hobby> cd work
hobby> /pwd
hobby> /ls ..
hobby> cd /
hobby> /rm work
hobby> /rm work/notes.txt work/old work
hobby> time ls
```

### Exercises

- **`ls -l`**: the kernel's `ls` shows where each file starts on the
  disk. Should `Entry` say it? What else could it say (a date: when was
  the file written)? What would that cost on the disk?
- **`rm -r`**: remove a folder and everything in it, with `list` and
  `remove`. In which order?
- **`mv`**: rename a file. With the calls we have, it's a copy and a
  remove. A system call could change just the entry's name: what if the
  new name is in another folder?
- **`du`**: how many bytes a folder holds, with its folders inside.

## Next

The shell, as a program: `sh`, which reads a line, splits it, makes the
pipes, spawns the programs and waits for them, with `cd` and `exit` as
its own commands.
