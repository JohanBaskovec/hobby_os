# Step 37: pipes

**Goal:** `ls | wc`. What one command prints, the next one reads, with
no file in between: a **pipe**, a buffer in the kernel. Both programs run
at the same time. Up to 4 commands in a row, and Ctrl-C stops them all.

**Code:** [`src/file.hob`](../src/file.hob) (pipes),
[`src/cmdline.hob`](../src/cmdline.hob) (`cl_run`, `cl_wait`),
[`src/proc.s`](../src/proc.s) (process groups, `sleep_unless_killed`),
[`tests/shell.py`](../tests/shell.py),
[`tests/shell/count.hob`](../tests/shell/count.hob)

## What you'll see

```
hobby> ls | wc
89 lines, 535 words, 5109 bytes
hobby> help | wc
28 lines, 230 words, 1416 bytes
hobby> cat hobbyfs.txt | wc
36 lines, 321 words, 1666 bytes
hobby> ls | wc | wc
1 lines, 6 words, 32 bytes
hobby> ls | wc > n.txt
hobby> spin | wc
^C
[exited with code 255]
```

The last line counts what `wc` itself printed: one line of six words.
`spin` prints a dot every second, forever: Ctrl-C stops `spin` *and*
`wc`.

## Why pipes

With step 36 we could already write `ls > list.txt`, then
`wc < list.txt`. A pipe saves the file, but it does more:

- the second program starts at once, and works while the first one is
  still writing;
- nothing goes to the disk, and the output can be bigger than the disk;
- it never ends for a program that never ends: `spin | wc` counts as long
  as `spin` prints.

That's how Unix tools are made to be used: each does one small thing,
reads its standard input and writes its standard output, and the shell
connects them. Doug McIlroy proposed it in 1964; Ken Thompson added
pipes to Unix in 1973.

## A pipe is two Files

A pipe has two ends, and each one is a `File` of step 35's table: the
**read end** (`KIND_PIPE_READ`) and the **write end** (`KIND_PIPE_WRITE`).
For `ls | wc`, `wc`'s descriptor 0 is the read end, and `ls` prints into
the write end. Each end points to the other (`other`).

The read end has the buffer: 16 KiB, 4 pages from `page_alloc`, used in
a circle like the keyboard's buffer (step 3):

```
    write end --> [ . . . h e l l o . . . ] --> read end
                          ^pos      ^size
```

`size` counts every byte ever written, `pos` every byte read. The pipe
holds `size - pos` bytes, and byte number `i` is at `i % 16384` in the
buffer: page `(i % 16384) / 4096`, at `(i % 16384) % 4096` in it.
Counting all the bytes, instead of keeping two positions in the buffer,
makes "empty" (`pos == size`) and "full" (`size - pos == 16384`)
different. The counters are 64 bits: they'd overflow after 8 billion
gigabytes.

## Waiting

Reading an empty pipe, or writing a full one, the program **sleeps**
(step 8) until the other one has done something:

```
fn file_read_pipe(r: *File, to: []u8) -> i64 {
    while r.pos == r.size {             // Empty.
        if r.other == 0 {               // No writer left: the end.
            return 0;
        }
        if sleep_unless_killed(r as i64) != 0 {
            return -1;                  // (The writers wake us: r.)
        }
    }
    ...copy what's there, up to to.len...
    if r.other != 0 {                   // There's room now: a writer may be
        wakeup(r.other);                // waiting for it.
    }
    return count;
}
```

The **channel** a process sleeps on is any address that names what it's
waiting for: the reader sleeps on the read end, the writer on the write
end, and each wakes the other. Writing is the same, the other way round:
sleep on `w` while it's full, `wakeup(r)` after each write.

`count 10000 | wc` sends 48,894 bytes through the 16 KiB. `count` fills
the pipe and sleeps; `wc` empties it, wakes `count`, and sleeps; and so
on, 3 times or more, until `count` ends.

### A wakeup that could be lost

Between "it's empty" and `sleep`, Ctrl-C can come: the interrupt marks
the process killed and makes it READY... and then it goes to sleep, and
nothing will ever wake it. That's the "lost wakeup" of step 2. Assembly
code avoids it by turning interrupts off around the check and the sleep.
Hob can't touch `sstatus`, so `proc.s` does it:

```
sleep_unless_killed:            # a0 = the channel -> a0 = 1 if killed
    ...
    li      t0, SSTATUS_SIE     # Interrupts off.
    csrc    sstatus, t0
    call    proc_killed
    bnez    a0, 1f              # Killed already: don't sleep.
    call    sleep
    call    proc_killed         # Killed meanwhile?
1:  li      t0, SSTATUS_SIE
    csrs    sstatus, t0
    ...
```

