# Step 138: when a file was changed

**Goal:** every file and folder remembers when it was last changed, and
`ls -l` and Files show it:

```
sh> ls -l box
  a.txt                   2 bytes           2026-12-14 22:12
  b.txt                   9 bytes           2026-12-14 22:12
  in/                     folder            2026-12-14 22:12
2 files, 1 folder
```

Step 137 made a disk's entries 64 bytes long, and left the last 8 free.
This step puts the time in them.

## The time, in the entry

```
 56  changed        64 bits: seconds since 1970-01-01 00:00 UTC
```

The same count as the clock system call's (step 93): QEMU's virt board
has a real-time clock, which counts nanoseconds since 1970, and the
kernel divides by a billion. 0 means "not known": the entries of a disk
made before this step, copied by mkfs.py from the old format, have 0
there.

The file system reads the clock itself, without a system call: it runs
in the kernel already. `fs_now` uses only t0 to t2, so that the code
around it, which keeps its arguments in a registers, can call it
without saving them:

```
fs_now:
    li      t0, RTC_BASE
    lwu     t1, 0(t0)           # TIME_LOW first: TIME_HIGH is then of the
    lwu     t2, 4(t0)           # same moment.
    slli    t2, t2, 32
    or      t1, t1, t2
    li      t0, 1000000000
    divu    t0, t1, t0
    ret
```

## Who sets it

Three places in src/fs.s write an entry's fields, and each now writes
its time:

- **fill_entry** makes a new entry: a file written whole (the kernel
  shell's `write`), a folder (`mkdir`), a file renamed or moved. It takes
  the time in a5: 0 means now.
- **fs_update_entry** is how an open file (src/file.hob, step 35) tells
  its entry its new size and first block, when it's written and closed:
  that's a change, so the time is now.
- **fs_rename** passes the old entry's time to fill_entry: a file moved
  to another folder, or renamed, hasn't changed. (Unix agrees: `mv`
  keeps a file's modification time.)

A folder's time is when it was made. Unix also changes it when a file
in it is added or removed; that would mean writing the folder's entry,
in its parent, at each change of a file in it: one more block in the
journal for each, for little.

## What a program sees

`list` (system call 23) copies each entry into the program's memory, in
the shape of std.hob's `Entry`. It grows by the time, 72 bytes:

```
struct Entry {                          // What list gives, for each file
    name: [48]u8,                       // its name, then zeros
    size: i64,                          // in bytes (0 for a folder)
    folder: bool,
    time: i64,                          // when it was changed (step 138):
}                                       // clock()'s seconds; 0: not known
```

`ls` and Files turn those seconds into a date with disk/calendar.hob,
which `date` has used since step 93: `date_of` counts the days in eras
of 400 years. Its new `format_minute` writes the short form, without the
weekday and the seconds:

```
fn format_minute(to: []u8, d: *Date) -> i64 {
    n: i64 = format_int(to, d.year);
    n = two(to, n, '-', d.month);
    n = two(to, n, '-', d.day);
    n = two(to, n, ' ', d.hour);
    n = two(to, n, ':', d.minute);
    return n;
}
```

It's UTC: hobby_os has no time zones.

**ls -l** adds a column: the size, padded to 16 characters, then the
date, or `-` if it isn't known.

**Files** has a Changed column between the names and the sizes, when the
window is wide enough for the names to keep 150 pixels; a long name is
cut at the column (its own clip, step 93's `gfx_push_clip`). A file
changed elsewhere with the same size, before, didn't change the list;
its time now does.

## mkfs.py

A file mkfs.py copies onto the disk gets the time of the file it copies,
as `cp -p` would: `int(os.path.getmtime(local))`. A folder it makes gets
now. Upgrading a disk keeps the times it has.

## The tests

- **tests/shell.py**: `ls -l hello.txt` shows when disk/hello.txt was
  changed, on this computer; `ls -l box`, its files written and its
  folder made in the test, shows now (within 3 minutes: QEMU's clock is
  the computer's), in a column; `mv` keeps the time.
- **tests/fs.py**: a file mkfs.py copied has its file's time on the
  disk; one the kernel's `write` made has now; an upgraded disk keeps a
  file's time.
- **disk/calendar.hob**'s tests: `format_minute`, on a day of 2026 and on
  a leap day.
- **tests/screen.py**: Files has a Changed column, and the folder it just
  made shows this minute.
