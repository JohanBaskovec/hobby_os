# Step 91: a mouse

**Goal:** a pointer that follows the mouse, and buttons a program can
see. Draw with it in `sketch`:

```bash
make screen
```

```
hobby> sketch
```

Move the mouse over the window: an arrow follows it. Hold the left
button and drag: the pen draws. The right button or the wheel changes
the colour. The arrows still work too.

This is the first of a series. Steps 92 to 97 build a desktop on top of
it: windows to drag and resize, a taskbar with a start menu, a calculator
and a text editor. Each of those starts with "where is the pointer, and
what was clicked": this step.

## A tablet, not a mouse

QEMU offers two pointing devices on virtio:

| | sends | |
|---|---|---|
| `virtio-mouse-device` | how far it MOVED: `EV_REL`, dx and dy | a real mouse |
| `virtio-tablet-device` | where it IS: `EV_ABS`, x and y | a drawing tablet, a touch screen |

We take the tablet. A mouse in QEMU's window has a problem: your own
pointer leaves the window, comes back somewhere else, and the guest's
pointer doesn't know. QEMU has to "grab" the mouse (Ctrl-Alt-G to let it
go) to keep the two together. A tablet says where your pointer is in the
window, each time: nothing to grab, and the two can't drift apart.

Its x and y go from 0 to 32767, whatever the window's size. QEMU turned
the pixel into that number, rounding down: `x * 32767 / 1024`. We turn it
back into a pixel, rounding up, and get the same pixel again:

```
fn mouse_scale(value: i64, max: i64, size: i64) -> i64 {
    ...
    p: i64 = (value * size + max - 1) / max;
```

(Round down both ways, and the last column, 1023, comes back as 1022.)

## The same driver, other events

A tablet is a virtio input device, like the keyboard (step 32): device
18, events of 8 bytes, the same as Linux's. To tell them apart, the
keyboard driver asks each device "can you send the A key?" and the mouse
driver asks "do you have an absolute X axis?". The same question to the
device's configuration: `EV_BITS` for an event type gives one bit per
code it can send.

```
fn mouse_has_axis(base: i64, axis: i64) -> bool {
    if kbd_config(base, INPUT_CFG_EV_BITS, EV_ABS) <= axis / 8 {
        return false;
    }
    ...
```

`ABS_INFO` (select 0x12) gives an axis's range: its minimum, its maximum,
and three more numbers we don't need. QEMU says 0 to 32767; we read it
rather than assume it.

Then the same as the keyboard: 16 buffers for the device to fill, and
its interrupt through the PLIC. Its events:

