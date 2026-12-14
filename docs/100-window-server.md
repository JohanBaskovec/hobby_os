# Step 100: windows for other programs: desk as a window server

**Goal:** a program that isn't desk opens a window on desk's screen. It's
a process of its own: it draws its window's inside, desk draws the
frame, and they talk through two pipes.

```
hobby> desk
```

Start, Programs, Greeter: a window that says "Hello from another
process!". In Processes, it has a line of its own: `greeter`. Click in it,
type, maximize it, resize it: it draws each time. Its close button ends
it.

Until now everything on desk's screen was desk: the Calculator and the
Editor are functions in desk.hob. If one of them crashes, desk crashes.
If one is slow, desk is slow. And a program can't add a window to the
desktop without being compiled into desk. A WINDOW SERVER fixes that: one
program has the screen and draws what's common (frames, the taskbar,
menus), and every other program is a CLIENT, which asks it for windows.
That's how the X Window System works (1984), and in another way how
Windows and macOS do.

## What a program needs, and what desk needs

A program in a window has to:

- open a window, and close it;
- draw its inside;
- hear what happens in it: a click, the pointer moving with the button
  held, a key, a new size, its close button.

And desk has to show it, without waiting for it, without being able to
be broken by it.

Two kinds of traffic, then. Small things, a few numbers each: "a click at
(40, 12)", "a window of 320 x 180, called Greeter". Pipes carry those
(step 37). And pixels: a maximized window is 1016 x 711, 2.8 MiB. Too much
to send through a 16 KiB pipe every time a letter is typed. Those live in
memory the program shares with desk (step 98): the program draws there,
desk reads there. Nothing is copied but the part that changed, once,
from the shared memory to the screen.

## Two pipes

desk starts the program with two pipes (`start_program`):

```
               events: a click, a key, a size
   desk  ------------------------------------>  greeter's input (0)
         <------------------------------------  greeter's output (1)
               requests: a window, show this, a title
```

```
pipe(&events);
pipe(&requests);
...
pid: i64 = spawn(command, events[0], requests[1]);
_ = close(events[0]);               // Those ends are the program's.
_ = close(requests[1]);
```

`spawn` gives the program those two descriptors as its 0 and 1, and its
2 is desk's (the console, behind desk's screen: errors still go
somewhere). It gets no other descriptor of desk's (file.hob's
`file_spawn_fds` starts from nothing): important, as we'll see in step
103, where a program's end must close its pipes.

desk keeps the two other ends: two descriptors a program. That's why step
99 went from 8 descriptors to 16: desk has 3 of its own, and up to 6
programs (8 process slots, less the shell and desk), 15 in all.

## Messages

Everything that goes through the pipes is a MESSAGE, always 128 bytes
(disk/window.hob, which desk imports too):

```
struct Message {
    kind: i64,                          // EVENT_... or REQUEST_...
    window: i64,                        // which window: the program's
    args: [8]i64,                       // number for it, 0 for the first
    text: [TEXT]u8,                     // a title: zeros after it
}
```

All the same size: the reader never has to find where one ends. A pipe
gives what it has, maybe half a message if the writer is in the middle
of writing one, so `read_message` reads until it has 128 bytes:

```
fn read_message(fd: i64, m: *Message) -> bool {
    bytes: []u8 = (m as i64 as *u8)[0..MESSAGE];
    got: i64 = 0;
    while got < MESSAGE {
        n: i64 = read(fd, bytes[got..MESSAGE]);
        if n <= 0 {
            return false;
        }
        got += n;
    }
    return true;
}
```

`(m as i64 as *u8)` reads the structure as the bytes it is in memory:
both sides are the same program language on the same machine, so the
bytes mean the same thing on both. (Between two machines, the X protocol
had to say which byte of a number comes first: the client says, in its
first message.)

The events, desk to program:

| kind | means | args |
|---|---|---|
| EVENT_HELLO | the first: who we are | biggest inside w, h; first key; "desk" |
| EVENT_SIZE | the window's inside is this big: draw it | w, h |
| EVENT_PRESS, MOVE, RELEASE | the left button, in the inside | x, y |
| EVENT_KEY | a key, the window being in front | its code, its character |
| EVENT_CLOSE | its close button was clicked | |

The requests, program to desk:

| kind | means | args |
|---|---|---|
| REQUEST_OPEN | a window | x, y, inside w, h, memory size, resizable; title |
| REQUEST_SMALLEST | it can't be made smaller than | w, h |
| REQUEST_SHOW | this part of it changed | x, y, w, h; the pixels' w, h |
| REQUEST_TITLE | a new title | title |
| REQUEST_CLOSE | close it | |

