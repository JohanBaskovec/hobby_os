# Step 110: rename, and files moved and copied in Files

**Goal:** the desktop of steps 104 to 109 is a place to live in. The
next steps make it a place to *work* in: develop programs on it, without
going back to the shell. The first thing missing is simple: a file can't
change its name. The only way was to copy it (`cp`), then delete the old
one (`rm`): every byte read and written again, for a change of 32 bytes
in a folder.

This step adds:

- **system call 39, `rename(path, new_path)`**, in the kernel's file
  system: a new name, or a move to another folder, file or folder;
- **`mv`**, the program that uses it;
- in **Files**: **Rename** (F2), the name edited in its row; and the
  **Edit** menu's **Cut**, **Copy** and **Paste** (Ctrl-X, C, V).

## Only the entry moves

A file is two things in HobbyFS (step 29): an **entry** in its folder
(its name, its first block, its type, its size: 32 bytes), and its
**blocks**, a chain in the FAT. Its name is only in the entry. So is
the folder it's in: the entry is in that folder's blocks.

So renaming, or moving, changes only entries. In `fs_rename`
(src/fs.s):

1. find the old entry (`fs_lookup`), and keep its first block, type and
   size;
2. find the new name's folder (`fs_parent`, which leaves the new name in
   `fs_last`);
3. a new entry there (`find_free_entry`, `fill_entry`), with the old
   entry's first block, type and size;
4. the old entry cleared.

The blocks don't move. That works for a folder too, with all it holds:
its blocks are where they were, and its entries with them. A folder
doesn't know which folder it's in (".." is text, worked out by
`fs_normalize`), so nothing inside it has to change.

```
before: /a.txt -> blocks 120, 121      /work: (empty)
mv a.txt work/b.txt
after:  /       (no a.txt)             /work: b.txt -> blocks 120, 121
```

### What it refuses

- **A name that's taken**: `FS_EXISTS` (-10). Unix's `mv` replaces the
  file there; ours refuses, which loses nothing. Delete the other one
  first if you mean it.
- **The root**: it has no entry to move (-2).
- **A folder into itself**: `mv work work/old` would put `work`'s entry
  inside `work`. Then nothing reaches `work` from the root any more: a
  loop, lost. The kernel compares the paths, as text: the new folder's
  path (`fs_path`, after `fs_parent`) mustn't be the old path, or start
  with it and a `/`. `/ab/c` starts with `/a`, but `/a` isn't a folder
  above it: the character after must be `/`. That's why the old path is
  kept in `fs_old`: `fs_parent` writes the new one where the old was.
- **Onto itself** (`mv a.txt ./a.txt`): the new name is taken, but by the
  same entry (the same block, the same place in it). Nothing to do: OK.

### Whole or not at all

Two entries change: a new one, and the old one cleared. If the power goes
out between the two, the file would be in both folders (two entries for
the same blocks: delete one, and the other points to free blocks), or in
neither (lost).

The journal of step 54 already prevents that. Both writes go through
`fs_meta_write`, into the journal, and the change is written when the
file system's lock is let go: both, or neither. When the two entries are
in the same folder block (a new name, same folder), the second write
reads the block *from the journal* (`disk_read` asks it first), so it
sees the new entry and doesn't lose it.

`tests/crash.py` checks it, as it does for `write`, `mkdir` and `rm`: it
cuts the power after each of the 4 writes of `mv hobbyfs.txt moved.txt`
(1 block into the journal, the header, the block in its place, the
header cleared). Before the header: `hobbyfs.txt`, no `moved.txt`. After:
`moved.txt`, no `hobbyfs.txt`. Never both, never neither, and `check`
finds nothing broken.

### A file being written

An open file (step 35) remembers where its entry is: a block and a place.
When it's closed, `fs_update_entry` writes its size there, if the entry
there still has the file's name. A file renamed while a program writes
it: the entry has moved, so the close finds another name (or none) and
gives up, as it does for a file deleted meanwhile. Rename a file once
it's written.

## The system call

The other path calls (chdir, mkdir, remove) copy one path from the
program's memory onto the kernel's stack (`copy_name`), then call the
file system. `sys_rename` copies two, each in its 128 bytes:

