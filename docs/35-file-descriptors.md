# Step 35: file descriptors

**Goal:** a program opens a file, reads or writes it a piece at a time,
and closes it. Each open file is a **file descriptor**, a small number.
And every program starts with three: its standard input, output and error
output, which are the console. That's the groundwork for the next steps,
where the shell connects them to files (`ls > list.txt`) and to other
programs (`cat notes.txt | wc`).

**Code:** [`src/file.hob`](../src/file.hob) (open files, in Hob),
[`src/files.s`](../src/files.s) (their table),
[`src/syscall.s`](../src/syscall.s) (four system calls),
[`src/fs.s`](../src/fs.s) (`fs_open_entry`, `fs_update_entry`),
[`src/proc.s`](../src/proc.s) (descriptors in each process),
[`disk/std.hob`](../disk/std.hob) (`open`, `read`, `write`, `close`),
[`tests/files.py`](../tests/files.py),
[`tests/programs/files.hob`](../tests/programs/files.hob)

## What you'll see

Nothing new in the shell yet. In a program:

```
import "std";

fn main() -> i64 {
    fd: i64 = open("count.txt", OPEN_WRITE);
    for i: i64 in 1..1001 {
        buf: [20]u8;
        n: i64 = format_int(buf[..], i);
        buf[n] = '\n';
        _ = write(fd, buf[0..n + 1]);
    }
    return close(fd);
}
```

That writes a file of a thousand lines, 3,893 bytes, a line at a time.
With `write_file`, the program would have had to build all of it in
memory first. And reading the keyboard:

```
buf: [100]u8;
n: i64 = read(STDIN, buf[..]);      // a line, when Enter is pressed
```

## Whole files, or open files

Until now, a program had `read_file(name)` and `write_file(name, data)`:
a whole file, at once. That's simple, and it's enough for a compiler,
which wants all of its source anyway. But:

- a file bigger than the program's memory can't be read;
- a program that writes as it goes (a log, a list) must keep everything
  until the end;
- and above all, the program names the file. To make `wc` count the lines
  that another program prints, it would have to know about that program.

Unix's answer, from 1970, is to **open** a file once, then read or write
it in pieces through a number, the **file descriptor**. The program asks
"the next 100 bytes of descriptor 3": it doesn't need to know what's
behind it. In step 36, it might not be a file at all.

## Two tables

```
  process 5                          the kernel's open files
  descriptors                        (file.hob, 32 of them)
  0 ───────────────────────┐
  1 ───────────────────────┼──────►  [0] the console
  2 ───────────────────────┘
  3 ────────────────────────────────►  [1] notes.txt, to read: block 41,
  4  0 (closed)                            byte 1,024 of 3,000
  ...                         ┌─────►  [2] log.txt, to write: 600 bytes so
  7  0                        │            far, 2 descriptors point here
  process 6                   │
  3 ──────────────────────────┘
```

Each process has 8 descriptors, in its slot of the process table
(`P_FILES`, in `proc.s`). A descriptor is 0 (closed) or the address of a
`File`, in a table the whole kernel shares. A `File` is what the kernel
knows about one opening of one file: what kind it is (the console, a file
to read, a file to write), where in the file it is, and one block of it in
memory.

Two descriptors can point to the same `File`, in two processes even: a
`File` counts them (`refs`), and is really closed when the last one is. In
the next steps that matters: the shell opens a file, a program inherits it,
and both have a descriptor for it until the shell lets go of its own.

## Standard input, output, error

When a process is created, `proc_spawn` gives it the descriptors the shell
prepared (`file_inherit`): for now, always the console, three times.

| | | |
|---|---|---|
| 0 | `STDIN` | the standard input: what the program reads |
| 1 | `STDOUT` | the standard output: what it prints |
| 2 | `STDERR` | the standard error output: its complaints |

System call 1, which `print` uses, used to send text to the terminal. Now
it writes to descriptor 1. Every program in hobby_os, including `hobc`, now
prints to its standard output without knowing it, which is exactly what
step 36 needs. Errors should go to descriptor 2 (`print_error`): when the
output goes to a file, they still show on the screen.

## Four system calls

| a7 | name | arguments | result |
|---|---|---|---|
| 12 | `open` | name, its length, mode | a descriptor, or < 0 |
| 13 | `close` | fd | 0, or < 0 |
| 14 | `read` | fd, buffer, its size | bytes read; 0 at the end; or < 0 |
| 15 | `write_fd` | fd, data, its length | bytes written, or < 0 |

The modes: `OPEN_READ`; `OPEN_WRITE`, a new empty file (replacing one of
that name); `OPEN_APPEND`, writing at the end of the file (or a new one).
`open` gives the lowest free descriptor: 3, for a program's first file.

