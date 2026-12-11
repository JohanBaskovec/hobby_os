# Step 9: A text editor

**Goal:** a full-screen text editor, running inside hobby_os as a program,
to create and change files without leaving the OS. It's the tool we'll use
to write Hob code for the compiler, later.

**Code:**
[`user/edit.hob`](../user/edit.hob) (the editor),
[`src/console.s`](../src/console.s) and [`src/proc.s`](../src/proc.s)
(waiting for a key with a time limit),
[`src/syscall.s`](../src/syscall.s) (the `getc_timeout` system call)

> **Since step 16**, the editor is written in Hob, and built by hobc
> inside hobby_os: see [lesson 16](16-programs-in-hob.md). This
> lesson describes the assembly version: it's in the commit of this step
> (see the README), and until step 15: `git show c8abca3:user/edit.s`.

## What you'll see

`edit hobbyfs.txt`, in a terminal of 20 rows and 60 columns:

```
HobbyFS: how this file is stored
================================

The disk is cut into blocks of 512 bytes, numbered from 0.

Block 0 is the superblock. It starts with the word HOBBYFS a
everything else is.
...
This file is about 1300 bytes: more than two blocks can hold
 hobbyfs.txt                            line 1/31, column 1
Ctrl-S: save   Ctrl-Q: quit
```

The status bar (second line from the bottom) is in reverse video. Lines
longer than the screen are cut; move the cursor along one and the view
scrolls sideways.

| Key | Does |
|-----|------|
| arrows | move the cursor |
| Home, End | start, end of the line |
| Page Up, Page Down | one screen up, down |
| Backspace, Delete | delete before, after the cursor |
| Enter | new line |
| Tab | 4 spaces |
| Ctrl-S | save |
| Ctrl-Q | quit (twice, if there are unsaved changes) |

`edit newfile.txt` starts an empty file, created when you save.

## Drawing on a terminal

### Escape sequences

hobby_os has no screen: it sends characters down the serial line, and your
**terminal** (the program on your computer) displays them. Terminals don't
only print text: they understand commands mixed into it, **escape
sequences**, which start with the ESC character (27, written `\033`):

| Sequence | Effect |
|----------|--------|
| `ESC [ row ; col H` | move the cursor (rows and columns count from 1) |
| `ESC [ H` | move it to the top left |
| `ESC [ K` | clear from the cursor to the end of the line |
| `ESC [ 2 J` | clear the whole screen |
| `ESC [ 7 m` / `ESC [ m` | reverse video on / back to normal |
| `ESC [ ? 25 l` / `ESC [ ? 25 h` | hide / show the cursor |

They come from the **VT100**, a terminal made by DEC in 1978, and became the
standard "ANSI" sequences: every terminal program today still understands
them. The shell's `clear` command (step 3) already used one.

### Redraw everything

After each key, [`refresh`](../user/edit.hob) rebuilds the **whole** screen in
a buffer (`outbuf`): hide the cursor, go to the top left, every row of text,
the status bar, the message line, put the cursor where it belongs, show it.
Then it sends everything with **one** `write` system call. That's up to
about 2000 characters per key on an 80×24 screen, which is nothing for a
virtual serial line. Building it
all first avoids flicker: the terminal receives the new screen in one go,
and the hidden cursor doesn't jump around while it's drawn.

Real editors over slow lines (a 1980 modem: 120 characters per second) only
send what changed. That's a lot more code.

One subtlety: each row is cleared with `ESC [ K` **before** its text, not
after. When a row's text exactly fills the width, the cursor is left on the
last column, and many terminals would then clear that last character.

### How big is the terminal?

We need its size to know how many rows to draw. The trick: move the cursor
to row 999, column 999 (the terminal stops it at its bottom-right corner),
then send `ESC [ 6 n`, "where is the cursor?". The terminal answers by
**typing** the answer into our input: `ESC [ 24 ; 80 R`. We read it with
`getc` like keys.

But what if the terminal doesn't answer? `getc` would wait forever. So
we need a way to wait for a key **with a time limit**.

## A new system call: getc_timeout

`getc_timeout(milliseconds)` returns a key, or -2 if none came in time.
In the kernel, it's a small extension of step 8's sleep:

- [`sleep_until(channel, deadline)`](../src/proc.s) is `sleep` plus a
  deadline (a value of the time counter). The scheduler, which already woke
  up `sleep(ms)` callers at their time, now wakes **any** sleeper whose
  deadline has come.
- [`console_getc_timeout`](../src/console.s) sleeps on the keyboard buffer
  with a deadline. When it wakes up, it checks: a key arrived (return it),
  or the time is up (return -2), or neither (sleep again).

The `sleep(ms)` system call is now simply a `sleep_until` on a channel that
nobody ever wakes up, so only the deadline ends it.

The editor waits up to a second for the terminal's answer. With no answer,
it assumes the classic 24 rows of 80 columns.

## Reading keys

Arrow keys and others don't send a character: they send escape sequences
too.

| Key | Sends |
|-----|-------|
| ↑ ↓ → ← | `ESC [ A`, `ESC [ B`, `ESC [ C`, `ESC [ D` |
| Home, End | `ESC [ H`, `ESC [ F` (or `ESC [ 1 ~`, `ESC [ 4 ~`, or `ESC O H`...) |
| Delete | `ESC [ 3 ~` |
| Page Up, Page Down | `ESC [ 5 ~`, `ESC [ 6 ~` |

[`read_key`](../user/edit.hob) turns them into numbers from 1000 up
(`KEY_UP`...), so the rest of the editor deals with single values.

