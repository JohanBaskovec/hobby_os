# Step 109: desk, more patient with programs that hang

**Goal:** step 103 made desk survive programs that go wrong. It was
quick to judge, though, and it gave no explanation. A program was "Not
Responding" as soon as its events pipe was full, and its close button
killed it at once. A crash closed its windows without a word. And a size
that a busy program missed was lost for good.

This step fixes four things:

| | until now | now |
|---|---|---|
| Not Responding | its pipe is full (128 events) | no answer for 5 seconds |
| its close button | kills it | asks: **End It** or **Wait** |
| a crash | its windows go, nothing said | a notice: **crash ended unexpectedly**, its exit code |
| a size missed | lost: the window stays grey around | sent again |

## Are you there? Pings

A full pipe says a program isn't reading *now*, after 128 events. It
says nothing about a program that hangs while nobody types at it. And a
person who types fast can fill the pipe of a program that's only busy
for a second.

What desk wants to know is whether the program **reads its events**. So
desk asks, once a second, by sending each program an event:

```
const EVENT_PING: i64 = 10;             // are you there? a number
const REQUEST_PONG: i64 = 9;            // here: EVENT_PING's number back
```

The program doesn't answer it itself: window.hob does, in
`window_next`, the function every program reads its events with. It
sends `REQUEST_PONG` and gives the program `EVENT_NONE`, the event for
"the time ran out". A program that reads its events answers, whatever it
does between reads. One stuck in a loop, or waiting for something else,
doesn't.

desk notes when each program last answered (`answered`). In `ping_all`,
each second:

```
late: bool = uptime() - cl.answered > LATE_MS;      // 5000
if late && !cl.stuck {
    cl.stuck = true;
    retitle_client(c);              // " (Not Responding)"
}
```

A `REQUEST_PONG` sets `answered`, and if the program was stuck, it isn't
any more: its titles are drawn again without the words. The pings cost
little: one message a second to each program, `try_write`, never
waiting (step 103).

5 seconds is a choice. Shorter, and a program that loads a big file is
called Not Responding while it works. Longer, and someone stares at a
window that does nothing, with no word from desk.

## End it?

Closing a window whose program doesn't respond used to kill it. But it
may only be slow: a file being written, a long sort. So desk asks, in a
dialog of its own:

```
┌ Not Responding ─────────────────────────────┐
│ (!)  Hang is not responding.                 │
│      End it now? What it hasn't saved is lost.│
│                          [ End It ] [ Wait ] │
└──────────────────────────────────────────────┘
```

The dialog is one of desk's own windows, like About (step 95), with
widgets.hob's buttons (step 101), drawn by `paint_end_it`.

- **End It**: desk notes `ended_by_us` and kills the program. Its
  requests pipe ends, and `client_gone` closes its windows.
- **Wait** closes the dialog. If the program answers a ping while the
  dialog is open, it closes by itself: there's no question any more.

## A notice when a program crashes

`client_gone` ran when a program's requests pipe ended. It closed the
program's windows, `wait`ed for it, and threw the exit code away. Now it
looks at the code:

- 0: the program ended as it meant to (File, Exit). Nothing to say.
- not 0, and desk didn't kill it: it crashed (255: the code the kernel
  gives a program it throws away), or gave up with an error. desk says
  so.

```
┌ Program Ended ──────────────────────────────┐
│ (x)  crash ended unexpectedly.               │
│      Its exit code: 255 (it crashed, or was  │
│      killed)                         [ OK ]  │
└──────────────────────────────────────────────┘
```

The name is the first word of the command desk started it with (step
107 keeps it). The kernel already says more on the serial port (`***
crash (pid 9) killed: store page fault at ...`), but someone at the
desktop doesn't see the serial port.

## A size sent again

`tell` sends events with `try_write`. Into a full pipe, the event is
lost. For a key, that's bad luck. For `EVENT_SIZE` it's worse: the
program goes on drawing its old size, and desk shows grey around it,
forever.

desk remembers what it last told (`told_w`, `told_h`), and `tell_size`
sends a size only if it's new. Now, if `EVENT_SIZE` doesn't go in, `tell`
forgets it told: `told_w = 0`. Each second, `ping_all` calls `tell_size`
for each program's windows. A size that didn't go in is sent again, and
once the program reads its pipe again, it goes in.

## Tests

`tests/screen.py`, `test_crashes`, with a third program, `slow`, which
sleeps 8 seconds when it's clicked:

- `crash`, clicked: its window goes, and desk's notice says `crash ended
  unexpectedly.`, `Its exit code: 255`. OK closes it.
- `hang`, clicked: it loops. Its title says `(Not Responding)` only after
  a while (the test waits up to 80 times 2 seconds; it comes in about 5).
- Its close button: the dialog, `Hang is not responding.`. Wait: the
  dialog goes, the program stays. Again, End It: the window goes, with no
  notice.
- `slow`, clicked: it sleeps. 140 keys fill its pipe, then it's
  maximized: the size doesn't go in. When it wakes up, the size comes
  again, and it draws the whole screen.

## Exercises

- **A busy pointer**: from 1 second without an answer, show an hourglass
  over the program's windows (gfx_set_pointer has room for one more
  shape).
- **Ping only the quiet ones**: a program that sent a request in the
  last second is there. Skip its ping.
- **Restart**: give the notice a Restart button: `start_program` with the
  same command.

## The end of a group

Steps 104 to 109 made the desktop one to live in:

- room for 32 processes;
- a terminal, with the shell in a window;
- a clipboard between programs;
- a file browser that opens what it lists;
- the two games of the early steps in windows;
- a desk that's patient with programs that hang, and says what happened
  to one that crashes.
