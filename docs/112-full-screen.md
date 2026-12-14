# Step 112: full-screen programs in the Terminal

**Goal:** `edit`, the editor of step 9, runs at the console: it draws the
whole screen with escape sequences, and reads each key as it's typed. In
a Terminal window (step 105), it didn't work at all. Now it does, and
so does any program written like it.

Three things stood in its way:

| | the console | the Terminal, until now |
|---|---|---|
| where `getc` reads | the keyboard | the keyboard too: not the Terminal's pipe |
| when keys come | at once | a line at a time, after Enter |
| the arrows | `ESC [ A`... | not sent at all |

## getc reads the standard input

`getc` and `getc_timeout` (system calls 2 and 8) are older than the
standard input (step 35). They always read the console's keyboard,
whatever fd 0 is. A program in a Terminal window, whose fd 0 is the
Terminal's pipe, waited for keys that never came: they went to desk.

Now, in `syscall.s`, both first call `file_getc` (file.hob):

```
fn file_getc(t: *Files, fds: i64, ms: i64) -> i64 {
    f: ?*File = file_get(fds, STDIN);
    ...
    if f.kind == KIND_CONSOLE {
        return -3;                  // the console: as before
    }
    if ms >= 0 {                    // getc_timeout: wait that long
        ready = file_poll(t, fds, &which, 1, ms);
        ...                         // -2: none in time
    }
    file_read(t, fds, STDIN, &byte, 1)  // one byte; -1 at the end
}
```

If fd 0 is the console, it says so (-3), and `sys_getc` does what it
always did: wait for a key, if the program is in the foreground. Else it
reads a byte of whatever fd 0 is: a pipe, a file (`upper < notes.txt`),
a socket (a program run through `remote`, step 46). At the input's end:
-1, as for Ctrl-C at the console: the program stops reading.

`poll` and `read` (steps 85 and 35) already know every kind of
descriptor; `file_getc` only puts them together.

## Keys at once

The Terminal shows what's typed itself, and sends the line on Enter:
sh's input is a pipe, and there's nobody else to do it. A full-screen
program needs the opposite: each key sent as it's typed, and nothing
shown (it draws what it wants).

Only the program knows which it wants. It tells the Terminal through the
only channel it has: what it writes. Terminals have a family of private
modes for this, `ESC [ ? n h` (on) and `ESC [ ? n l` (off); xterm has
hundreds. Ours has two:

| | h | l |
|---|---|---|
| `ESC [ ? 60` | keys at once | lines (the start) |
| `ESC [ ? 25` | the cursor shown (the start) | hidden |

(25 is everyone's. 60 is ours: no number means "raw keys" elsewhere,
where the terminal driver of the kernel decides it, not the terminal.)

std.hob writes it, only where it means something:

```
fn keys_at_once(on: bool) {
    if !is_terminal(STDOUT) {       // the console: nothing to say
        return;
    }
    ...  print("\x1b[?60h")  or  print("\x1b[?60l")
}
```

`edit` calls `keys_at_once(true)` first, and `false` before it ends.

In the Terminal, `put` notes the `?` (`private`), and `sequence` turns
modes on and off. With `at_once`, `key` sends each key with `send_key`:

- a character as it is: Enter `\r`, Backspace 127, Esc 27;
- Ctrl and a letter as its control character: Ctrl-S is 19, Ctrl-Q 17
  (the letter's place in the alphabet);
- the special keys as the console sends them: Up `ESC [ A`, Home
  `ESC [ H`, Delete `ESC [ 3 ~`, Page Up `ESC [ 5 ~`...

Ctrl-C, Ctrl-Shift-C and Ctrl-V do what they always do: stop the program,
copy, paste (a paste sends its characters the same way).

### The window's size

`edit` asks how big the screen is: it moves the cursor to row 999,
column 999, then writes `ESC [ 6 n`, "where is the cursor?". The
Terminal had answered that since step 105, by writing `ESC [ 24 ; 80 R`
into sh's input, as if typed. Now `edit`'s `getc_timeout` reads it there:
a bigger window, a bigger editor.

### Back to lines

A program that's killed, or crashes, doesn't say `ESC [ ? 60 l`. The
Terminal would stay in keys mode, and sh would get no lines. So sh says
it, before each prompt:

```
if terminal {
    print("\x1b[?60l\x1b[?25h");
}
```

The Terminal is back to lines, with its cursor shown, whenever sh waits
for a command.

Only a real change of mode drops the line being typed. sh says "lines"
before every prompt, when the Terminal is in lines already, and keys
typed before the prompt shows (`exit`, typed quickly after a command)
belong to the next line: they must stay. (The first version dropped
them: `tests/screen.py` caught it, as `xit`.)

## Tests

- `tests/shell.py`: `echo hi there | upper`: upper's `getc` reads the
  pipe, `HI THERE`, then its end: exit code 1.
- `tests/screen.py`, `test_full_screen`: in a Terminal, `edit t.txt`: its
  status bar on row 23 (the size was asked and answered), `Ctrl-S: save`
  on row 24. `ab`, Left, `X`, End, Enter, `second`, Up, End, `!`: the
  lines `aXb!` and `second`, nothing typed shown twice. Ctrl-S, Ctrl-Q:
  sh's prompt. `cat t.txt` shows what was saved, and lines work again.

## Exercises

- **Ctrl-D**: at the console, Ctrl-D on an empty line ends a program's
  input (step 85). In a Terminal, the pipe ends only when the Terminal
  closes it, and then sh's ends too. Give each program sh starts a pipe
  of its own for its input, which sh feeds from the Terminal's, and
  closes on Ctrl-D.
- **guess in a window**: `disk/guess.hob` uses getc too. Run it in a
  Terminal: it works in lines. Make it ask for keys at once.
- **The alternate screen**: `ESC [ ? 1049 h` keeps the grid aside, and
  `l` puts it back: after `edit`, the commands before it are still there.