The program numbers its windows itself, 0, 1, 2...: desk finds a window
by its program and that number (`client_window`).

## Hello: are we desk's?

A program started from the shell has the console as its input, not
desk. It must not wait for desk's messages, which will never come. So desk
writes the first message, EVENT_HELLO, BEFORE it starts the program:
it's in the pipe when the program starts. `window_start` looks without
waiting:

```
fn window_start() -> bool {
    fds: [1]i64;
    fds[0] = STDIN;
    if poll(fds[0..1], 0) != 1 {        // desk wrote it before we started
        return false;
    }
    m: Message;
    if !read_message(STDIN, &m) || m.kind != EVENT_HELLO || m.args[3] != WINDOW_MAGIC {
        return false;
    }
    ...
```

Nothing there: not desk's.

```
hobby> greeter
greeter: start it from desk (Start, Programs, Greeter)
```

## The pixels: memory shared with desk

The hello says which KEYS the program uses (step 98): desk gives each
program it starts 4, `KEYS + started * WINS`, and `started` counts
every program it ever started, so no two get the same. Window 0's memory
is the first key, window 1's the second...

`window_open` shares the memory first, then asks for the window:

```
size: i64 = w * h * 4;
if resizable {
    size = _win_max_w * _win_max_h * 4;
}
memory: []u8, err: i64 = std.share(_win_key + id, size);
```

A window that can change size gets the biggest inside desk can show, from
the hello: a maximized window's, 1016 x 711, 2.8 MiB. That way its memory
never has to change: at any size, its pixels are there, row after row of
its width at the time. (It costs memory: 2.8 MiB a window. The exercises
have a better way.)

(`std.share`: desk.hob has a `share` of its own, which shares the
Calculator's room between its buttons. A plain `share` in window.hob
would mean desk's, or std's: which? Hob asks, step 76, and `std.share`
says.)

desk, receiving REQUEST_OPEN, shares the same key: the same pages, in its
own memory. It makes the window and tells the program its size:

```
fn open_client_window(c: i64, m: *Message) {
    ...
    memory: []u8, err: i64 = std.share(clients[c].key + m.window, max_w * max_h * 4);
    ...
    open_window(-1, x, y, iw + 2 * EDGE, ih + 2 * EDGE + TITLE_H + 1, keep_title(c, m),
        paint_client, client_event);
    ...
    tell_size(w);
}
```

The window is one of desk's windows like the others, with
`paint_client` to draw its inside and `client_event` for what happens
there. Everything else, dragging it, raising it, minimizing it, the
taskbar, works as it did, without the program knowing.

What if the program asked for less memory than the window needs, or none
at all? desk would read past the end of the pages it was given: a page
fault in desk. So the kernel's `share` now refuses to give more of a
region than it has:

```
    if (size + PAGE - 1) / PAGE > region.pages {    // More than it has:
        return -ERR_NO_MEMORY;          // the caller would read past its
    }                                   // end (step 100).
```

desk asks for what the window needs; if the program made less, desk gets
an error, and there's no window. A program can't break desk that way.

## Drawing

The program draws when it's told its size, all of it:

```
m: Message = window_next();
if m.kind == EVENT_SIZE {
    draw();
    window_show(win, 0, 0, win.w, win.h);
}
```

`window_next` noted the size in `win.w` and `win.h` before returning.
`draw` starts with `window_draw_on(win)`: gfx.hob's surface (step 99)
becomes the window's pixels, `win.w` x `win.h`, and from there on
`gfx_clear`, `gfx_rect`, fonts, all draw in the window. `window_show`
tells desk which part changed, and the size of the pixels: desk must
know how wide a row is to read them.

desk checks that size (no bigger than the memory: `w.max_w`, `w.max_h`),
keeps it, and draws that part of the screen again. `paint_client` copies
the pixels with gfx_copy, a new function of gfx.hob:

```
fn paint_client(w: *Window, x: i64, y: i64, width: i64, height: i64) {
    pw: i64 = min(w.pw, width);
    ph: i64 = min(w.ph, height);
    gfx_copy(x, y, pw, ph, w.pixels, w.pw);
    gfx_rect(x + pw, y, width - pw, height, FACE);
    gfx_rect(x, y + ph, pw, height - ph, FACE);
}
```

`gfx_copy` copies rows, cut by the clip: if another window covers half of
this one, only the half that shows is copied. When the window was just
made bigger and the program hasn't drawn its new size yet, its pixels
don't fill it: the rest is grey until it has. desk never waits for a
program.

