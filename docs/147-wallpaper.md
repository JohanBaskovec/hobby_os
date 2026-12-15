# Step 147: a picture as wallpaper

**Goal:** a picture behind the windows and the icons, instead of a
colour. Pictures sets it (its right-click menu: Set as Wallpaper), and
so does a `.bmp` file dropped from Files onto the desktop. Settings, No
picture, takes it away; `/desk.txt` keeps it:

```
desktop teal
places off
wallpaper /hills.bmp
```

## Drawing it

desk draws the desktop in `paint`: what's under a rectangle, from the
back to the front (step 93). The back was a colour:

```
gfx_rect(x, y, w, h, desktop);
```

Now, if there's a picture, it's the picture:

```
if wall.w > 0 {
    wx: i64, wy: i64, ww: i64, wh: i64 = wall_place();
    bmp_draw(&wall, wx, wy, ww, wh);
} else {
    gfx_rect(x, y, w, h, desktop);
}
```

`bmp_draw` (bmp.hob, step 128) draws a picture at any size, and only
in the clip rectangle: `paint` clips to the rectangle it paints, so a
window moved by a few pixels redraws a few pixels of the picture, not
the whole screen. Each pixel of the screen picks the picture's pixel
under its middle (nearest neighbour): no smoothing, but no floats and
nothing kept but the picture as it is in its file.

`wall_place` decides where it goes: over the whole desktop (the screen
less the taskbar), its shape kept. A picture wider than the screen's
shape is as tall as the desktop and cut at both sides; a taller one is
as wide, and cut at the top and bottom. Nothing is left uncovered, and
nothing is stretched.

The icons' names are white with a black shadow (step 129): readable
on a picture too.

## Reading it

`load_wallpaper` reads the file whole, and calls `bmp_read` twice: once
with no room, to learn the picture's size ("too big", but `w` and `h`
are set), then with exactly as many pixels as it has, taken with
`try_alloc`. A file that isn't a picture, or one too big (8 MB at
most), leaves the old picture where it was. The old one's pixels go
back to the heap (step 134) when a new one replaces it.

The file's path comes from three places, and none of them can be in
shared memory: the kernel refuses to read a path there (step 140). A
path from `/desk.txt` is in the settings' own bytes; one from Pictures
comes in a message and is copied out; one dropped from Files is in the
drag's shared memory, and is copied into a local array first.

## Setting it

- **Pictures:** its right-click menu (step 145) has one item, Set as
  Wallpaper. Pictures sends its picture's path to desk:
  `window_wallpaper(path)`, a new request, `REQUEST_WALLPAPER`.
- **A drop:** a file dragged from Files onto the desktop (not on a
  window, not on an icon), whose name ends in `.bmp`.
- **Settings, No picture:** the colour again. It's under the three
  colours: a desktop has a colour, or a picture over it.

Each saves the settings at once, like the colours do. The Settings menu
is an item taller again: the items above No picture are 22 pixels
higher, and `KEEP_ITEM`, `TEXT_ITEM` and `SOUNDS_ITEM`, the items whose
labels change, are one further down the list.

## Two names, one meaning

desk now imports `bmp.hob`, and `bmp_write` there calls `open`: std's,
for a file. But desk has its own `open`, the menus open now (step 95).
Hob doesn't guess which: the compiler stops, "this name is declared in
std.hob and in desk.hob: say which". `bmp.hob` says `std.open` now,
which means the same thing in every program that imports it. And the
`Makefile` learns that desk is built from `bmp.hob` too, so a change to
it builds desk again (`disk/Mkfile`, for the build inside hobby_os, as
well: `tools/mkfile.py` writes it from the `Makefile`).

## The test

`tests/screen.py`'s `test_wallpaper` uses `a1.bmp`, one of the
pictures step 128's test puts on the disk: 40 x 30, in four quadrants.
`/desk.txt` says `wallpaper /a1.bmp`: the desktop is red at its top
left, white at its bottom right. No picture: teal again. Pictures opens
on `a1.bmp`; its right-click menu, Set as Wallpaper: red again, and
`/desk.txt` says so once desk has gone. (A picture of its own, at the
root, would be one more for Pictures' test to go through.)

## What's next

Step 148: a task manager. Processes shows how busy each process is,
and ends one.
