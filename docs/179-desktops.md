# Step 179: several desktops

With a Terminal, the Editor, Files and a Page Viewer open, the screen is
full. Several desktops share it out: the Editor and a Terminal on one,
the Page Viewer on another, Chat on a third. One is shown at a time.

```
 [h Start][Editor][Terminal]                  1 [2] 3  4  [ 6 ][ 10:41 ]
                                              └─ the pager ─┘
```

## Which desktop a window is on

`Window` gets a field, `space`: 0 to 3. A window is on the desktop shown
when it opened (`open_window` sets it from the global `space`). The
desktop's colour was already called `desktop`; `space` is the number.

Most of desk already asked one question before drawing a window, or
letting a click land on it: is it minimized? Now it asks `shown(w)`:

```
fn shown(w: *Window) -> bool {
    return !w.minimized && w.space == space;
}
```

`window_at` (what's under the pointer), `active` (the one with the blue
title: the front-most shown), `paint` (what's drawn) and the places that
redraw a window when its program draws all use it. So a window on
another desktop is like a minimized one: not drawn, not clicked, its
program still running, its pixels still kept.

The taskbar has buttons for the shown desktop's windows only:
`task_button` counts the windows on that desktop opened before this one,
and shares the room among them.

## Going there

- **Ctrl-Alt-Right** and **Ctrl-Alt-Left**: the next desktop, the one
  before (after 4, 1 again).
- **Ctrl-Alt-Shift-Right**, **-Left**: the same, and the window in front
  comes along, in front there too.
- **The pager**, on the taskbar left of the clock: 1 to 4, the desktop
  shown sunk in and white, those with windows in black, empty ones grey.
  A click goes there.
- **Alt-Tab** lists every window, wherever it is. Choosing one on
  another desktop goes there.
- **Start, Programs**, or an icon, for a program whose window is on
  another desktop: the window comes here.

`go_space` is all it takes: the new number, the window taken along if
asked, and the whole screen painted again.

## The test

`screen.py`'s desktops test opens the Clock; Ctrl-Alt-Right shows the
second desktop, the pager's 2 lit, without the Clock or its taskbar
button; the Calendar opens there. Ctrl-Alt-Left: the Clock, not the
Calendar. Ctrl-Alt-Shift-Right takes the Clock to the second, in front;
the first is empty. The pager's 4 is empty too; Alt-Tab picks a window
on the second, and the second is shown.

## What's next

Step 180: themes.
