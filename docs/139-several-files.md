# Step 139: several files chosen, dragged and copied together

**Goal:** in Files, choose several rows at once, and do to all of them
what was done to one: delete them, cut, copy and paste them, drag them
to another program.

- **Shift and a click**: all the rows from the last one clicked to this
  one. **Shift and the arrows** (Page Up, Home...) do the same from the
  keyboard.
- **Ctrl and a click**: one more row, or one less.
- **Ctrl-A**, or Edit, Select All: every row.
- A plain click, or a plain arrow: one row, the others not any more.

The status bar says how many, and their bytes: `3 chosen, 14 bytes`.

## A row, picked

Until now Files had one number, `chosen`: the row chosen, or -1. It
stays: it's the row last clicked, the one Enter opens, F2 renames, and
the one the list scrolls to. Each row now also says whether it's
picked:

```
struct Row {                            // a file, or a folder, shown
    name: [48]u8,
    name_len: i64,
    size: i64,
    kind: i64,                          // KIND_...
    time: i64,                          // when it was changed (0: not known)
    picked: bool,                       // chosen, with others (step 139)
}
```

A picked row is drawn in the chosen row's colours. `pick_only(i)` is
the plain click: row i picked, no other. `pick_range(a, b)` is Shift's:
from `anchor`, the row where the choosing started, to the one clicked.

The folder is read again each second (step 107): the rows are made
again, sorted, and a file may have come or gone in between. The chosen
row was kept by its name; so are the picked ones now:

```
    for i: i64 in 0..n {                // The others chosen: by name too.
        j: i64 = find(row_name(&fresh[i]));
        fresh[i].picked = j >= 0 && rows[j].picked;
    }
```

## A click on one of several

A click on a row that's picked, with others: is it the start of a drag
of all of them, or a click to choose that one alone? Files can't know
yet. It waits for the button to go up: if the pointer moved far enough
first, it was a drag (step 130), of all of them; if not, that one row
alone is chosen (`one_on_release`).

## The keys desk tells with a click

Ctrl and Shift came only with a key (EVENT_KEY's third number, step
102). desk now tells them with a click too (EVENT_PRESS): Files must
know whether Ctrl is held when a row is clicked.

```
    if kind == EVENT_KEY || kind == EVENT_PRESS {   // Ctrl, Shift (step 102;
                                                    // a click's: step 139)
```

## Doing it to all of them

**Delete** asks "Delete these 3?" and removes each; the names are kept
first (`keep_picked`), since the rows change as files go.
"Deleted 3 items", or the first that couldn't be ("Can't delete docs:
The folder isn't empty.").

**Cut and Copy** put the paths on the clipboard, a line each:

```
/many/a.txt
/many/c.txt
```

A Terminal or the Editor pastes them as text, as before. **Paste** in
Files reads the lines and brings each one here (`bring`, step 110):
copied, or moved after a Cut. Those brought are picked, the others
not: "Pasted 2 items".

## A drag of several

A drag (step 130) went to desk in one message: REQUEST_DRAG, with the
text in it. A message's text is 48 bytes, so a path had 47 characters at
most: "Too long a path to drag" for a deep one, and no room for several.

The clipboard had the same problem in step 106, and the same answer
works: the text goes in pieces, each with where it goes and the whole
length (`window_copy`), and desk keeps it in memory it shares with the
programs. For the drag, that's a new region, "drag":

```
const DRAG_KEY: i64 = 0x64726167;       // "drag": the text carried, in
const DRAG_SIZE: i64 = 4096;            // memory desk shares: its length
const DRAG_MAX: i64 = 4088;             // (8 bytes), then the text
```

desk starts carrying with the last piece. The program the text is
dropped on gets EVENT_DROP, and reads the whole text with
`window_dropped(m)`; `window_dropped_one(m)` is its first line, for
the programs that open one file.

`window_dropped` returns a copy, in the program's own memory. The first
try returned the shared memory itself, and the Editor said:

```
Can't open /drop/a.txt: bad memory address
```

A system call's path must be in the program's memory: its code, its
data, its heap, its stack (`check_user_range`, in src/proc.s). Memory shared
with desk is none of those: the kernel refuses to read a path there.
Files had copied the clipboard's text before using it since step 110,
for another reason (the clipboard may change meanwhile); the drop now
does the same for everyone.

Who gets what:

- **the Editor, Pictures, the Page Viewer**: the first file;
- **a Terminal**: each path typed, a space after each;
- **Files**, in another folder: each copied there;
- **a desktop icon**: its program starts with the first file.

desk shares one more region for as long as it runs: `mem` says 13
regions where it said 12, with 10 programs' windows and the clipboard.

## The tests

**screen.py, test_several_files**: in a folder of a sub-folder and
three files, a click then Shift and a click choose three ("3 chosen, 14
bytes", their names in white); Ctrl and a click, one less; Ctrl-C, then
in the sub-folder Ctrl-V: "Pasted 2 items", both chosen; Ctrl-A and
Delete: "Deleted 2 items"; two rows dragged to a Terminal: both paths
typed.