| event | means | we |
|---|---|---|
| `EV_ABS ABS_X`, `ABS_Y` | the pointer is here | keep x, y in pixels |
| `EV_KEY BTN_LEFT`... | a button went down (1) or up (0) | keep which are held; tell the program |
| `EV_KEY BTN_GEAR_UP`, `_DOWN` | the wheel turned (QEMU's way) | tell the program |
| `EV_REL REL_WHEEL` | the wheel turned (Linux's way: +1, -1) | the same |
| `EV_SYN` | "that's all for now" | nothing |

The buttons are keys, for virtio: `EV_KEY` with codes 272, 273, 274.
QEMU sends the wheel as two more buttons that go down and up
(some versions send `REL_WHEEL` instead: we take both, and turn the
second into the first).

## Where it is, and what happened

A program needs two different things from the mouse:

- **Where the pointer is.** Only the latest value counts: if it moved
  through 20 places since the last frame, the 19 first don't matter.
  The kernel keeps x and y, and system call 33, `mouse`, reads them.
- **What happened**: the button went down, then up. Every one counts: a
  click that came and went between two frames must not be lost. Those
  are events, in a queue.

The keys already have a queue: the ring of the program that has the
screen (step 33). The buttons go in the same ring, with their codes: one
queue, so a click and a key that come together stay in order, and a
program reads one thing:

```
key: i64 = gfx_key();       // +KEY_A, -KEY_A, +BTN_LEFT, -BTN_LEFT...
```

`mouse` packs its answer into one number:

```
x | y << 16 | buttons << 32         (buttons: 1 left, 2 right, 4 middle)
```

and -1 if there's no mouse, or the caller hasn't got the screen. Where
the pointer is, like the keys, belongs to the program that has the
screen. Without one, the console ignores the mouse.

The codes go up to 337 now: gfx.hob's `KEY_COUNT`, the size of a
program's `held` array, went from 128 to 512, or a click would be an
index out of bounds in `sketch` and `rally`.

## Who draws the pointer?

Nobody, yet. The kernel knows where the pointer is, but the screen is the
program's: what's on it, the program drew. So the program draws the
pointer too, as one more thing on the screen.

The trouble: the pointer covers what's under it. When it moves, what was
there must come back. gfx.hob keeps it:

```
gfx_pointer_show(x, y)      keep the 12 x 19 pixels there, draw the arrow
gfx_pointer_hide()          put them back
```

The rule: hide it before drawing, show it after. Otherwise the drawing
goes under the pointer's picture, and when the pointer leaves, the old
pixels come back over the drawing. `sketch`'s frame:

```
mouse moved?            hide the pointer; the pen goes there
read keys and buttons   (a click: a dot)
left button held?       a line from where the pen was
show the pointer        where the mouse is
flush what changed
```

Its picture is a table of strings, `X` black, `o` white, `.` what's
under it:

```
X...........
XX..........
XoX.........
XooX........
...
```

The GPU could draw a pointer itself: virtio-gpu has a second queue for a
cursor, a 64 x 64 picture it puts over the screen wherever it's told.
Nothing to hide or show, and it moves even while the program is busy.
That's an exercise.

## Many small flushes

A pointer that moves from one corner to the other changes two small
rectangles, far apart. One flush for the smallest rectangle around both
would send the whole screen to the GPU. gfx.hob notes each rectangle
that changed, up to 8, and flushes them one by one:

```
gfx_damage(x, y, w, h)      this changed
gfx_flush_damage()          show them all
```

A ninth becomes, with the eight before, the smallest rectangle that holds
them all. That's rarely needed: a frame of `sketch` has three, the
pointer's old place, its new place and the line.

## Tests

`tests/screen.py` boots with a tablet, and moves it from QMP, QEMU's
control socket (`tools/machine.py`: `move`, `button`, `click`, `drag`):

```
{"type": "abs", "data": {"axis": "x", "value": 9599}}
{"type": "btn", "data": {"down": true, "button": "left"}}
```

It checks that the boot finds "Mouse: QEMU Virtio Tablet", that a click
does nothing to the console, and in `sketch`, from the screen's pixels:
the pointer's black tip and white inside; a drag through five points
that draws two lines and nothing between them; the pointer's old place
given back; the right button and the wheel changing the colour; a click
making a dot. And a machine without one: "Mouse: none".
`programs/no_screen` asks where the mouse is without the screen: -1.

## Try it

```bash
make screen
```

```
hobby> sketch
```

Draw. Then try `rally`: clicks are events it doesn't know, and it
ignores them.

### Exercises

- **A hardware cursor**: virtio-gpu's queue 1 takes `UPDATE_CURSOR`, a
  64 x 64 resource with the arrow and its tip, and `MOVE_CURSOR`. Let the
  kernel move it from the mouse's interrupt: nothing for programs to hide
  or show. (`screendump` doesn't show it: why not?)
- **A real mouse**: add `virtio-mouse-device` too. Its `EV_REL` events
  add to x and y. What happens at the screen's edge? And when the host's
  pointer leaves QEMU's window?
- **Double click**: two clicks within 400 ms, at nearly the same place.
  Where should that be worked out, the kernel or the program?
- **The pointer's shape**: an I-beam over text, arrows on a window's edge.
  Make `gfx_pointer_show` take the picture.

## Next

A pointer, buttons, a screen of our own. The 5 x 8 font is small and
square: before windows and menus, a font made for them, its letters as
wide as they need to be.
