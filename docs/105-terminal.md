# Step 105: a terminal: the shell in a window

**Goal:** until now the shell needed the whole screen (the console), or
the serial port. Now it also runs in a window: Start, Programs,
**Terminal**. Several at once, each with its own `sh`, next to the
Editor and the Calculator.

```
sh> echo hello
hello
sh> ls | wc
68 lines, 205 words, 2519 bytes
sh> spin
.^C
[exited with code 255]
sh> exit
```

`user/terminal.hob` is 454 lines. It's the first program that runs other
programs inside a window. To make it work, two things changed in how
Ctrl-C reaches programs, and `kill` changed too.

## What a terminal is

A program writes bytes: `hello\n`, or `\x1b[2J` (clear the screen). Something
has to turn them into pixels. On the console, that's the kernel
(src/screen.hob, step 31). In a window, it's a program: the terminal.
That's all a TERMINAL EMULATOR is (xterm, the macOS Terminal): a program
that does what a hardware terminal, a VT100, did with the bytes it
received.

`terminal` starts sh with two pipes:

```
             to_sh (pipe)                    keys typed
terminal  ──────────────────▶  sh (stdin)  ◀───────────── desk
          ◀──────────────────  sh (stdout, stderr), and its programs
             from_sh (pipe)
```

sh doesn't know it's in a window: its input and output are pipes, as
when it ran over the network (step 46). Every program it starts gets
the same output, so `ls`'s list comes back through `from_sh` too.

The terminal waits for two things at once with `poll` (step 85): desk's
events (keys, a new size) on its standard input, and what sh writes.

## The grid

What the terminal shows is a grid of characters, `text` and `attr`
(reverse video), as in src/screen.hob. `put` takes one byte at a time,
the same way the console does:

- a printable character goes at the cursor, and the cursor moves on;
- `\r`, `\n`, Backspace and Tab move the cursor;
- `ESC [` starts a SEQUENCE: numbers, then a letter that says what to
  do. `H` moves the cursor, `J` and `K` clear, `m` sets reverse video,
  `6n` asks where the cursor is. The terminal answers that one as if it
  were typed, through `to_sh`.

The parser is the console's, moved from the kernel to a program.
`escapes`, the console's test program, gives the same screen in a
Terminal.

The grid is always 84 x 40 in memory, the most a maximized window shows.
`cols` and `rows` say how much of it the window shows now. A resize
doesn't move any characters: the grid just shows less or more of them.
If the cursor's line would be below the bottom, everything scrolls up
first.

### Drawing only what changed

A redraw of the whole grid is 3,000 characters of 40 squares each, too
slow to do for each byte. So, as the console does:

- `put` notes the rows it changed (`dirty`);
- `take_output` reads what sh wrote, 4 KiB at a time, until nothing is
  left (or 64 KiB, so that keys still get a turn);
- `show` draws the changed rows once, with the cursor as a reversed
  cell, and asks desk to show just those rows (`window_show` with their
  rectangle).

`cat` of a 100-line file is one or two redraws, not 100.

## Line mode

On the console, the KERNEL shows what you type, and Backspace erases it
(file.hob's line). A program only gets the line when Enter is
pressed. That's the console's LINE DISCIPLINE.

A pipe has none, so the terminal does it. It keeps the line being typed
(`line`), shows each character, erases one on Backspace, and sends the
whole line, `\n` included, on Enter. sh gets lines, exactly as before.

That's LINE MODE, as telnet's. Unix does it differently: a
PSEUDO-TERMINAL (`/dev/pts/3`) is a pipe with a line discipline in the
kernel. The terminal emulator writes raw keys into it. A program that
wants single keys (an editor, a game) switches the discipline off
(`stty raw`). Here there's no way to switch it off, so the full-screen
`edit` and `sketch` don't work in a Terminal; they need the console.

## Ctrl-C

Ctrl-C had one meaning since step 37: the kernel stops the FOREGROUND
GROUP, the programs the console's shell waits for. With desk started
from the console, that group was desk and every program it started,
because `spawn` puts a program in its parent's group. So Ctrl-C in a
Terminal would have ended the whole desktop.

Three changes:

1. **desk catches Ctrl-C** (`catch_ctrl_c(true)`, as sh does since
   step 45). The kernel doesn't stop it.
2. **A caught Ctrl-C is a key.** In src/virtio.hob, `kbd_raw_event` gave
   every Ctrl-C to the console, which stopped the foreground group. Now,
   if `proc_kill_foreground` stopped nobody, the key goes into the ring
   like any other: desk gets C with Ctrl held, and gives it to the
   window in front (EVENT_KEY with MOD_CTRL). sketch and rally don't
   catch it, and stop as before.
3. **desk's programs get groups of their own** (`spawn_job` with
   `NEW_GROUP`). Otherwise the foreground group would be desk plus its
   programs, and Ctrl-C would stop all of them but desk.

