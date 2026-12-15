# Step 156: debugging from the Editor

**Goal:** the Editor debugs the program it edits, as it builds it
(step 114). F9 puts a breakpoint on the cursor's line; Debug (F5)
builds the program with `hobc -g` and runs it to a breakpoint. The
line it stopped at is lit; a panel under the text says where it is,
the locals' values, and what the program wrote last. F6 goes to the
next line, F11 into a function, Shift-F11 out of it, F5 on, Shift-F5
stops it.

```
 ┌ dbg1.hob ──────────────────────────────────────────┐
 │ File  Edit  Build  Debug                           │
 │ import "std";                                      │
 │ fn main(args: []u8) -> i64 {                       │
 │     n: i64 = 5;                                    │
 │     n = n * 2;                       (red: F9)     │  ← a breakpoint
 │     print("ten\n");                  (yellow)      │  ← it's here
 │     return n;                                      │
 ├────────────────────────────────────────────────────┤
 │ Stopped: main, dbg1.hob:5                          │
 │ args = ""   n = 10                                  │
 │ Output:                                            │
 └ Stopped: main, dbg1.hob:5             Ln 5, Col 1 ┘
```

## The same debugger, in a window

`dbg` (step 154) is a program of the shell: it reads a command, lets
the program go, and *waits* until it stops (`debug_wait(pid, -1)`).
The Editor can't wait: desk's messages keep coming (a key, a redraw,
the window moved), and a window that doesn't answer them is frozen.

So `disk/debugger.hob` has two ways to go on:

- `go(how)`: let it go and wait until it stops (dbg's);
- `resume(how)`, then `check(ms)`: let it go, and come back at once;
  `check` says whether it stopped, waiting at most `ms` (0: not at
  all): `GOING_ON` (not yet), why it stopped, or 0 (it ended).

The Editor resumes it, and its loop polls desk's pipe with a 50 ms
timeout while the program runs: each time round, `check(0)`. Its
breakpoints, its temporary ones (a line at a time), the frame check for
a recursive call: all as in dbg, in the same code.

## The breakpoints are the Editor's

The Editor keeps its breakpoints as *lines of the text* (from 0), not
as addresses: the program isn't built yet when F9 is pressed, and it's
built again for each Debug. Each time it goes on, the debugger's
breakpoints are made again from them (`break_line(0, line + 1)`: file 0
is the file being edited, the first one hobc read).

A line with a breakpoint has a red background; the line it stopped at,
a yellow one. Both are drawn under the text, before the selection.

## Its output

The program's output goes into a pipe, as hobc's does when building
(step 114), and the Editor reads it when `poll` says there's some. Its
last line is kept, and shown on the panel's last row ("Output: ten").
Its input is an empty pipe: a program that reads ends its input at
once.

## The panel

While debugging, the place of the errors' list (step 114) is the
panel, three rows:

- where it stopped: `add_place`, as dbg says it ("main, dbg1.hob:4"),
  and why (a breakpoint, a fault);
- the locals there, and their values: `locals(pc)` lists the variables
  whose range holds the `pc`, `value` writes each one as `p` would;
- what it wrote last.

Stopped in another file (a function of std's, with F11), the cursor
stays where it is: the panel still says where.

## Keys and the Debug menu

| | Debug menu | |
|---|---|---|
| F5 | Start or Continue | built with -g, then to a breakpoint; on |
| F6 | Next Line | the next line, over a call |
| F11 | Step In | the next line, into a call |
| Shift-F11 | Step Out | back to the caller |
| Shift-F5 | Stop | the program ends |
| F9 | Breakpoint | on the cursor's line, or not any more |

`gfx.hob` has the keys' codes: F5 is 63, F6 64, F9 67, F11 87 (not 69:
the keyboard's codes skip there, for Num Lock and Scroll Lock).

## The test

`test_editor_debug` in `tests/screen.py` types a short program in the
Editor, saves it as `dbg1.hob`, puts a breakpoint on line 4 (its red
line), and F5: it stops there, the line lit, the panel saying
"Stopped: main, dbg1.hob:4 (a breakpoint)" and `args = ""   n = 5`
(main's parameter is a local too). F6: line 5, `n = 10`, the yellow
line lower. F6: line 6, the panel's "Output: ten".
F5: "The program ended, exit code 10", and the yellow line gone.

## What's next

The debugging group ends here. Next: tools that every program can use,
starting with step 157, Open and Save dialogs, shared.
