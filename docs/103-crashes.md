# Step 103: a program that crashes doesn't take the desktop down

**Goal:** with programs in processes of their own (steps 100 to 102),
desk depends on code it didn't write. That code can crash, hang, or be
killed, and desk must stay up through all three. desk ending must end
its programs too, whatever way it ends.

```
hobby> desk crash hang
```

desk now starts the programs named after it, as well as Processes. The
tests write `crash` and `hang` for this (they're in `tests/screen.py`).
Click Crash's window and it writes to address 8:

```
*** crash (pid 5) killed: store page fault at 0x00000000400015d0, address 0x0000000000000008 ***
```

Its window goes, and desk carries on. Click Hang and it loops forever
without reading again. Type for a while and its title says
**Hang (Not Responding)**. Its close button kills it. Back to the shell,
from the start menu or with Ctrl-C, and `ps` shows nothing of desk's
left.

## Crashing: the end of a pipe

Most of this already worked at step 100, because of how the kernel ends
a process. A crash, a `kill` and a `return` from main
all end in `proc_exit`, which closes every descriptor the process had.
Among those was the write end of its requests pipe, so desk's `poll`
(step 85) wakes up: the read end is readable, and `read` gives 0 bytes,
the end of the file. `read_message` says false, and desk calls
`client_gone`:

- it closes the program's windows (its menu too, if one was open);
- it closes its two pipes;
- it calls `kill` and `wait`: `wait` frees the process's slot and takes
  its exit code, so there's no zombie left in Processes.

desk doesn't need to know how the program ended. The end of its pipe is
the one signal that covers every way of ending.

The shared memory goes too. The program's pages of it went with its
other pages, and `close_window` unshares desk's view, so the region can
be used again (`region_place`, step 100).

## Writing to a program that's gone: SIGPIPE

The other direction was broken. A program has just crashed, and before
desk sees the end of its requests, the mouse moves over its window: desk
writes an event into its events pipe. Nobody reads that pipe now, and
step 37 decided what `write` does then: it ends the writer, with
-ERR_BROKEN_PIPE as its exit code. That's Unix's SIGPIPE, and it's
right for `cat big.txt | head -1`: when `head` stops reading, `cat` has
nothing left to do. A window server is different. If one program
crashes and desk ends with it, every other program goes too.

## And to a program that hangs

The second problem is `hang`. It loops and never reads its events. A
pipe holds 16 KiB, 128 of desk's messages. After 128 keys, desk's
`write` would wait for room that never comes, and desk would hang too:
no pointer, no clock, and no way to close the program that hangs.

## try_write

Both problems need the same thing, a write that never waits and never
ends the writer. That's system call 38, `try_write` (`file_try_write`
in src/file.hob):

```
fn try_write(fd: i64, data: []const u8) -> i64
```

- into a pipe with room for all of `data`: it's written, and the result
  is `data.len`;
- into a pipe without that much room: nothing is written, and the
  result is 0. Never a part, because half a message would put every
  later message out of step;
- into a pipe nobody reads: -ERR_BROKEN_PIPE (-13), and the writer
  carries on;
- anything else (a file, the console): as `write`.

Unix spells this with three things: `O_NONBLOCK` on the descriptor,
SIGPIPE ignored, and `EAGAIN`/`EPIPE` from `write`. A pipe there also
promises that a write of PIPE_BUF bytes (4096 on Linux) or less is never
cut in two. Here a pipe is 16 KiB and a message is 128 bytes, so all or
nothing is simple: compare the room with `n`.

desk's `tell` uses it for every event:

```
done: i64 = try_write(cl.events, (&m as i64 as *u8)[0..MESSAGE]);
if (done == 0) != cl.stuck {        // Stuck, or not any more: its
    cl.stuck = done == 0;           // windows' titles say it.
    ...paint their title bars
}
```

A result of 0 means the program hasn't read its last 128 events: it's
STUCK. desk drops the event, and the program's windows say
"(Not Responding)" after their titles. As soon as an event fits again,
because the program read some, the words go. A program that is just
slow, say the Editor loading a long file, is "not responding" for a
moment and then catches up, minus the events that didn't fit.

