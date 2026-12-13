# Step 97: a text editor in a window

**Goal:** Start, Programs, Editor: a window to write in.

```
+---------------------------------------------------+
| *notes.txt - Editor                        _ [] X |
| File                                              |
| +-----------------------------------------------+ |
| |Hello, desk                                  |^| |
| |my line two|                                 | | |
| |                                             |#| |
| |                                             | | |
| |                                             |v| |
| +-----------------------------------------------+ |
| Saved notes.txt                      Ln 2, Col 12 |
+---------------------------------------------------+
```

- typing, Backspace, Delete, Enter, Tab (4 spaces);
- the arrows, Home, End, Page Up, Page Down; a click puts the cursor
  there;
- a menu bar: File, with New, Open..., Save, Save As..., Exit; and
  Ctrl-N, Ctrl-O, Ctrl-S;
- a dialog for a file's name;
- a scroll bar: its arrows, its track, its thumb to drag; the wheel;
- the title says the file's name, and `*` when there are changes to save;
- a status bar: what happened, and where the cursor is.

```bash
make screen
```

```
hobby> desk
```

As in step 96, the part that needs no screen is a library, tested on
its own: `disk/text.hob`. The rest is desk.

## The text: text.hob

```
struct Text {
    bytes: [TEXT_SIZE]u8,
    length: i64,
    cursor: i64,                        // where typing goes: 0 to length
    changed: bool,                      // since set: to save
}
```

One array, newlines included, and the cursor an offset in it. Typing
moves everything after the cursor one place to the right:

```
fn Text.insert(t: *Text, c: u8) -> bool {
    if t.length == TEXT_SIZE {
        return false;
    }
    i: i64 = t.length;
    while i > t.cursor {
        t.bytes[i] = t.bytes[i - 1];
        i -= 1;
    }
    ...
```

That's at most 64 KiB moved per key, well under a millisecond. The
terminal editor, `edit`, keeps a gap at the cursor so that nothing
moves (step 16): better for big files, more to explain. For a window
on a 1990s desktop, the simple way is fast enough, and the editors of
then had limits too: 64 KiB was a common one.

Lines aren't stored: a line is what's between two newlines, found when
needed.

| | |
|---|---|
| `line_start(at)`, `line_end(at)` | the line around a byte: back to a newline, on to one |
| `lines()` | how many: the newlines, plus one |
| `line(n)` | where line n starts |
| `line_text(n)` | its bytes, without the newline |
| `where()` | the cursor's line and column |
| `move_to(line, column)` | the cursor there, or as near as there is |

Finding line 500 means counting 499 newlines from the start. Drawing
does it once per paint, for the first line shown, then goes on from
line to line. An editor for big files keeps a table of where lines
start; here, there's no table to keep right.

`move_to` makes the arrows easy: Up is `move_to(line - 1, ...)`, and a
line too short, or none, is its business:

```
fn Text.move_to(t: *Text, line: i64, column: i64) {
    if line < 0 {
        t.cursor = 0;
        return;
    }
    start: i64 = t.line(line);
    end: i64 = t.line_end(start);
    ...
    t.cursor = start + column;
    if t.cursor > end {
        t.cursor = end;
    }
}
```

`load` reads a file straight into `bytes`, with the system call that
`read_file` uses (step 14): first with no buffer, for the size. A file
bigger than 64 KiB is refused before anything changes.

### Its tests

```
test "a newline typed splits a line" {
    t: Text;
    _ = t.set("onetwo");
    t.move_to(0, 3);
    _ = t.insert('\n');
    line: i64, column: i64 = t.where();
    expect(equal(t.line_text(0), "one") && equal(t.line_text(1), "two"));
    expect(line == 1 && column == 0);
    t.backspace();                      // And Backspace joins them.
    expect(equal(t.content(), "onetwo") && t.lines() == 1);
}
```

Each test has a `Text` on its stack: 64 KiB. Stacks have grown as needed
since step 73.

## The window

The Editor's inside, from the top:

- the **menu bar**, with File;
- the **text's box**, sunk in, white, and the scroll bar on its right;
- the **status bar**: a message on the left, `Ln 2, Col 12` on the right.

Its parts are worked out from the inside's size each time, as the
Calculator's buttons are: `text_box`, `scroll_bar`, `rows` (how many
lines fit). Make the window bigger, and more lines show.

### Drawing text with a font whose letters aren't all as wide

`edit`, in a terminal, puts column 12 at the twelfth cell. With a
proportional font (step 92), the cursor's x is the width of what's
before it:

```
if doc.cursor >= at && doc.cursor <= end {
    cx: i64 = x + 4 + sans.width(doc.content()[at..doc.cursor]);
    gfx_rect(cx, y + 2 + row * LINE_H, 1, LINE_H, BLACK);
}
```

And the other way, a click's x to a column: add up the characters'
widths until the x is past the middle of one:

```
fn column_at(line: []const u8, x: i64) -> i64 {
    at: i64 = 0;
    for i: i64 in 0..line.len {
        w: i64 = sans.width(line[i..i + 1]);
        if x < at + w / 2 {
            return i;
        }
        at += w;
    }
    return line.len;
}
```

Up and Down use it too. Going up from column 30 of a line of `m`s to a
line of `i`s, the cursor should stay at the same x, not the same
column: the line above has many more characters in the same width. So
Up works out the x the cursor is at, and finds the column nearest it on
the other line. And it remembers that x, `goal_x`, while Up and Down
are pressed: going down through a short line and on to a long one, the
cursor comes back to where it was. Any other key forgets it.

### The menu bar

File opens a menu: the start menu's code from step 95, a `Menu` like
the others, opened under the word instead of above the start button.

