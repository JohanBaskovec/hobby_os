# Step 130: Drag and drop

**Goal:** take a file in Files, drag it out of the window, and let go:
on the Editor, it opens; on a Terminal, its path is typed; on a desktop
icon, that program starts with it; on another Files window, it's copied
there.

```
hobby> desk
```

Start, Programs, Files; and the Editor. Drag `hello.txt` from Files
into the Editor.

## Who carries it?

Files and the Editor are two processes. Neither can see the other's
window, nor where the pointer is outside its own: desk tells each one
only about presses, moves and releases in its own window (step 100). A
drag from one window to another crosses that border, so it has to go
through desk, the only one that sees the whole screen.

The protocol gets one request and one event (`disk/window.hob`):

```
REQUEST_DRAG  10   from a program: carry this text with the pointer,
                   while the button is held (a file's path)
EVENT_DROP    11   to a program: a text, dropped on your window, at
                   (x, y) in its inside
```

A text, not a file: what's dragged is the file's PATH, as Copy in Files
(step 110) puts its path on the clipboard. Each program decides what a
path means to it. It fits in a message's text: 47 bytes, enough for
every path on this disk; Files says "Too long a path to drag" for a
longer one.

## Starting a drag, in Files

A press on a row chooses it, as before. Now Files also remembers where
the press was (`row_held`, `held_x`, `held_y`). While the button is
held, desk sends it the moves (EVENT_MOVE). Once the pointer is more than
6 pixels away from the press, in x or y, it's a drag:

```
p: [PATH_MAX + 32]u8;
n: i64 = path_of(row_name(&rows[chosen]), p[..]);
if !window_drag(p[0..n]) { ... }
```

Why 6 pixels? A hand isn't still: a click often moves the pointer by a
pixel or two between the press and the release, and that mustn't start a
drag. Desktops use about the same distance.

`window_drag` sends REQUEST_DRAG, and that's all Files does. From here,
desk does the rest.

## desk carries it

When desk gets REQUEST_DRAG, it checks that it still makes sense: the
button must still be held in that program's window (`captured`, and the
front window is the program's). The request travels through a pipe, so
it can arrive late: if the button was let go in the meantime, the drag
is forgotten.

Then `start_carrying`:

1. keeps the text in `carried`;
2. tells Files EVENT_RELEASE, as if the button had been let go: for
   Files, the press is over, and it won't see the moves any more;
3. changes the pointer's shape to POINTER_CARRY: the arrow, with a small
   page at its foot.

The new shape is one more picture in `gfx.hob`'s table, 19 x 19 like the
others, `X` black, `o` white, `.` what's under it:

```
"XoooXooX....XXXXX..",
"XooXXooX....XoooXX.",
"XoX..XooX...XoooXXX",
"XX...XooX...XoooooX",
"X.....XooX..XoooooX",
"......XooX..XoooooX",
".......XX...XXXXXXX",
```

## Letting go

`release` sees `carrying`, and calls `drop_carried`. What's under the
pointer?

- **A program's window**: it comes to the front (you'll work in it
  next), and if the pointer is in its inside, its program gets
  EVENT_DROP, with the text and where.
- **A desktop icon** (step 129) of a program that opens files (Files,
  the Editor, the Page Viewer, Pictures): desk starts it, with the path
  as its argument, `editor /drop/a.txt`, as `start_program` always did
  for the Start menu.
- **Anything else** (the desktop, desk's own windows, the taskbar):
  nothing happens. The drag is over, and nothing changed.

## Each program, a drop

What a drop means is up to each program:

| Program     | EVENT_DROP                                                 |
|-------------|------------------------------------------------------------|
| Editor      | opens the file; if its text has changes, a new Editor opens it |
| Terminal    | types the path and a space, as Ctrl-V would                |
| Page Viewer | goes to it                                                 |
| Pictures    | shows it, and the pictures of its folder                   |
| Files       | copies it here (not if it's from here)                     |

The Editor's rule is the important one: a drop must never lose work.
If the text was changed and not saved, the drop doesn't replace it; it
asks desk to start another Editor with that file (`window_start_program`,
step 107).

The Terminal types a space after the path, so you can type `cat `, drop
a file, drop another one, and press Enter. The paste and the drop share
`type_in`.

Files' copy is its Paste (step 110), split in two: `bring(path,
may_move)` copies the file here, under a free name; Paste calls it with
`may_move` (after a Cut, the file is moved), a drop without. A file
dropped on the folder it's already in would be copied next to itself,
which is never what's meant: that drop is ignored.

## And a bigger list

Files showed 128 rows at most, and the disk now has more files than
that in `/`. `MAX_ROWS` is 256.

## The tests

`tests/screen.py`, `test_drag_and_drop`: a folder `/drop` with `a.txt`
and `b.txt`; Files in it, moved below where the Editor opens.

- `a.txt` dragged: while it's carried, the pointer has its page (a white
  pixel where the page is, a black one at its edge).
- Dropped on the Editor: "Opened /drop/a.txt", its text shown.
- Something typed, then `b.txt` dropped: a second Editor, with `b.txt`.
- `a.txt` dropped on the Editor's desktop icon: a third Editor, with it.
- On a Terminal, after `cat `: `sh> cat /drop/a.txt`, and Enter runs it.
- On a second Files window, in `/`: "Copied a.txt here", and `/a.txt`
  has the same text.

A test's drag has to be slower than a hand's: desk reads the pointer
once a frame, Files has to see a move and send its request, and desk has
to read it before the button is let go. `carry` pauses at each point.

## Exercises

1. Several files: when several rows are chosen (with Shift), drag them
   all; the text carries their paths, one a line.
2. Drop targets that say no: while carrying, the pointer shows a "no"
   sign over a place where a drop wouldn't do anything.
3. Drag a picture out of the Page Viewer: its address, dropped on
   Pictures or on Files (which would fetch it with `http_get`, step 127).
4. Move instead of copy: with Shift held when dropping on Files, the
   file is moved (`rename`), as after a Cut.
