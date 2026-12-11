# Step 29: folders

**Goal:** HobbyFS gets folders. `mkdir notes`, `cd notes`, `cd ..`, and
paths everywhere a file's name goes: `cat notes/todo.txt`, `hobc
work/prime.hob`, `cp ../a.txt b.txt`. Until now every file was in one
directory of 128 entries, and hobby_os's own files take 69 of them.

**Code:** [`src/fs.s`](../src/fs.s) (rewritten around paths),
[`src/boot.s`](../src/boot.s),
[`src/proc.s`](../src/proc.s) (`P_CWD`, `proc_cwd`),
[`src/shell.s`](../src/shell.s) (`cd`, `mkdir`, the prompt),
[`tools/mkfs.py`](../tools/mkfs.py), [`tests/fs.py`](../tests/fs.py)

## What you'll see

```
hobby> mkdir work
hobby> cd work
hobby:/work> write todo.txt Learn RISC-V
Wrote 13 bytes to todo.txt
hobby:/work> ls
  todo.txt                13 bytes   (first block 1790)
1 files, 0 folders, 1152 KiB free
hobby:/work> cat ../hello.txt
Hello! This file was copied onto hobby_os's disk by tools/mkfs.py.
hobby:/work> hello
Hello from Hob!
hobby:/work> cd ..
hobby> ls
  ...
  work/                   folder   (first block 1789)
69 files, 1 folders, 1152 KiB free
hobby> rm work
The folder isn't empty.
```

The prompt shows the current folder. `hello` runs from inside `work`: a
program is looked for in the current folder, then in the root, where
they all are.

## A folder is a file of entries

The root folder hasn't changed: blocks 17 to 24 of the disk, 128 entries
of 32 bytes. The other folders are made of the same entries, 16 per block.
And to hold them, a folder uses what a file uses: a chain of blocks in the
FAT. So a folder is just a file whose contents are entries, and which the
kernel reads as such.

An entry needs to say which it is. Its 32 bytes were a name (24), the first
block (32 bits) and the size (32 bits). But the FAT has 16-bit entries: a
block number never needs more than 16 bits. So the first block shrinks to
16 bits, and one of the freed bytes holds the **type**:

| Bytes | What |
|-------|------|
| 0-23  | the name, ending with a 0 (23 characters at most; "" = a free entry) |
| 24-25 | the first block |
| 26    | the type: 0 = a file, 1 = a folder |
| 27    | unused (0) |
| 28-31 | the size, in bytes (0 for a folder) |

On a disk from before this step, bytes 26 and 27 are 0, the high half of a
first block that was always below 65,536: every entry reads as a file, with
the same first block. Old disks work as they are.

`mkdir` gives a new folder one block, all zeros: 16 free entries. When
they're all taken, `find_free_entry` takes a free block, links it after
the folder's last one in the FAT, and the folder has 16 more. Only the root
can't grow: its blocks are fixed (and the boot loader reads them as such).
A folder is known by its first block, and the root's is 17: `folder_next`
treats it apart, as 8 blocks that follow each other, rather than a chain.

## Paths

A path names a file through folders: `work/todo.txt`. The kernel finds it
in two steps.

**1. Normalize**, as text. A path that starts with `/` starts at the root;
any other starts at the current folder. `fs_normalize` builds the full path
in `fs_path`, name by name:

| Name | What happens to `fs_path` |
|------|---------------------------|
| `""` (from `//`) or `.` | nothing |
| `..` | its last `/name` goes |
| anything else | `/name` is added |

With the current folder `/work`, `../hello.txt` gives `/work` (where it
starts), then an empty string (`..`: the root), then `/hello.txt`. And `/work/../work/./a.txt`
gives `/work/a.txt`. `..` at the root stays at the root.

So `..` never reaches the disk. On Unix, every folder holds an entry called
`..`, pointing to its parent. Here, the text knows the parent: it's the
path without its last name. One less thing to keep right on the disk.

**2. Walk** from the root (`fs_walk`): find `work` in the root, check that
it's a folder, find `hello.txt` in it. Each step reads the folder's blocks
until the name shows up (`find_in_folder`). The answer is the entry, in
`fs_dirbuf`, with the block it's in: to change an entry, change it there and
write that block back.

To create something (`fs_write`, `fs_mkdir`), `fs_parent` cuts the last
name off the normalized path, into `fs_last`, and walks to the folder that
remains. `fs_write` replaces a file of that name, if there is one, but
never a folder: "That's a folder."

