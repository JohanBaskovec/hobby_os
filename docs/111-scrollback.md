# Step 111: the Terminal keeps what scrolled away, in colour

**Goal:** two things the Terminal of step 105 lacked, and that a person
who works in it misses at once:

- **the history.** A program that prints 100 lines shows its last 23:
  the others went up off the grid, gone. Now 500 lines are kept, and the
  mouse's wheel, or Shift-Page Up and Down, scrolls back to them.
- **colours.** `ESC [ 31 m` makes what follows red, on most terminals. Ours
  understands it now, and two programs use it: `ls` shows folders in
  blue, `grep` what it found in red. But only in a Terminal window: they
  have to know where their output goes. For that, the kernel gets system
  call 40, `terminal`.

## The history

The grid is `rows` lines of `MAX_COLS` cells (`text`, `attr`), as before.
When a line goes up off its top (`scroll`), it isn't dropped any more: it
goes into the history, two arrays of 500 lines of cells.

To say where a line is, each line gets a **number**, counted since the
Terminal started:

```
pushed: i64;        // how many lines went up, ever:
                    // the grid's row r is line pushed + r
```

Line L of the history is in slot `L % HISTORY`: a ring. When the 501st
line goes in, it takes the slot of the 1st, which is lost. `char_at` and
`attr_at` find any line's cell, in the grid or the history:

```
fn char_at(number: i64, col: i64) -> u8 {
    if number >= pushed {
        return text[(number - pushed) * MAX_COLS + col];
    }
    if number < pushed - kept() {
        return ' ';                         // gone
    }
    return hist_text[number % HISTORY * MAX_COLS + col];
}
```

### The view

What the window shows is a **view**: `back` lines up from the grid. With
`back == 0`, it's the grid, as before. Row v of the view shows line
`pushed - back + v`. `show` draws through `char_at`, whichever it is.

- The wheel: 3 lines a click. Shift-Page Up and Down: a page, less a
  line. `back` stays between 0 and the lines kept.
- Typing (a character, or Ctrl-V) brings the view back down: you type at
  the prompt, so you should see it.
- Output while you read the history doesn't move what you read: `scroll`
  adds the lines it pushes to `back` too. A program printing a line a
  second doesn't drag the text away under you.
- A thin thumb in the right margin says where you are, while `back > 0`.

### Selections, by line number

Step 106's selection was two cells of the grid, `row * MAX_COLS + col`.
A row of the grid isn't a line any more: when output scrolls, row 3 holds
another line. So the selection is two cells of **numbered lines**:
`line * MAX_COLS + col`. Selected in the history, it stays on the same
text when lines scroll; Ctrl-Shift-C copies it with `char_at`.

## Colours

A cell's attribute was 1 for reverse video. Now it's a byte with room for
more:

```
const A_COLOUR: u8 = 15;        // 0: the usual, 1 to 8: ESC [ 30 to 37 m
const A_BRIGHT: u8 = 16;        // ESC [ 1 m, or 90 to 97 m
const A_REVERSE: u8 = 128;      // ESC [ 7 m
```

`pen` is the attribute of what's written now (it was `reverse: bool`).
`ESC [ ... m` changes it, a number at a time: `1;34` is bright, then
blue. 0 or nothing resets it; 22, 27 and 39 undo one part. `ink` turns an
attribute into a colour: a palette of 8 of our own, and 8 brighter, a
little softer than pure red and blue on a dark background.

## Who may use them? System call 40

`ls` could always write `ESC [ 34 m`. But its output isn't always a
Terminal's:

- at the console, it also goes to the serial line, which tests read
  (and other machines: `remote`, step 46), where `ESC [` would only be
  noise;
- in `ls | grep .hob`, it goes to grep, which would find the escapes in
  the names;
- in `ls > list.txt`, to a file.

Unix's answer is `isatty`: is this descriptor a terminal? There, a
terminal window is a *pseudo-terminal*, a device of its own. Ours is a
pipe, like the one in `ls | grep`. What tells them apart is who reads
it, and only the reader knows. So the reader says so: the Terminal
**marks** the pipe it reads, before it gives its write end to sh.

```
fn file_terminal(t: *Files, fds: i64, fd: i64, mark: i64) -> i64
```

The mark is a field of the `File`, `terminal`. A descriptor points to a
File, and sh's descriptors 1 and 2 point to the Terminal's pipe's File;
so do those of each program sh starts, which get copies of them. All see
the mark. A pipe sh makes for `ls | wc`, or a file, is another File:
not marked. Only a pipe's write end can be marked (-12 for anything
else), and the console never is.

std.hob:

```
fn is_terminal(fd: i64) -> bool         // may I use colours on fd?
fn mark_terminal(fd: i64) -> i64        // the Terminal's: fd is mine
```

`ls` asks once, `is_terminal(STDOUT)`, and puts `ESC [ 1;34 m` before a
folder's name, `ESC [ 0 m` after. The escapes take no room on the screen:
the padding to 24 columns counts the name only. `grep` puts `ESC [ 1;31 m`
around each match, unless it's `grep -v` (whose lines have none).

## Tests

- `tests/programs/terminal_mark.hob`: the console isn't a terminal; a new
  pipe isn't; its read end, or a file, can't be marked (-12); its write
  end can, and then is one; another pipe isn't; a child, through its copy
  of the descriptor, sees the mark.
- `tests/screen.py`, `test_scrollback`: in a Terminal, `ls box`, its
  folder `blue/` drawn in the bright blue, columns 2 to 6 of its row; `echo
  hello there | grep ell`, `ell` in red; `ls box | cat`, no colours (the
  text reads back with the usual colour). Then `cat numbers.txt`, 100
  lines; the wheel, 3 lines back (`line 75` at the top); Shift-Page Up,
  a page more (`line 52`); a drag over `line 52`, Ctrl-Shift-C; `echo `
  typed brings the view down, Ctrl-V and Enter print `line 52`.

The screen tests' disk gets `ls`, `grep`, `mkdir` and `rm` for it.

## Exercises

- **Backgrounds**: `ESC [ 40 m` to `47 m`. A second attribute byte, or
  four more bits.
- **Search**: Ctrl-Shift-F, a text, and the view goes back to the last
  line that has it.
- **More colours**: `ls` in green for programs (it would have to read
  each file's first 8 bytes, as Files does), `sh`'s prompt in bold.
- **The history on disk**: Save the history, from a menu, into a file.
