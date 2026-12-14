# Step 132: About, the system as it is

**Goal:** About hobby_os, in the Start menu since step 95, said what
hobby_os is, how many harts it has, and how many minutes it had been up
when the window opened. Now it shows the system as it is, and keeps
showing it: how busy the harts are, the memory and the disk used, how
many processes there are, the network's address, the time it's been up,
measured again every second.

```
hobby> desk
```

Start, About hobby_os.

```
Processors   4 harts, 2% busy             [=         ]
Memory       7.1 MiB used of 122.3 MiB    [=         ]
Disk         3.9 MiB used of 7.9 MiB      [=====     ]
Programs     4 processes
Network      10.0.2.15
Up for       1 h 2 min 6 s
```

## What a program could already ask

Most of these numbers were there for programs to ask:

| What           | How                                        | Since    |
|----------------|--------------------------------------------|----------|
| harts, busy    | `harts`: each hart's time up and busy       | step 49  |
| processes      | `processes`, asked for none: the count     | step 45  |
| network        | `network_info`: the address, the mask...   | step 125 |
| up for         | `uptime`: milliseconds since boot          | early on |

Two weren't: how much memory is free, and how much of the disk. The
kernel knew. It printed both when it booted:

```
RAM: 128 MiB at 0x80000000, 31314 pages of 4 KiB free
File system: HobbyFS, 2035 KiB free
```

and the shell's `mem` command prints the pages. But a program in user
mode can't read the kernel's variables: they're in its memory, not the
program's. A system call has to bring them out.

## System call 42: system

```
42  system  a0 = 4 numbers of 8 bytes   0, or < 0
```

It writes 4 numbers into the program's memory:

```
struct SystemInfo {
    pages: i64,                 // the pages of 4 KiB the kernel manages
    pages_free: i64,            // ...free now
    blocks: i64,                // the disk's blocks of 512 bytes for files
    blocks_free: i64,           // ...free now
}
```

In `syscall.s`, `sys_system` checks the memory is the program's and that
it can write there (`check_user_write`, as `network` does: a page shared
copy-on-write is made the program's own first, step 75). Then:

- **Memory**: `pages_total` and `pages_free`, page.s's counters. Each
  `page_alloc` and `page_free` keeps them up to date, so there's nothing
  to count.
- **Disk**: `fs_space`, new in fs.s. The file system doesn't keep a
  count of its free blocks: it counts them in the FAT (`count_free_blocks`,
  which the boot message used). It does so with the file system's lock
  (step 51), like every way into the file system: another hart can't
  change the FAT while it's counted. The blocks for files are the disk's
  blocks after the FAT and the root folder: `fs_block_count -
  fs_data_start`.

A number is true when it's read. Another hart may allocate a page the
next microsecond. For a window that shows them, that's fine: it reads
them again in a second.

The table of system calls gets one more entry, and `SYS_COUNT` is 43.

## Busy

`harts` gives, for each hart, the microseconds since it started (`up`)
and those it spent running programs (`busy`). They only grow. How busy
the harts are NOW is how much they grew since the last look:

```
busy%  =  (busy - busy before) x 100 / (up - up before)
```

summed over all the harts. `measure_about` keeps the sums it saw, for the
next time. The first time, "before" is 0: the average since boot.

## Each second

desk already does something each second: it pings its programs (step
109). Now it also calls `about_again`: if the About window is open, and
not minimized, the numbers are measured again, and the part of the
window under the line is drawn again (`repaint`). The rest, the logo and
the text, doesn't change.

The window is bigger, 420 x 300, still at (300, 220).

## Bars

Memory and disk are easier to see than to read: each has a bar, a sunken
box 100 pixels wide, filled with the title bar's blue in proportion.
`about_row` draws a row: its name in bold, what it says, and the bar if
there's something to compare to.

Sizes are written as people read them: `add_size` writes KiB below 1 MiB,
and MiB with one decimal above: 7.1 MiB.

## The tests

`tests/screen.py`, `test_about`:

- Each row's name, in bold, where it should be.
- The harts, as many as QEMU was given (`HOBBY_SMP`); the network's
  address, 10.0.2.15.
- The memory's and the disk's bars: some blue, not all.
- Up for: its pixels change within 3 seconds.
- 3 processes (the shell's, desk, Processes), then 4 with the Calculator.

## Exercises

1. A graph: keep the last 60 measures of busy, and draw them as a line,
   like a heart monitor.
2. Each hart: a bar for each, not their sum. Which hart runs what?
   (`Hart.pid`.)
3. The network's traffic: count the frames sent and received in
   network.s, and give them in `system`: two numbers more. Give `system`
   a second argument, how many numbers there's room for, so that programs
   built before, with room for 4, still work.
4. `sysinfo`, a command for the shell: the same numbers, printed.