Two new errors: -11, no free descriptor (8 per process) or no free `File`
(32 for everyone); -12, a descriptor that isn't open, or not open that way
(writing a file opened to read).

`std.hob` wraps them: `open`, `close`, `read`, `write`, and
`print_error`. `error_text` says what an error number means.

## Reading a file

A `File` keeps one block of the file in memory, `buf`, and where it is:
`pos`, the next byte to read, and `block`, the block that holds it. A
`read` of n bytes copies what's left in that block, moves on to the next
block in the FAT (step 11's chains), reads it, and so on until n bytes,
or the end of the file:

```
while done < n && f.pos < f.size {
    if f.loaded != f.block {
        disk_read(f.block, &f.buf as i64);
        f.loaded = f.block;
    }
    ...copy from f.buf...
    if f.pos % BLOCK == 0 {
        f.block = fat_get(f.block);
    }
}
```

A program reading 1 byte at a time causes one disk read per 512 bytes,
not one per byte. That's a **buffer**, the oldest trick for slow devices.

At the end, `read` returns 0: that's how a program knows it's done. A
read can also return fewer bytes than asked without being at the end
(the console does, below). The rule for programs is: loop until 0.

## Writing a file

Writing fills the last block in `buf`. When it's full, it goes to the disk
and a new block is taken from the FAT (`alloc_block`), chained after the
last one (`fat_set`). Writing 10 bytes at a time costs one disk write per
512 bytes.

The file's **entry** in its folder (its first block and its size) is
updated only when the file is closed, by `fs_update_entry`. Until then,
anyone reading the folder sees the file as it was when it was opened:
empty, for `OPEN_WRITE`. Real systems do something like this too, and a
`sync` command exists to say "write it all now".

Where's the entry? `fs_open_entry` returns its block and its place in the
block, when the file is opened. But between the open and the close,
someone could delete the file, and the entry could be reused by another
file. So the `File` keeps the name too, and `fs_update_entry` checks that
the entry still has it before changing it.

**Closing at the end.** A program doesn't always close what it opened: it
returns, it crashes, Ctrl-C. So `proc_exit` closes every descriptor left
open (`files_exit`), first thing. That writes the last block and the
entry, as `close` would.

## Reading the console

Reading descriptor 0, when it's the console, returns a **line**, as a
terminal does on Unix: nothing until Enter. Meanwhile the kernel shows
what's typed and lets you correct it with Backspace. That's the kernel's
**line discipline** (`file_read_console`). A program that reads with a
small buffer gets the rest of the line at its next `read`.

**Ctrl-D** means "the end". On an empty line, `read` returns 0, like at
the end of a file. After some text, it ends the line without a newline.
So a program that reads its standard input until 0 works the same on a
file and on the keyboard: type, then Ctrl-D.

`getc` is still there: it gives keys as they're pressed, for the editor
and the games, which can't wait for Enter.

## Two limits that moved

- A process slot grew by 64 bytes, for 8 descriptors: `PROC_SIZE` is now
  448.
- The kernel now has 25 files, and `asm` accepted 24 at most: it takes 40
  now.

## Testing

`tests/programs/files.hob` writes 1,280 bytes (3 blocks) in 20 writes,
reads them back in pieces of 100 and compares, reads at the end (0),
appends, opens a file that doesn't exist, uses a descriptor that isn't
open, writes to a file opened to read, opens a folder, and opens until
there are no descriptors left. `tests/files.py` types on the console for
`readin` (it prints what each `read` returns between brackets): a line, a
line longer than its buffer (two reads), Backspace, Ctrl-D after some
text and on its own. It also checks that a file a program leaves open is
there, written, after it ends.

## The cost

| | |
|---|---|
| `file.hob` | 380 lines |
| the kernel | 49,184 → 53,280 bytes |
| the table of open files | 20 KiB of `.bss` (32 × 616 bytes) |

## Try it

```bash
make run
```

```
hobby> edit count.hob
```

Type the example above, then:

```
hobby> hobc count.hob
hobby> count
hobby> cat count.txt
```

### Exercises

- **Seek**: add a system call `seek(fd, position)`, to read a file from
  any place. What must happen to `block` and `loaded`?
- **A file opened twice**: open the same file to write twice, write to
  both, close both. What does the file hold? What would be better?
- **Delete an open file**: open a file to read, `rm` it from the shell
  (in another program, while the first one waits for a key), and keep
  reading. What happens, and why? Unix keeps the file until it's closed:
  how would you?
- **`sync`**: a system call that writes every `File`'s block and entry
  now, without closing.
- **`dup`**: `dup(fd)` gives a second descriptor for the same `File`
  (`refs` += 1). What could a program do with it?

## Next

Descriptors 0 and 1 are always the console, for now. Next, the shell
changes them before a program starts: `wc < notes.txt`, `ls > list.txt`,
`echo more >> list.txt`. The program never knows.