The writer's wakeup can't be lost: it comes from another process's
system call, and system calls never interrupt each other (step 8).

## The end, and a broken pipe

When the last write end goes (the writer ends: `proc_exit` closes its
files), `file_release` tells the read end: `other = 0`, and wakes it up.
The reader gets what's left, then 0: the end, as with a file.

When the last read end goes, the buffer goes too, and the write end gets
`other = 0`. Writing into it is pointless: nobody will ever read it.
`file_write` then stops the program, with exit code -13 (Unix sends it
the signal SIGPIPE). That's what you want for `count 100000 | hello`:
`hello` doesn't read, and ends; `count` would print 100,000 lines for
nobody.

## Running the line

`cl_run` goes from left to right. For each command but the last, a new
pipe: its write end is this command's output, its read end the next
one's input. The first command can have a `<` file, the last a `>` file
(`cl_parse` refuses them anywhere else).

```
    < file --> a --pipe--> b --pipe--> c --> > file
```

A program gets its ends in `t.spawn`, as in step 36. The shell then lets
go of its own references at once. That matters: if the shell kept a
write end, the reader would never see the end, since a writer would
still exist.

The programs don't run yet: they're READY. The shell starts them all,
then waits for each one (`cl_wait`). As in Unix, the exit code it shows
is the last command's.

### The shell's own commands

`ls` and `help` run inside the shell, at once, their output captured
(step 36) into the write end. They can't wait for a reader: the shell is
in the middle of `ls`, and nobody else may touch the disk or the file
system's buffers until it's done (step 8: the kernel is never preempted).
So the capture writes without waiting, and if the pipe is full, the rest
is lost. 16 KiB is enough for every command of the shell but `cat` of a
big file, which becomes a program in the next step.

In the middle of a pipe, or at its end, the shell's commands read
nothing: `hello | ls` lists the files, and `hello` gets a broken pipe.

## Process groups

Before, Ctrl-C stopped the **foreground** process, the one the shell
waited for. Now the shell waits for up to 4. Unix's answer is the
**process group**: each process has a group number (`P_GROUP`). The
first program of a line is a new group, numbered with its PID; the
others join it (`proc_set_group`, before `proc_spawn`). The foreground is
now a group (`fg_group`), and:

- Ctrl-C kills every process of the foreground group
  (`proc_kill_foreground`);
- the keyboard is for the foreground group's processes
  (`proc_is_foreground`): `wc | wc` reads what you type in the first
  `wc`.

## Testing

`tests/shell/count.hob` prints the numbers 1 to n, one per line, then
"count: done" on its error output (descriptor 2, still the console).
`tests/shell.py` compiles it in hobby_os, then: `help | wc` against
`wc` of `help`'s output in a file; `hello | wc`; `count 10000 | wc`
(48,894 bytes: the writer waits for the reader); 3 and 4 commands, 5
(refused); `<` and `>` with a pipe; `count 100000 | hello` (no "count:
done": `count` was stopped); `hello | ls`; a missing program in the
middle; the last command's exit code; every mistake; a pipe in the
background; Ctrl-C on `count 100000000 | wc` (and `ps` shows nothing
left); and `wc | wc` with the keyboard and Ctrl-D.

## The cost

| | |
|---|---|
| `file.hob` | 429 → 576 lines |
| `cmdline.hob` | 348 → 415 lines |
| the kernel | 61,472 → 65,568 bytes |
| a pipe | 2 of the 32 Files, and 16 KiB |

## Try it

```
hobby> ls | wc
hobby> help | wc
hobby> cat hobbyfs.txt | wc
hobby> ls | wc | wc
hobby> wc < hobbyfs.txt | wc > count.txt
hobby> cat count.txt
hobby> wc | wc
one two three
(Ctrl-D)
hobby> spin | wc
(Ctrl-C after a few seconds)
```

### Exercises

- **A pipe for programs**: a system call `pipe()` that gives a program
  both ends, as two descriptors. What could it do with them, without
  `fork`?
- **Grow it**: try a pipe of 512 bytes, one page, 64 KiB. Does
  `count 10000 | wc` get faster? Count the sleeps.
- **`ls | ...` without a limit**: make the shell's commands wait when
  the pipe is full. What must not happen while they sleep? (Hint: the
  capture, and `fs_dirbuf`.)
- **`ps` with groups**: show each process's group.
- **`;` and `&&`**: `ls ; hello` runs one, then the other. `a && b` runs
  `b` only if `a`'s exit code is 0. Add them to `cl_parse` and `cl_run`.

## Next

Small tools that fit together: `cat` as a program, `grep`, `head`,
`sort`, `tee`. Each one reads its standard input, writes its standard
output, and does one thing.
