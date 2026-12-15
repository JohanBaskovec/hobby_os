# Step 159: notifications

**Goal:** a program says something, briefly, where it's seen whatever
window is in front: a box at the bottom right of the screen, for 5
seconds.

```
hobby> notify The build is done
hobby> notify -from backup Copied 12 files\nnothing left out
```

## Any program, a window or not

A notification is written in memory desk shares, `NOTES_KEY` (step 98's
`share`): a ring of 16, and how many were ever written.

```
0      how many were written: n
128    note 0: its number + 1 (8 bytes), from (24), what (96)
256    note 1
...
```

`notify(from, what)` (window.hob) maps it, writes note `n % 16`, its
number last, then `n + 1` at the start, and unmaps it. desk keeps it
mapped, and at each frame (50 times a second) looks at the count: more
than it saw, the new ones are shown. A note whose number isn't what it
should be was half written, or written over by a 17th: skipped.

No pipe, no message: a program from the shell isn't desk's client (it
has no window, step 100), but it can write in shared memory. Two
programs writing at once could take the same place: rare, and the cost
is a lost note.

## desk shows it

Up to 3 at once, one above the other, over the windows and under the
menus (`paint` draws them after the taskbar). Each has its program's
name in bold, its text, on one or two lines (a `\n`), and a blue edge.
A soft tone, two notes. After 5 seconds it goes (`look_at_notes`); a
click puts it away at once. A fourth takes the oldest's place.

desk uses them itself: Print Screen (step 158) now says where the
picture went, or why it couldn't keep it ("Not saved: the disk is
full").

## The test

`tests/screen.py`: `notify` from the Terminal, its box at the bottom
right with both lines; a click: gone. Four more: three boxes, the
fourth in the oldest's place. Print Screen: "Print Screen",
`/screenshots/screen1.bmp`. And after 5 seconds, they're gone.

## What's next

Step 160: a clock, with alarms that notify.
