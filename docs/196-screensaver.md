# Step 196: a screensaver

Leave the desktop alone for five minutes and it goes dark: coloured dots
trace a looping knot that slowly turns, changing colour as they go. Touch
the mouse or a key, and everything is back as it was.

Screensavers began as a real need: a CRT screen showing the same picture
for hours had it burned into its phosphor for good. Today's screens don't
burn in, but a screensaver is still a nice thing to look at, and a good
small exercise: something drawn over everything, that has to leave no
trace when it goes.

```
Start, Programs, Screensaver       at once
saver 10                           in desk's settings: after 10 minutes
saver 0                            never
```

## Idle

desk already sees every key and every movement of the mouse first: it
gives them to the windows (step 100). So knowing when nothing happened is
one number, `last_input`, the time of the last one. Each frame:

```
if saving:                       the next dots
else if now - last_input >= 5 minutes:
                                 the screensaver
```

A key while it's shown ends it and does nothing else: it isn't given to
the window in front. Otherwise the key you press to wake the screen
would type a letter in the Editor. A movement of the mouse ends it too.

## Drawn over everything, then gone

While the screensaver is on, nothing else may draw: a clock that changes
its minute, a program that draws in its window, a notification. In desk,
all of that goes through one function, `paint(x, y, w, h)`, which draws
that part of the screen again: the desktop, the windows, the taskbar,
the menus. So it's enough for `paint` to do nothing while `saving` is
true:

```
fn paint(x, y, w, h) {
    if saving {
        return;
    }
    ...
```

The programs don't know. They keep drawing in their windows' memory
(step 98), as always. When the screensaver ends, desk paints the whole
screen once, and each window shows what its program drew meanwhile.

The pointer isn't drawn either, while it's on.

## The dots

The dots follow a **Lissajous curve**: x goes back and forth `a` times
while y goes back and forth `b` times:

```
x = sin(a t + turn)
y = sin(b t)
```

With small whole numbers for a and b, the curve comes back to where it
started and closes into a knot of loops: 3 and 2 make a pretzel, 5 and 4
a tighter weave. Lissajous studied them in 1857 with two tuning forks and
a beam of light; old oscilloscopes drew them from two sounds.

`turn` grows slowly, and the knot looks as though it turns round in three
dimensions, though everything is flat. Every 6000 dots (about half a
minute), a and b change: 3:2, 5:4, 3:4, 5:2, round again.

`sin` is math.hob's (since step 141: the series of sin, summed). Four
dots are added each frame, 200 a second.

### A ring of dots

Only the last 600 dots are on the screen: a trail that moves. Each dot's
place is kept in `saver_xs` and `saver_ys`, two arrays used as a **ring**:
`saver_at` is where the next one goes, which is also where the oldest one
is, once the ring is full. Before a new dot is drawn, the oldest is
painted over with the background, and its place in the ring is taken:

```
ring:   [ 7 8 9 3 4 5 6 ]
                ^ saver_at: 3 is the oldest; 10 goes here
```

Nothing is ever moved in the arrays, and the screen is never cleared: a
frame draws 4 dots and erases 4. That's 200 small squares, not a
million pixels.

### The colours

The colour goes round the colour wheel: red, yellow, green, cyan, blue,
magenta, and red again, 500 dots from one to the next. Between two, it's
mixed with desk's `mix` (the title bars' gradients), a part of the way from one
to the other. The trail fades from one colour into the next.

## Settings

The time is a setting, in desk's settings file (step 115):

```
saver 10
```

Edit settings (Start, Settings) opens it. 0 is never. Five minutes is
the default, and isn't written to the file.

## A seventeenth program

Screensaver is the Programs menu's seventeenth item, and desk's menus
held 16 at most (`ITEMS`): `add` wrote past the end of the array, and
Hob's bounds check stopped desk as it started:

```
panic: index 16 out of bounds (length 16)
  at add, desk.hob
  at make_menus, desk.hob
```

`ITEMS` is 24 now. The menu is bottom-aligned, so each item added moves
the others up by 22 pixels, and the screen tests find them with the list
of programs (`PROGRAMS` in tests/screen.py). Their `open_program` also
moves the pointer out of the way once a program has opened, except for
the Screensaver: a move would end it at once.

## Trying it

Start, Programs, Screensaver; then move the mouse.

## What's next

That's steps 193 to 196: shapes and fill in Sketch, a puzzle, a tune
editor, and something to look at while nothing happens.
