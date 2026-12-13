# Step 94: windows that change

**Goal:** what every window can do, whatever's inside it:

| | how |
|---|---|
| minimize | its first button: it leaves the screen, its taskbar button stays |
| bring back | its taskbar button (clicked again, it minimizes it) |
| maximize | its second button, or a double click on its title: the whole screen above the taskbar |
| restore | the same again: back where it was |
| resize | drag an edge or a corner: the pointer becomes a double arrow there |
| close | its X (step 93) |

```bash
make screen
```

```
hobby> desk
```

## Three states, and where a window was

```
struct Window {
    ...
    id: i64,                            // the order windows opened in
    minimized: bool,                    // only its taskbar button shows
    maximized: bool,                    // it fills the screen...
    normal: GfxRect,                    // ...and this is where it was
}
```

Minimizing doesn't touch the window's place or size: it's only not drawn,
and `window_at` doesn't find it, so clicks go through to what's under
it. `paint` skips it. Bringing it back is clearing the flag, and drawing
it.

Maximizing changes the window's rectangle, to the screen less the
taskbar, but first keeps the old one in `normal`. Restoring puts it
back. A maximized window can't be dragged or resized: it's where it
belongs. That's what a desktop's users expect, and it saves a question
(what does dragging a maximized window mean?).

The two can go together: a maximized window that's minimized comes back
maximized.

## In front, and active

Step 93 had one idea: the window in front, the last of the list, has the
blue title. With minimized windows there are two: the last of the list
may be minimized. The ACTIVE window is the front-most that isn't:

```
fn active() -> i64 {
    i: i64 = count - 1;
    while i >= 0 && windows[i].minimized {
        i -= 1;
    }
    return i;
}
```

It has the blue title, and its taskbar button is pressed in. Minimize it
and the next one down becomes active: both are drawn again, the window
that left and the one whose title turned blue.

## The taskbar's buttons

One per window, minimized or not: the taskbar is how you find them all.
They're in the order the windows OPENED, not the order on the screen:
each window gets an `id`, from a counter, and a button's place is how
many windows have a smaller one. Otherwise clicking a window would make
the buttons jump around, under the pointer.

Clicking a button:

- if its window is the active one: minimize it;
- otherwise: bring it back (if it was minimized) and to the front.

So the same button, clicked twice, hides and shows a window. They share
the room left between the start button and the clock, at most 160
pixels each; a title too long is cut at its button's edge, with a clip
(`gfx_push_clip`, step 93). Titles in windows are cut the same way,
before the buttons.

## Buttons on the title

Three, from the right: close, then maximize 2 pixels apart, then
minimize against it. Each is drawn as a raised button with a picture,
black lines in `gfx_rect`s: an X, a window (a frame with a thick top),
two small windows for "restore" once maximized, a bar at the bottom for
minimize. Pressed, the button sinks and its picture moves a pixel down
and right: that pixel is most of what makes a button look pushed.

As the X in step 93, they act when the button goes UP on them. One
variable, `pressed`, says which is down; `release` decides.

## Double click

There's no double-click event: the mouse sends presses. A double click is
two presses on the title less than 400 milliseconds apart:

```
now: i64 = uptime();
if now - last_click < DOUBLE_CLICK_MS {
    last_click = -10000;        // a third click starts again
    maximize(count - 1);
}
```

400 ms is a choice: too short and slow hands can't double-click, too
long and two separate clicks become one double click. Desktops let you
set it.

## Resizing

The frame is 4 pixels (`EDGE`). A press there takes the edge:

```
fn edges_at(w: *Window, x: i64, y: i64) -> i64
```

says which: `LEFT`, `RIGHT`, `TOP`, `BOTTOM`, bits that can go together
at a corner. Four pixels make a corner hard to hit, so a corner reaches
16 pixels (`CORNER`) along each of its edges: pressing the bottom edge
near the right end takes the corner.

When the press comes, the window's rectangle and the pointer are kept
(`resize_from`, `resize_x`, `resize_y`). Each frame, the pointer's
distance from there moves the edges taken, and only those:

```
if resizing & LEFT != 0 {
    w.w = max(r.w - dx, MIN_W);
    w.x = r.x + r.w - w.w;      // the right edge stays put
} else if resizing & RIGHT != 0 {
    w.w = max(r.w + dx, MIN_W);
}
```

From where it started, not from the last frame: rounding and limits
can't add up, and moving back puts the edge back exactly. Not smaller
than 200 x 100: the edge stops, and the title's buttons always fit.

Then the same as dragging: paint where it was, paint where it is. Its
inside is drawn again at its new size: Welcome's text stays where it
is, Processes' white page grows or shrinks. The window doesn't know it
was resized; it draws in the rectangle it's given, as always.

## The pointer's shape

Over an edge, the pointer becomes a double arrow, so you can tell before
pressing: left-right on the sides, up-down on the top and bottom,
diagonal at the corners. gfx.hob has five pictures now:

```
gfx_set_pointer(POINTER_WE);    // POINTER_ARROW, _WE, _NS, _NWSE, _NESW
```

An arrow points with its tip, its top left corner; a double arrow points
with its middle. Each picture has a HOT SPOT, the pixel that's at the
mouse's position: (0, 0) for the arrow, (9, 9) for the others, all 19 x
19. `gfx_pointer_show(x, y)` draws the picture so its hot spot is at
(x, y). The pictures were made by a few lines of Python: the white
shape, then black where a pixel touches it.

`hover` picks the shape each time the pointer moves, unless something's
being dragged: during a resize, the double arrow stays, wherever the
pointer goes.

## Tests

`tests/screen.py` goes on after step 93's tests, with Welcome alone: its
taskbar button, pressed in, its title in bold; minimized (the window
gone, the button out and its title plain); back from the taskbar;
maximized, its text at the screen's top left and its frame at the
bottom right; a double click on its title, back; the pointer on its left
edge, a double arrow centred there; its left edge dragged 50 pixels left
and its bottom right corner 50 right and down; then dragged far up and
left, and stopped at 200 x 100.

Two tests failed now and then while this step was written, and both
were the test's fault. A pixel the test waited for was already white
without the new pointer: the frame's inner edge. The test went on a
frame too early. And the mouse's pointer was over the text the test
read. Now the test waits for a pixel only the change makes black, and
moves the pointer away before reading text. The second one also showed a
real bug: bringing a window back from the taskbar didn't redraw the
taskbar when the window was already last in the list.

## Try it

```bash
make screen
```

```
hobby> desk
```

Maximize Processes, minimize it, bring it back from the taskbar.
Resize Welcome from each corner.

### Exercises

- **Keyboard**: Alt-Tab, to the next window on the taskbar. Alt-F4 to
  close the active one. (The keys come in `gfx_key`.)
- **Snap**: a window dragged to the screen's left edge takes its left
  half.
- **Animated minimize**: a rectangle shrinking from the window to its
  taskbar button, in a few frames. How do you draw an outline that can
  be erased without painting everything again? (XOR.)
- **Resize from the inside**: windows of the 1990s had a grip in their
  bottom right corner, diagonal stripes. Draw it, and make it a corner.

## Next

The start button does nothing yet. Next, its menu: the programs, with
submenus, and a way to shut down.
