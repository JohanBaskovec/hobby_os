# Step 93: a desktop

**Goal:** windows. Drag them by their title bars, click one to bring it
to the front, close it with its X. A taskbar at the bottom, with a start
button and the time.

```bash
make screen
```

```
hobby> desk
```

A teal desktop, two windows: "Welcome", and "Processes", which shows
what `ps` shows, again every second. The look is the grey, bevelled one
of the desktops of the late 1990s: every edge lit from the top left, the
front window's title a blue gradient, the others grey.

One program, `desk`, draws all of it. Ctrl-C goes back to the shell.

## A list of windows, bottom first

```
struct Window {
    x: i64,                             // the whole window, frame included
    y: i64,
    w: i64,
    h: i64,
    title: []const u8,
    paint: fn(*Window, i64, i64, i64, i64),     // its inside: x, y, w, h
}

windows: [MAX_WINDOWS]Window;           // bottom first: the last is in front
```

The order of the array IS the order on the screen, the Z-ORDER: window
0 at the bottom, the last one in front. Three questions are answered
with it:

- **What's at this point?** Look from the front: the last window that
  holds the point (`window_at`).
- **Bring a window to the front**: take it out, slide the ones above it
  down, put it last (`raise`).
- **Draw**: from the first to the last, each over the ones before.

Each window draws its own inside: `paint` is a function, given the
rectangle to fill. The frame and the title are the desktop's; what's in
between belongs to the window. That's the line that, later, will be
between the desktop and other programs.

## Drawing a part of the screen

Windows overlap. When one moves, what it covered must reappear: a part
of the desktop, of the window under it, of the one under that. Which
parts of which windows? A window system can compute it exactly, as a
list of rectangles, visible pieces. We do something simpler that's
always right: to draw a rectangle of the screen again, draw EVERYTHING
in it, from the bottom up.

```
fn paint(x: i64, y: i64, w: i64, h: i64) {
    gfx_pointer_hide();
    gfx_clip(x, y, w, h);
    gfx_rect(x, y, w, h, DESKTOP);
    for i: i64 in 0..count {
        win: *Window = &windows[i];
        if overlaps(win.x, win.y, win.w, win.h, x, y, w, h) {
            draw_window(win, i == count - 1);
        }
    }
    if y + h > screen_height - TASKBAR_H {
        draw_taskbar();
    }
    gfx_unclip();
    gfx_damage(x, y, w, h);
}
```

The desktop, each window that touches the rectangle, the taskbar: what's
covered is drawn and then drawn over. This is the PAINTER'S ALGORITHM,
as a painter does a landscape: the sky first, the hills over it, the
tree last.

It only works if nothing spills out of the rectangle: a window half in
it must draw only its half. That's a CLIP, new in gfx.hob: after
`gfx_clip(x, y, w, h)`, every `gfx_rect` and every font keeps inside it.
`gfx_rect` already cut at the screen's edges (step 33); now it cuts at
the clip's. And a window's inside gets a clip inside the clip,
`gfx_push_clip`: a long line of text in a window stops at its edge,
wherever the window is.

Drawing what's covered is wasted work, but less than it seems: a pixel
outside the clip costs nothing, and the covered parts are drawn once
each. Moving the Processes window (360 x 300) means drawing two such
rectangles, where it was and where it is: 3 to 5 milliseconds a frame,
in QEMU. The whole window moves with the pointer, its text and all.

## Dragging

The left button goes down on a title bar:

```
dragging = true;
drag_dx = mouse_x - w.x;        // where it was taken, from its corner
drag_dy = mouse_y - w.y;
```

Then each frame where the pointer moved, the window goes to the pointer
less that offset: the point you took stays under the pointer. The old
place and the new are painted. The title can't leave the screen, or go
under the taskbar: a window you can't take by its title is lost.

A click anywhere in a window raises it first: the window you work with
is in front. And the one that was in front loses its blue title: both
are painted again.