The names have the same limit as before, 23 characters, and a normalized
path 127 (the shell's lines are 127 characters long too). The kernel's
buffer for a name passed by a system call grows from 32 to 128 bytes.

## No directory in memory

Until now the kernel kept the whole directory in memory, 4 KiB, and wrote it
all back after each change. With folders, there's no "whole directory" any
more: they can't all live in memory. So the kernel keeps only the FAT
(8 KiB), and reads a folder's blocks when it needs them, one at a time,
into `fs_dirbuf`. Finding `/a/b/c.txt` reads a few blocks of the root, of
`a`, of `b`. On QEMU's virtual disk that costs nothing you'd notice: `make
test` takes as long as before. A real disk would want a **cache** of the
blocks read recently (see the exercises).

The order of the writes still keeps the disk consistent if the machine
stops: a new file's blocks first, then its entry, then the FAT.

## Each process has its current folder

Where does "the current folder" live? A program run from `work` must read
`todo.txt` from `work`, even if you `cd` elsewhere while it runs in the
background. So each process has its own: `P_CWD`, 128 bytes in its slot of
the process table (which grows from 256 to 384 bytes per slot). It's
always normalized: `/work`, or `""` for the root. `proc_cwd` gives its
address, `fs_normalize` starts from it, and `fs_chdir` (the shell's `cd`)
replaces it with the folder's normalized path.

The shell is slot 0. When it starts a program, `proc_spawn` copies the
shell's current folder into the program's slot: the program starts where
you are. There's no system call to change it, so a program can't `cd`
(see the exercises).

## Where are the programs?

Type `hello` in `/work`: the shell runs `hello` from the current folder, if
it's there, or else `/hello`. That's what the `PATH` variable does on Unix,
with one fixed folder. A name with a `/` in it is a path, and isn't looked
for elsewhere: `progs/spin` runs `spin` from `progs`.

The tools need the same help:

- **hobc**: `import "std";` reads `std.hob` from the current folder, or
  else `/std.hob` (`decl_import`). So a program in `work` compiles there:
  `hobc prime.hob` writes `prime` in `work`.
- **asm**: a program's default linker script, `user.ld`, is read from the
  current folder, or else from the root.

Both are a few lines of Hob, compiled by the seed compiler as always: no
new language feature.

## The boot loader

It looks for `kernel` in the root folder only, and skips folders now (one
called `kernel` isn't a kernel). It reads the first block as 16 bits.

## mkfs.py

The tool that makes disks on your computer learns folders too. A file can
go into one, created on the way, with `PATH=FILE`:

```bash
python3 tools/mkfs.py disk.img notes/todo.txt=todo.txt
```

```bash
python3 tools/mkfs.py --get disk.img notes/todo.txt todo-copy.txt
```

[`tests/fs.py`](../tests/fs.py) checks that it and the kernel agree:
folders made by one and read by the other, both ways.

## The tests

`tests/fs.py` types into the shell and checks what it prints:

- `mkdir`, `cd`, `ls`, `rm`, and the prompt;
- paths with `.`, `..` and `//`, and `..` past the root;
- a folder of 22 files, so 2 blocks;
- hobc and asm working in a folder, and a program reading `../data.txt`
  and writing `out/copy.txt`;
- the errors: a name of 24 characters, a path of 128 (five folders of 23
  characters deep), a full root (128 entries), a full disk, `rm` of a folder
  that isn't empty, a file used as a folder and the other way round.

## Try it

```bash
make run
```

```
hobby> mkdir work
hobby> cd work
hobby:/work> cp /primes.hob primes.hob
hobby:/work> hobc primes.hob
hobby:/work> primes
hobby:/work> ls
hobby:/work> cd /
hobby> work/primes
```

### Exercises

- **A cache**: keep the last few folder blocks read in memory, with their
  block numbers, and look there before reading the disk. Count how many
  disk reads `hobc hobc.hob` does, before and after.
- **`chdir` for programs**: a system call that changes the calling
  process's `P_CWD`. Then a program can `cd`, and so could a shell written
  in Hob.
- **`mv`**: rename a file, or move it to another folder, without copying
  its blocks: a new entry with the same first block, in the new folder,
  and the old entry cleared.
- **Removing the current folder**: `rm .` works, if the folder is empty.
  Then the shell is in a folder that doesn't exist, and `ls` says "No such
  file or folder." Refuse it, or move the shell to the parent.
- **A tidy disk**: `make` puts every file in the root. With `PATH=FILE`,
  the kernel's sources could go in `src/` and the compiler's parts in
  `hob/`. What has to change so that `asm @kernel.args` still writes
  `/kernel`, and hobc still finds its parts?

## Next

Parts of the kernel in Hob: the kernel is assembly, 25 KiB of it. hobc
compiles whole programs; to write kernel code in Hob, it has to produce
something that goes **into** the kernel.