Something to see: desk reads the pixels while the program may be
drawing them. A copy in the middle of a drawing shows half of it, for a
frame: TEARING. Real window servers avoid it with two buffers, one shown
and one drawn on. (An exercise.)

## Sizes

When the user resizes or maximizes a window, desk tells its program
(`tell_size`, called by `moved` and `maximize`):

```
fn tell_size(w: *Window) {
    ...
    _: i64, _: i64, iw: i64, ih: i64 = inner(w);
    iw = clamp(iw, 1, w.max_w);
    ih = clamp(ih, 1, w.max_h);
    if iw != w.told_w || ih != w.told_h {
        w.told_w = iw;
        w.told_h = ih;
        tell(w, EVENT_SIZE, iw, ih);
    }
}
```

Once a frame at most, while a corner is dragged: desk only moves windows
once a frame. A window made bigger than its memory (wider than the
screen) is told the biggest it can be, and grey shows around.

A window that can't change size (`resizable` false: its memory is its
size) has no edges to drag and no maximize: `w.fixed`.

## Waiting for two things at once

desk used to sleep between frames. Now requests can come in at any time,
from up to six programs, and the mouse must still be read 50 times a
second. `poll` (step 85) waits for both: for the programs' pipes, until
the next frame at most.

```
while true {
    frame();
    next += FRAME_MS;
    if next <= uptime() {           // Late: no catching up.
        next = uptime();
    }
    while uptime() < next {         // Until the next frame: the
        wait_requests(next - uptime());     // programs' requests
    }
}
```

`wait_requests` polls the request pipes, and does each one that has
something:

```
ready: i64 = poll(fds[0..n], ms);
...
for i: i64 in 0..n {
    if ready & (1 << i) != 0 {
        request(which[i]);
    }
}
```

A program that ends closes its output: desk reads nothing, the end
(`read_message` is false), and `client_gone` closes its windows, its
pipes, and waits for it, so it doesn't stay a zombie. Step 103 makes
sure that a program that crashes ends the same way.

The events go the other way with `write_message`. A program that never
reads them fills its pipe, 128 events, and then desk's `write` waits:
desk stops. That's one of the things step 103 looks at.

## Closing

The close button of a program's window doesn't close it: desk sends
EVENT_CLOSE and the program decides (an editor would ask about unsaved
text). greeter closes its window (REQUEST_CLOSE) and ends:

```
} else if m.kind == EVENT_CLOSE {
    window_close(win);
    return 0;
}
```

desk's `close_window` unshares the window's memory; the program's
`window_close` does too, and the last of the two frees it (step 98).

desk unshares and shares memory each time a window opens and closes, all
day. Step 98 put each region after the last one, in a process's room
for shared memory, so the room filled up for good: 430 MiB of room, 2.8
MiB a window, 150 windows. The kernel now looks for the first room big
enough, between the regions a process has (`region_place`): the room of
an unshared region is used again.

## Tests

- `tests/screen.py`: Start, Programs, Greeter: its window, its text drawn
  by greeter, its line in Processes; a click (its mark, and the title
  greeter sends), keys typed; maximized (it draws 1016 x 711) and back;
  resized by a corner (515 x 308); closed: the window and the process
  gone. From the shell, greeter says it needs desk;
- `programs/messages`: window.hob's messages through a pipe: 128 bytes,
  three in a row, one written in two parts read whole, a title cut to
  fit, the end; `window_start` without desk;
- `programs/share`: a region unshared, its room used again; asking for
  more than a region has is refused.

## Try it

Write a program of your own: a window with a coloured square that
follows the pointer while the button is held (EVENT_PRESS, EVENT_MOVE,
EVENT_RELEASE). Add it to desk's Programs menu: an `add` line in
`make_menus`, an action that calls `start_program` with its name.

### Exercises

- **Memory**: a resizable window takes 2.8 MiB, even when it's small.
  Instead, share only what its size needs, and when it grows, a new key
  with more: the program draws in the new memory, then says so in its
  REQUEST_SHOW; desk shares the new key and unshares the old.
- **Two buffers**: no tearing. Each window gets two halves; the program
  draws in the one desk doesn't show, then says "show the other" (a new
  request). desk flips at its next frame.
- **Damage**: greeter draws everything for every key. Draw only the line
  that changed, and show only that part.
- **Run**: the Programs menu knows one program in a window, greeter. Add
  a "Run..." item that asks for a program's name and starts it in a
  window.

## Next

The Calculator, a program of its own: the first of desk's windows to
leave desk.