So Ctrl-C no longer leaves desk. Start, Shut Down, Back to the shell
does, and the Welcome window now says so.

### What the terminal stops

In the Terminal, Ctrl-C means "stop what sh is running". sh catches
Ctrl-C, so the programs to stop are sh's: the ones it waits for, and
the ones those started (`time cat`: cat too). Not the ones started in
the background with `&`. `stop_programs` finds them in the process
table (`processes`, step 45): first sh's children that aren't in the
background, then their children, until a pass adds nobody. It kills
each one. sh sees them end, prints `[exited with code 255]`, and shows
its prompt.

If there was nothing to stop, Ctrl-C was typed at sh's prompt. The
terminal drops the line typed so far, and sends sh an empty line, so it
prints a new prompt.

### kill: down the tree

`kill` could only stop the caller's own children (step 45), and spin is
sh's child, not the terminal's. Now `kill` also takes a child's child,
and so on down: proc.s's `proc_descendant` follows a process's parents
up the table until it finds the caller, or a parent that's gone.

```
#   27  kill        a0 = PID (a program the caller started, or one it
#                   started, and so on: 105)
```

A program still can't stop a program it has nothing to do with:
`tests/programs/kill_down` tries a sibling's child and gets -21.

Unix decides by user: a process may signal any process of the same
user. With no users here, it's decided by the family tree.

## Closing

- `exit` in sh: sh ends, `read` on `from_sh` gives 0 (nobody can write
  to it any more), and the terminal closes its window and ends.
- The close button: the terminal stops sh's programs, closes `to_sh`
  (sh reads the end of its input, and exits), and ends.
- desk ends: EVENT_END, the same.

## clear

The kernel's shell has `clear`; sh doesn't. `user/clear.hob` is a program
of one line: `print("\x1b[2J\x1b[H")`. The grid does the rest.

## Tests

- `programs/kill_down`: kill reaches a grandchild (its parent's wait
  gets 255), but not a sibling's child or a PID that isn't there (-21).
- `tests/screen.py`:
  - Programs, Terminal: sh's prompt;
  - `echo`, a line changed with Backspace before Enter;
  - `spin` and Ctrl-C (`[exited with code 255]`), Ctrl-C at the prompt
    with half a line;
  - `escapes`: the console's screen, reverse video included;
  - `ps` in the Terminal: terminal, its sh;
  - maximized: 84 columns, a long `echo` on one line;
  - `exit`: the window goes;
  - another Terminal closed while `spin` runs: no terminal, sh or spin
    left in `ps`.
- Ctrl-C at desk is a key now: desk's tests leave by Shut Down, Back to
  the shell, and check that Ctrl-C doesn't end desk or greeter.

## Exercises

- **Scrollback**: keep the 500 lines that scrolled off the top, and let
  the wheel show them.
- **Colours**: `ESC [ 31 m` is red, `ESC [ 0 m` back to normal. Add the 8
  colours to `attr`, and make `ls` show folders in blue.
- **Ctrl-D**: on the console, Ctrl-D on an empty line is the end of the
  input (`cat` with no file stops). The terminal can't close `to_sh`
  without ending sh. What would sh's programs need to read an "end"
  that isn't the end of the pipe?
- **Raw mode**: give the terminal a way to send each key as it's typed,
  and a sequence a program can print to ask for it. Then make `edit`
  work in a Terminal.

## Next

Copy in one program, paste in another: a clipboard, kept by desk.
