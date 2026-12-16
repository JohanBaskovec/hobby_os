# Step 193: shapes and fill in Sketch

Sketch (step 33) has had one tool since the beginning: a square pen that
leaves a trail. Drawing a straight line or a box with it takes a steady
hand. This step gives it four more:

```
P   the pen, as before
L   a line
B   a box
O   an oval
F   fill
```

The bar says which one is in use, beside the colour. Line, box and oval
are drawn by a drag: where the button goes down is one end (or corner),
and the shape follows the pointer until the button is let go. Esc, before
that, and there's no shape. Fill paints the area under the pointer,
everything of the same colour that touches it, with the colour in use.

With the keys: Enter starts a shape where the pen is, the arrows move its
other end, and Enter again draws it. Enter with fill fills under the pen.

## A shape that follows the pointer

While the button is held, the shape has to be drawn, then undrawn and
drawn again a little further each frame. Undrawing is the hard part: what
was under it? A line over a red stroke has to give the red back.

So when a shape starts, Sketch copies the whole page into `before`:

```
start_shape:   before = a copy of the screen's pixels
each frame:    restore_drawn()   the shape's last box, from before
               draw_shape()      the shape, to where the pen is now
let go:        the shape stays; before is freed
Esc:           restore_drawn(); before is freed
```

`restore_drawn` copies back only the rectangle where the shape was last
drawn (`drawn_left`, `drawn_top`...), not the whole page: a small shape
on a big page costs a few thousand pixels a frame, not a million.

This is the same trick as the mouse pointer's (step 91): `gfx_under`
keeps the pixels under the pointer, to put them back when it moves. The
pointer is always the same small size, so it keeps a fixed array. A
shape can be as big as the page, so `before` is a page, from the heap:
at 1024 x 768, 3 MiB, allocated when the button goes down and freed when
it comes up (step 133's free gives it back).

## Box and line

A line is the pen's line (`line_in`): squares of the pen's size, every 2
pixels or less, so they overlap without gaps. A box is four of them. The
pen's size is the shapes' thickness.

The corners are the pen's top left corners, as everywhere in Sketch: the
pen at (x, y) covers x to x + 5. So a box drawn from (297, 247) to (497,
347) covers 297 to 502 across.

## Oval

An oval in a box of w by h, with its middle at (cx, cy), is the points
where

```
(dx / rx)^2 + (dy / ry)^2 = 1        rx = w / 2, ry = h / 2
```

So for each dx from the middle, `dy = ry * sqrt(1 - (dx/rx)^2)`: Hob's
built-in `sqrt` (step 84). Each point is drawn four times, once in each
quarter, since the oval is the same in all four (with dx and dy, -dx and
dy...).

Going along dx a pixel at a time isn't enough. Near the oval's left and
right ends it's nearly upright: one pixel across is many down, and the
squares would leave gaps. So `oval` goes along dy too, with dx from it,
the same way. Each way covers where the other is steep.

## Fill

Fill is a **flood fill**: start at a pixel, paint it, then each of its
four neighbours that had the same colour, then theirs... until the area
is surrounded by other colours (corners don't count: a diagonal line
holds the paint in).

Done one pixel at a time with recursion, a page of paper is 700,000 calls
deep: far more than a stack. So `fill` keeps a list of places still to
look at, a `List[i64]` (step 187), each one `y * width + x`, and does a
row at a time:

```
take a place off the list
go left and right while the colour is the old one: a run, a to z
paint the run
in the rows above and below, from a to z, add the start of
  each run of the old colour to the list
```

A run of 500 pixels is one item on the list, not 500. The list grows
while there's area to fill and is freed at the end.

A place can be on the list twice (two runs above share a run below); when
it comes off the second time it's painted already, and is skipped.

## Shared

Since step 164, two or more machines can draw on one page: each line is
sent as `L x0 y0 x1 y1 colour`. Shapes are sent the same way, once, when
they're finished (not each frame while they follow the pointer):

```
L 100 50 300 150 1      a line, or the pen's stroke
B 100 50 300 150 1      a box
O 100 50 300 150 2      an oval
F 200 100 2             a fill at (200, 100)
```

A fill is sent as where it started, not as the pixels it painted: each
machine floods its own page from there. Their pages are the same, so the
result is too.

One thing needed care: a shape arriving from another machine while ours
is being dragged. Our `before` doesn't have their shape in it, and the
next frame would erase it, restoring our shape's box from `before`. So
`heard_line` takes our shape out of the way first, draws theirs, copies
the page into `before` again, and puts ours back on top.

## Trying it

```
sh> sketch
```

Then B, a drag; F, Space for another colour, a click inside the box; O, a
drag; S to save it (step 128) and look at it in Pictures.

## What's next

Step 194: a puzzle of our own.