```
add(FILE_MENU, "New", ICON_NONE, -1, DO_NEW);
add(FILE_MENU, "Open...", ICON_NONE, -1, DO_OPEN);
add(FILE_MENU, "Save", ICON_NONE, -1, DO_SAVE);
add(FILE_MENU, "Save As...", ICON_NONE, -1, DO_SAVE_AS);
add(FILE_MENU, "", ICON_NONE, -1, DO_NOTHING);
add(FILE_MENU, "Exit", ICON_NONE, -1, DO_EXIT_EDITOR);
```

`open_menu(menu, x, y)` puts it anywhere. Hovering, clicking, Esc: all
as before. While it's open, the word File is lit, and `close_menus`
puts it back.

The `...` after Open and Save As is the old convention: this item asks
something before it acts. New and Save act at once.

### The scroll bar

```
  ^    the up arrow: a line up
  |
  #    the thumb: where the lines shown are, in all of them,
  #    and how many: as long, in the track, as they are in the text
  |
  |    the track: a click above or below the thumb is a page
  v    the down arrow
```

The thumb's place and length come from three numbers: the lines shown,
the lines in all, and the first line shown, `first_line`.

```
h: i64 = clamp(track_h * rows(ih) / doc.lines(), 12, track_h);
return track_y + (track_h - h) * first_line / most, h;
```

`most` is the furthest down the text can go: its last line at the
bottom of the box. At 0, the thumb is at the top of the track; at
`most`, at the bottom. (Not smaller than 12 pixels: a thumb for a line
in thousands has to be something to take hold of.)

Dragging the thumb goes the other way: from where it is in the track to
a first line. It's taken where it was pressed (`thumb_grab`), so it
doesn't jump to put its top under the pointer.

Scrolling doesn't move the cursor. Typing does bring it back into
sight: after each key, if the cursor's line isn't shown, the text
scrolls until it is.

The wheel comes as keys (step 91). Since this step they go to the
active window too, with the other keys: the Editor scrolls three lines
a click.

### The title

```
*notes.txt - Editor
```

The title is the window's, and windows found each other by their titles
until now (`show_window`: is there one with this title?). The Editor's
changes, so windows have a `program` now: the action that opens them,
`DO_EDITOR`. `find(program)` finds a window by what it is, whatever it
says.

`retitle` builds the title in a global array, and the window's `title`
is a slice of it. It's drawn again, with the taskbar's button, only
when it changes: the first key after a save adds the `*`, the others
don't.

## A dialog

Open and Save As need a name: a small window, Open or Save As, with a
field to type in and two buttons. Enter is OK, Esc is Cancel.

```
+---------------------------------+
| Save As                  _ [] X |
|  File name:                     |
|  +---------------------------+  |
|  |notes.txt|                 |  |
|  +---------------------------+  |
|               [  OK  ] [Cancel] |
+---------------------------------+
```

It's a window like the others, with its program, `DIALOG`, and its
event function. Keys go to it because it's the active window. OK or
Cancel closes it and brings the Editor back to the front.

Its buttons are step 96's. The Calculator had them to itself: which
button was held was a global, `held_button`. With buttons in two
windows, the held button belongs to a window, `held_window`, and the
code that presses, releases and draws them takes a window and its list
of buttons:

```
fn button_event(w: *Window, list: []Button, kind: i64, x: i64, y: i64) -> i64
fn draw_buttons(w: *Window, list: []Button, x: i64, y: i64)
```

`button_event` returns the button clicked, or -1. The Calculator's
event function shrank to that and its keys.

Real dialogs are **modal**: the window they belong to ignores clicks
until they're answered. This one isn't: click the Editor, and the
dialog stays open behind it. Nothing breaks, since the dialog's OK
works on the Editor whenever it's pressed.

## Messages

What the status bar says comes from `say`, in up to four parts, since
Hob has no string concatenation:

```
say("Can't open ", name, ": ", error_text(err));
```

`error_text` turns the kernel's error codes into words (step 35).

## Tests

- `disk/text.hob`'s tests (`tests/run.py text`): typing, lines, moving
  by lines, a newline splitting a line and Backspace joining it, a file
  that isn't there, a full text.
- screen.py's `test_editor`: from the Programs menu; typed text and the
  title's `*`; Home, Up, End, Backspace and the status bar; Ctrl-S and
  the Save As dialog, its OK clicked; File, New; File, Open, the file
  saved; a click placing the cursor; a file that isn't there; on a
  101-line file, Page Down, the scroll bar's arrow, the wheel, and the
  thumb dragged to the end; File, Exit; then, in the shell, `cat
  notes.txt`.

## Try it

```bash
make screen
```

```
hobby> desk
```

Start, Programs, Editor. Open `/std.hob` and scroll through it. Write
something, save it, and `cat` it from the shell after Ctrl-C.

### Exercises

- **Selection**: Shift with the arrows, or a drag, to select text, drawn
  in dark blue; then typing replaces it, and an Edit menu has Cut, Copy
  and Paste.
- **Save changes?**: New, Open and Exit forget unsaved changes. Ask
  first, in a dialog with three buttons: Yes, No, Cancel.
- **A blinking cursor**: desk paints only what changes. What has to
  change twice a second?
- **Modal dialogs**: while the dialog is open, clicks on the Editor do
  nothing.
- **Long lines**: they go off the right edge. Wrap them at the box's
  width, or add a horizontal scroll bar.

## Next

Every program on the desktop is part of desk. A desktop's programs are
usually programs: each its own process, drawing in its windows through
messages to the program that owns the screen. That needs a way for
processes to share pixels, and to send each other events.