But the Esc key alone sends a lone ESC. How do you tell "Esc" from "the
start of an arrow"? With `getc_timeout` again: after an ESC, wait 50 ms. The
rest of a sequence arrives at once (the terminal sends it all together),
while no human types `[` within 50 ms of pressing Esc. Terminal editors like
vim have exactly this delay (`ttimeoutlen`).

Control keys arrive as small numbers: Ctrl-A is 1, Ctrl-B is 2... so Ctrl-Q
is 17 and Ctrl-S is 19. Ctrl-C (3) never reaches the editor: the kernel
catches it and stops the program (step 7). The editor's screen stays as it
was; `clear` cleans it up.

## Storing the text: a gap buffer

How do you store text that changes at the cursor, all the time?

- **One array of characters**: simple, but inserting a character near the
  start of a big file means shifting everything after it, at every key.
- **An array of lines**: each line is its own array. Better, but it needs a
  memory allocator for lines that grow, shrink, split and join. That's a lot
  of assembly.
- **A gap buffer**: one array, with a **gap** (unused space) at the cursor.

```
buf:   H e l l o · · · · · · · w o r l d
                 ^gap_start    ^gap_end
       the text = "Hello" + "world", cursor between them
```

Everything at the cursor is instant:

- **Typing** a character writes it at `gap_start`, which moves right: the
  gap shrinks by one.
- **Backspace** moves `gap_start` left: the character falls into the gap.
  **Delete** moves `gap_end` right.
- **Moving the cursor** moves one character across the gap. Left: the
  character before the gap is copied to just before `gap_end`, and both
  move left.

```
move left:   H e l l o · · · · · · · w o r l d
             H e l l · · · · · · · o w o r l d
```

The cursor **is** the gap: there's no separate cursor variable. Up, down,
Home, End and Page Up/Down are all made of single steps left or right.
Emacs has stored text like this since the 1980s.

**When the gap is full**, `grow_gap` asks the kernel for 4
KiB more with `sbrk`. The buffer is the last thing the editor allocated, so
the new memory comes right after it. The text after the gap is moved to the
new end, and the gap is 4 KiB bigger. (That's why the editor allocates its
output buffer first: so nothing ever sits after the text.) The Hob version,
[`grow`](../user/edit.hob), moves the text to a new buffer twice as big
instead: see [lesson 16](16-programs-in-hob.md).

**Saving** needs the text in one piece, without the gap in the middle. So
[`save_file`](../user/edit.hob) moves the cursor to the end (the gap is then
after all the text), writes `buf[0 .. length)` with `write_file`, and moves
the cursor back.

### Lines and columns

The text is just characters, with `\n` between lines. The editor finds
things by counting:

- the cursor's line = the number of `\n` before it, and its column = the
  distance from the last `\n`;
- where line N starts: skip N `\n` from the beginning.

That's a pass over the text at every key: fine for files of a few thousand
lines, too slow for a million. Real editors keep an index of where lines
start, and update it as you type.

### Up and down

Up means: same column, previous line. So: remember the column, go to the
start of the line (Home), step left once (onto the end of the previous
line), Home again, then step right as many times as the column, but stop at
the end of the line if it's shorter.

### Scrolling

`top_line` is the first line shown. Before drawing, if the cursor's line is
above it, it becomes the cursor's line; if it's below the last row,
`top_line` moves down just enough. `left_col` does the same sideways, for
long lines.

## Safety

- **Unsaved changes:** Ctrl-Q with unsaved changes only shows a warning; a
  second Ctrl-Q in a row quits anyway.
- **Not in the background:** `edit file &` would get no keys and draw over
  the shell's screen. The editor checks with `getc_timeout(0)`: in the
  background, `getc` returns -1 at once (step 8), and the editor refuses to
  start.
- **What it doesn't handle:** only ASCII. Bytes from 128 up (like `é` in
  UTF-8, which takes two) are shown as `?`, and tab characters in a file
  are shown as one space.

## Try it

```bash
make run
```

- `edit hello.txt`, change something, Ctrl-S, Ctrl-Q, `cat hello.txt`.
- `edit todo.txt` to create a file. Write a few lines, save, quit, `ls`.
- `edit hobbyfs.txt`: Page Down, End on a long line (the view scrolls
  sideways), change something, Ctrl-Q (warning), Ctrl-Q again (changes
  lost).
- `ticker &` then `edit todo.txt`: the ticker's output lands in the middle
  of the editor's screen, until the next redraw. Both programs share one
  terminal, and nothing arbitrates.
- Make your terminal window smaller or bigger before starting `edit`.

### Exercises

- **Line numbers** in a margin on the left. You'll need to account for the
  margin's width when placing the cursor.
- **Search** (Ctrl-F): read a word on the message line, then move the cursor
  to its next occurrence.
- **Remember the column:** going down through a short line moves the cursor
  left, and it stays there. Real editors remember the column you wanted and
  go back to it on the next long line.
- **Undo** (Ctrl-Z): record each change (insert or delete, position,
  character) in a list, and play it backwards.
- **Real tabs:** keep tab characters and show them up to the next multiple
  of 4 or 8 columns. Every column calculation has to account for them.

## Next

Steps 10 to 15: **a compiler for Hob**, our own language (see
[its design](language.md)), written in assembly and running inside
hobby_os. You'll write Hob code with this editor, and the compiler will
turn it into programs. Step 10 is the first stage: the **lexer**, which
cuts source code into tokens (numbers, names, symbols, keywords).