A negative result, from a program that has just ended, is ignored too:
desk will see the end of its requests a moment later.

desk still uses `write` for the very first message, EVENT_HELLO, which
goes into a new, empty pipe.

## Not responding: the close button kills

A stuck program can't be asked to close: EVENT_CLOSE wouldn't fit in
its pipe, and it wouldn't read it anyway. So on a stuck program's
window, the close button calls `kill` on its process. Then everything
goes as for a crash: the kernel ends it at its next timer tick, as
for Ctrl-C, its pipes close, desk sees the end, and `client_gone` cleans up.

Other systems do the same, more carefully. They wait a few seconds
without an answer, show a dialog ("wait, or end it?"), and send a
polite request before the kill. Here, a full pipe is the measure, and
the close button decides.

## When desk ends

desk ends one of two ways: Shut Down, Back to the shell (its `main`
returns), or Ctrl-C (the kernel kills it). Either way, `proc_exit`
closes its descriptors, and with them the write ends of its programs'
events pipes. Each program, in `window_next`, reads the end of the
file: EVENT_END, and it returns from its `main`. That's why
window.hob's programs all handle EVENT_END: greeter, the Calculator, the
Editor, Processes, crash and hang.

Nobody waits for them now, because desk was their parent. Step 43
handled that case already: `proc_exit` marks a dying process's children
DETACHED_QUIET, and the scheduler frees each one's slot when it ends,
without printing anything.

Ctrl-C is quicker still. `spawn` puts a program in its parent's group
(step 43), and Ctrl-C stops the whole foreground group (step 37): desk, and
every program it started, at once. A program that hangs, and would
never read EVENT_END, is killed too.

There's one case left: a hanging program when desk returns from
`main`. It never reads the end of its pipe, so it would loop on its own
forever. `kill` (from the shell) or Ctrl-C ends it.

## desk's arguments

`desk greeter calculator` starts those two as well, as Start, Programs
would. It's `split_word` on desk's arguments, `start_program` for each
word. The tests use it for crash and hang, which aren't in the start
menu.

## Tests

- `tests/programs/try_write.hob`: 100 bytes into an empty pipe; 4000 at
  a time until they don't fit (16100 written), then exactly what fits
  (284), then nothing (0); 100 read back, and 101 bytes into 100 bytes'
  room: 0; a file, as `write`; a descriptor that isn't open, -12; a pipe
  nobody reads, -13, and the program is still there to say so.
- `tests/screen.py`: crash and hang compiled in hobby_os (with
  window.hob on the disk); `desk crash hang`; Crash clicked: its window
  gone, the kernel's message, the start menu still opens, its line gone
  from Processes. Hang clicked, then 140 keys: "Hang (Not Responding)",
  the start menu still opens; its close button: its window and its
  process gone. `desk greeter`, Ctrl-C: `ps` shows no desk, greeter or
  processes. Shut Down, Back to the shell: `ps` shows no processes.

## Try it

```
hobby> desk greeter calculator &
hobby> ps
hobby> kill 3
```

In the background, desk has the screen and the keyboard, and the
serial terminal still has the shell. `ps` gives greeter's PID (3 just
after booting, after desk and processes). Kill it, and its window
goes.

### Exercises

- **Patience**: be stuck for 5 seconds before saying "Not Responding".
  desk has a clock (the taskbar's): note when the client got stuck.
- **Ask first**: on a stuck program's close button, open a window of
  desk's own: "Hang isn't responding. End it?" with two buttons.
- **The lost events**: a program that catches up has missed some
  events. Which ones matter? A missed EVENT_SIZE leaves it drawing the
  wrong size. Make desk remember to send the size again once the
  program reads.
- **A crash report**: desk only sees the end of a pipe. `wait` gives
  the exit code: 255 for a crash or a kill. Show a window, "crash
  ended unexpectedly", when a program ends with 255 without desk having
  killed it.

## Next

That's the plan of steps 98 to 103 done. Each program in a window is a
process of its own, desk shows what they draw, and none of them can
take desk down.