```
sys_rename:
    addi    sp, sp, -(2 * NAME_SIZE + 32)
    ...
    mv      a2, sp                  # the path
    call    copy_name
    ...
    addi    a2, sp, NAME_SIZE       # the new path
    call    copy_name
    ...
    call    fs_rename
    neg     a0, a0
```

std.hob:

```
fn rename(path: []const u8, new_path: []const u8) -> i64
```

## mv

```
mv notes.txt old.txt        a new name
mv notes.txt work           into the folder work: work/notes.txt
mv work play                a folder, with all it holds
```

The second is a `rename` that fails: `work` is taken. mv then asks if
`work` is a folder (`list` works on a folder, and says -7 for a file),
and if so tries again with `work/notes.txt`. A folder moved into itself
gets its own message: `mv: work: a folder can't go into itself`.

## Rename, in Files

F2, or File, Rename: the chosen row's name, in a white box, with a caret
at its end. Typing adds to it (not `/`: a name, not a path), Backspace
takes away, Enter renames, Esc leaves it as it was. A click elsewhere,
or the menu, keeps what was typed.

```
renaming: bool;                         // Rename: the chosen row's name,
old_name: [24]u8;                       // this one...
new_name: [24]u8;                       // ...being edited into this one
```

While it's on, `key` gives every key to `rename_key`. Enter calls
`finish_rename`, which calls `rename` with the two paths, reads the
folder again and chooses the row with the new name. The status bar says
`Renamed new-folder to work`, or why not: `Can't rename work: that name
is taken`.

Files reads its folder each second (step 107). If the row being renamed
goes meanwhile, renamed or deleted by someone else, the box goes too.

## Cut, Copy, Paste

Files has no clipboard of its own: it uses desk's (step 106), which holds
text. What it copies is the file's **path**, `/docs/a.txt`. That has a
use outside Files too: paste it in a Terminal, or in the Editor.

- **Copy** (Ctrl-C): the chosen file's path, on the clipboard.
- **Cut** (Ctrl-X): the same, and Files remembers the path (`cut_path`).
- **Paste** (Ctrl-V): the clipboard's text, if it's a path. After a Cut
  of that same path: the file is **moved** into the folder shown, with
  `rename`, a folder as well as a file. Otherwise it's **copied**:

```
fn copy_file(from: []const u8, to: []const u8) -> i64
```

which reads it 2048 bytes at a time into the new file (`open`, `read`,
`write`), and removes the half copy if something fails: a full disk, say.
(`read_file` would read it whole into memory, which a program never gets
back.) A folder isn't copied: that would mean copying all it holds,
folders in folders. Cut moves one.

A copy pasted in the folder it came from can't keep its name. It gets a
number, before its extension: `notes-2.txt`, `notes-3.txt`
(`free_name`).

Cut and Paste is the only way to move between folders in Files; there's
no dragging. A Cut is forgotten once pasted: the file isn't where the
path says any more. Paste again, and the status bar says `Can't copy
numbers-2.txt: no such file or folder`.

## Tests

- `tests/shell.py`, `mv`: a new name, the old one gone; into a folder; to
  another folder and another name; a folder with what it holds; a name
  that's taken; a folder into itself; what isn't there; onto itself; one
  name only.
- `tests/crash.py`: the power cut after each write of `mv`.
- `tests/screen.py`, `test_rename_and_paste`: New Folder, F2, the name
  typed, Enter: renamed. A name that's taken, refused. Ctrl-C, Ctrl-V on
  `numbers.txt`: `numbers-2.txt`. Ctrl-X, into `work`, Ctrl-V: moved.
  Ctrl-V again: gone from where it was. Edit, Copy, from the menu. The
  path pasted in a Terminal. Back in the shell, `cat
  work/numbers-2.txt`: the 100 lines.

## Exercises

- **Replace**: `mv -f`, which deletes what has the new name first. Do it
  in the kernel, in the same change, so that a power cut can't leave
  neither.
- **Copy a folder**: Paste a folder's path: a new folder, and each of its
  files copied, folders in folders too.
- **Drag a file onto a folder**: a press on a row, a release on a folder's
  row: moved. Hold Ctrl: copied.
- **Rename in place**: Left and Right move the caret in the box, rather
  than typing only at its end (text.hob has what the Editor uses).