## A button that can change its mind

The X closes the window when the button goes UP on it, not down. Press
it, and it draws pressed in; slide off before letting go, and nothing
happens. Every desktop's buttons do this: a click you started by
mistake can be taken back. So `press` notes `closing`, and `release`
checks where the pointer is.

## The look

Grey `0xc0c0c0`, and two 1-pixel edges in four shades, to look raised:

| | outer edge | inner edge |
|---|---|---|
| top and left | light grey (a button's: white) | white (light grey) |
| bottom and right | black | grey |

`raised` draws that frame; pressed in, the same with the shades swapped.
A window's frame is 2 of them and 2 pixels of face; its title bar a
gradient, a column at a time, each of red, green and blue mixed on its
own from left to right (`mix`).

The start button has a mark of our own: an orange square with an "h". Its
menu is step 95; for now it only presses in and out.

## The time

The taskbar has a clock, and so needs the time of day: `uptime` counts
from the boot. QEMU's board has a real-time clock, Google's "goldfish"
RTC at `0x101000`: nanoseconds since 1970, in two 32-bit registers. Read
the low half first: it holds the high half of that same moment, so the
two can't straddle a carry. System call 34, `clock`, divides it into
seconds. The kernel maps that page read only.

Seconds since 1970 to a date is `calendar.hob`, a library with its own
tests (`hobc -t`, step 71). The hard part is the calendar: months of 28
to 31 days, a leap year every 4 years, but not every 100, but every 400.
`date_of` counts from March 1st of the year 0, which puts the leap day
at the end of the year, where it's easy, and in eras of 400 years, which
all have exactly 146,097 days. (It's Howard Hinnant's algorithm, used in
C++'s `<chrono>`.)

And a new command:

```
hobby> date
Sun 2026-12-13 10:42:07 UTC
```

UTC: hobby_os knows no time zones.

## One program, for now

`desk` is the window system and every window's program at once: the
windows' insides are functions of desk. That's how this series starts,
because it's the simplest: no messages between programs, no shared
memory, one loop. Its limits are clear too: a calculator is a part of
desk, and a calculator that crashes takes the desktop with it. A real
window system gives each application its own process and its own
memory, and sends it its events. That comes after the desktop works.

## Tests

`tests/screen.py` runs `date` and compares with the host's clock (QEMU's
can lag a second or two). Then `desk`: the desktop's colour, the taskbar,
both windows' titles written in their colours, pixel for pixel, with the
.font files (step 92), the front one's blue; the windows' insides; `desk`
in the processes; the clock's hours and minutes; a click that raises
Welcome; a drag by its title, 100 to the right and 300 down, its text
moved with it; Processes' X closing it; a drag by a window's inside,
which doesn't move it; the start button pressed; Ctrl-C.

`programs/font` (step 92) draws in a clip, and fills a clip inside it.
`calendar.hob`'s tests run with `words`' and `order`'s: the first second,
a day in 2026, leap days (2000 is one, 2100 isn't), the last second of a
year, and the second before 1970.

## Try it

```bash
make screen
```

```
hobby> date
hobby> desk
```

Drag the windows over each other. Watch Processes: its memory changes
while you drag.

### Exercises

- **The visible pieces**: compute, for a rectangle to paint, which
  windows can be skipped: those entirely hidden by a window above them
  that covers the whole rectangle. How much faster is a drag over a big
  window?
- **Outline dragging**: the 1990s' desktops could move only a dotted
  outline, and the window once you let go: computers were slow. Draw the
  outline with XOR (`*p ^= 0xffffff`, twice puts it back).
- **Time zones**: `date +2` for two hours east. Why is a real time zone
  much more than a number of hours?
- **A third window**: add a "Clock" window with a big clock. Its `paint`
  is all it needs.

## Next

Windows that move. Next, windows that change: minimized to the taskbar,
maximized to the whole screen, resized by their edges.
