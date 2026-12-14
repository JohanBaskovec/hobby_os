# Step 106: a clipboard

**Goal:** copy in one program, paste in another. The Calculator's result
goes into the Editor, a line from the Editor becomes a command in the
Terminal, and a Terminal's output goes back to the Editor.

| program | copy | paste |
|---|---|---|
| Calculator | Ctrl-C: the display | Ctrl-V: as if typed (`7*6=` works it out) |
| Editor | Ctrl-C, Ctrl-X, Edit menu: the selection | Ctrl-V, Edit menu: in place of the selection |
| Terminal | Ctrl-Shift-C: the cells the mouse selected | Ctrl-V: as if typed, a newline as Enter |

The programs are separate processes, each with its own memory (step 101).
The clipboard has to live somewhere all of them can reach. desk is the
obvious place: it starts first and runs until the end, and every program
already talks to it.

## Where the text is

desk makes the clipboard at its start, with `std.share` (step 98): 16
KiB of memory under the key `0x636c6970` ("clip" in ASCII).

```
 0        8                                        16384
 ┌────────┬────────────────────────────────────────┐
 │ length │ the text (at most 16376 bytes)         │
 └────────┴────────────────────────────────────────┘
```

It's one more shared region in `mem`: step 104's desk with 10 programs
shows 12 now. Any program that calls `std.share` with the same key gets
the same pages. So pasting needs no messages: `window_paste` maps the region the
first time it's called, reads the length, and returns the bytes that
follow.

```
fn window_paste() -> []const u8 {
    if _clipboard.len == 0 {
        memory: []u8, err: i64 = std.share(CLIPBOARD_KEY, CLIPBOARD_SIZE);
        ...
    }
    n: i64 = (_clipboard.ptr as *i64)[0..1][0];
    ...
    return _clipboard[8..8 + n];
}
```

## Only desk writes

Programs could write there too, since the pages are shared. But then two
programs copying at the same time would mix their texts, and one that
crashes halfway (step 103) would leave half a text. So the protocol has
one writer. A program sends its text to desk with a new request,
`REQUEST_COPY` (7), and desk writes it.

A message's text holds 48 bytes, so `window_copy` sends the text in
pieces. Each piece says where it goes, how long the whole text is, and
how much it carries itself:

```
args: at, total, piece          text: piece bytes
```

desk's `copy_piece` puts each piece in place:

- the first one (`at` is 0) sets the length to 0, so a paste in the
  meantime sees an empty clipboard instead of a mix of old and new;
- the last one (`at + piece == total`) sets the length.

The pieces of one program come through its own pipe, in order. Two
programs copying at the very same moment could still mix their pieces.
One person copies one thing at a time, so that doesn't come up.

A copy of 1,000 bytes takes 21 requests. That's nothing next to the
pixels a window sends, and it never blocks: desk reads every program's
requests all the time.

## Copy, then paste at once

`window_copy` only sends requests: desk writes the text later. A program
that copies and pastes straight away can get the old text. No program
here does that. The time between Ctrl-C and Ctrl-V, a person's, is much
longer than desk needs.

A paste can also run while desk is writing, between two pieces. It then
sees the length 0 that the first piece set, and pastes nothing. That's
better than a torn text, but it isn't a lock. Both sides would need one
to be exact, and a process can't wait for a lock while desk might be
the one holding it.

## The Editor: a selection

`text.hob` got two functions: `insert_text`, for a paste, and `remove`,
for a cut. `Text.remove(from, to)` slides the bytes after `to` back, the
way `erase` does for one. There's a test: parts past the end, and a
backward range.

The selection is two numbers. `anchor` is where it started, and the
cursor is where it ends, in either order. `selected()` gives them
smallest first, or the cursor twice when there's no selection:

- **Shift** with a key that moves the cursor (arrows, Home, End, Page Up
  and Page Down) sets `anchor` if it wasn't set. Without Shift, `anchor`
  goes.
- **The mouse**: a press puts the cursor there and sets `anchor`, and
  dragging moves the cursor. A click (no move) leaves no selection.
- **Typing** replaces the selection. Backspace and Delete delete it, and
  only it.
- **Ctrl-A**: `anchor` at 0, the cursor at the end.

It's drawn as a light blue rectangle behind each line's selected part,
measured with the font's widths like the cursor. A line whose newline is
selected gets a few more pixels, so an empty line in the middle of a
selection shows up too.

The Edit menu is a second `window_menu` (step 102): desk draws it, and
says `EVENT_MENU` with menu 1. Cut, Copy and Paste say in the status bar
what they did: `Copied 20 bytes`, or `Nothing is selected`.

## The Terminal: cells

The Terminal can't use Ctrl-C to copy: that's how a program is stopped
(step 105). So copy is **Ctrl-Shift-C**, as in most terminals on Linux.

Its selection is made of cells in the grid. `mark` and `mark_end` are
`row * MAX_COLS + col`, so "from one to the other" is every number in
between: whole rows in the middle, the ends cut. Selected cells are drawn
in reverse video, the same way as cells set with `ESC [ 7 m`. A copy
drops the blanks at each row's end and puts a newline between rows.

A paste goes through `typed`, the function a key goes through, so a
pasted line is shown and edited like a typed one. A newline in it acts
as Enter: pasting three lines runs three commands.

It didn't work the first time. The selection was gone before Ctrl-Shift-C
arrived. desk sends every key, Ctrl alone included, and every key
cleared the selection. Now only a key that types something clears it.

## The Calculator

Ctrl-C copies the display, as `calc.display()` returns it: `144`, `-0.5`.
Ctrl-V turns each byte into a key the way typing would (`calc_key`), so
`12*12=` pasted shows `144`. A `C` in the text is skipped: in the
Calculator it means Clear, and a pasted text shouldn't start over.

## Tests

- `disk/text.hob`: "a part removed, a text inserted".
- `tests/screen.py`, `test_clipboard`:
  - the Calculator's `144`, pasted in the Editor after `x = `;
  - Shift-Home in the Editor: the line selected (blue behind it), and
    Ctrl-C says `Copied 20 bytes`;
  - Ctrl-V in a Terminal, then Enter: `echo from the editor` runs;
  - a drag over its output: the cells in reverse video, copied with
    Ctrl-Shift-C;
  - Ctrl-A, Ctrl-V in the Editor: `from the editor`, the cursor at
    column 16;
  - Edit, Cut: `Copied 15 bytes`, and the text is empty;
  - `7*6=` copied from the Editor and pasted in the Calculator: `42`.

## Exercises

- **More than text**: give the clipboard a type at offset 8 (text,
  pixels), and let the Calculator refuse what isn't text.
- **One request**: copy in one go instead of pieces. The program shares
  memory under a new key, writes the text there, and sends that key in
  one `REQUEST_COPY`. desk copies the text from it. What happens if the
  program changes the text before desk has read it?
- **Middle click**: on Linux, selecting is enough to copy, and the
  middle button pastes. Add it to the Terminal.
- **Undo**: a cut or a paste is easy to make by mistake. Keep the
  Editor's last change, and give Ctrl-Z.

## Next

A window that shows folders: a file browser.
