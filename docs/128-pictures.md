# Step 128: Pictures

**Goal:** hobby_os shows pictures: in a window of their own, and in web
pages. And it makes some: Sketch saves what you drew.

```
hobby> desk
```

Start, Programs, Pictures: the first picture on the disk, `hills.bmp`.
Page Down: the next one. In the Page Viewer:

```html
<p><img src="hills.bmp" alt="Hills"></p>
```

## BMP

There are many picture formats. PNG and JPEG are the usual ones on the
web, and both are compressed: PNG with the same method as zip files
(DEFLATE: Huffman codes and repeated strings), JPEG by throwing away what
the eye doesn't see (cosine transforms, quantization). Each is a project.

BMP is the format of an older desktop's paint program, and it's nearly
the screen's memory, in a file: a header, sometimes a palette, then the
pixels, row after row. `disk/bmp.hob` reads it:

```
offset  size
 0      2     "BM"
10      4     where the pixels start
14      4     the next header's size: 40 (108 and 124 are longer
              versions; 12 is an older, shorter one)
18      4     the width
22      4     the height: > 0, the rows are stored from the BOTTOM
              up; < 0, from the top down
28      2     bits per pixel: 1, 4, 8, 16, 24 or 32
30      4     compression: 0 none, 3 "bitfields"
46      4     how many colours the palette has
```

Numbers are little-endian, as RISC-V's.

**24 bits** per pixel: blue, green, red, a byte each. The most common.

**1, 4, 8 bits**: each pixel is an index into a PALETTE, a table of up to
256 colours (blue, green, red, and a 0) after the header. Several pixels
share a byte, the first one in its high bits:

```
1 bit:   [7 6 5 4 3 2 1 0]   8 pixels: bit 7 is the first
4 bits:  [7654 3210]         2 pixels
```

**16 and 32 bits**: a number per pixel, and "bitfields" say where red,
green and blue are in it, as masks: `0xf800, 0x7e0, 0x1f` is 5 bits of
red, 6 of green, 5 of blue. `bmp_channel` finds the mask's lowest bit,
takes the colour's bits, and stretches them to 0 to 255:

```
v * 255 / top          top: the mask's bits, shifted down: 31 for 5 bits
```

so that 31, the brightest of 5 bits, is 255, not 248.

Every row takes a multiple of 4 bytes: a 3-pixel row of 24 bits is 9
bytes, and 3 zeros follow. `(w * bits + 31) / 32 * 4` is a row's size.

The pixels go into memory the caller gives, as the screen's: `0xRRGGBB`,
row after row, from the top. RLE, BMP's own small compression, isn't
read: `bmp_read` says so.

Each picture of the test is the same 4 coloured quarters in each kind:
24, 32 (top down), 8, 4, 1 and 16 bits.

## Drawing it smaller

A picture bigger than its window is made smaller to fit, its shape kept
(`bmp_fit`): 1100 x 800 in a window of 400 x 200 is 275 x 200.

`bmp_draw` draws it w x h: for each pixel of the screen, the picture's
pixel nearest to its middle:

```
from x = ((col - x) * 2 + 1) * p.w / (w * 2)
```

`* 2 + 1` and `/ 2`: the middle of the screen's pixel, not its left
edge. That's "nearest neighbour", the simplest way. Made much smaller, a
picture loses detail this way: most of its pixels are never looked at. A
better way averages all the pixels that fall in one of the screen's.
(An exercise.)

## Pictures

`user/pictures.hob`, a program with a window, as the Page Viewer:

- the picture, whole (`bmp_fit`), on a dark grey;
- Space: its real size; the arrows and the wheel move it, if it's bigger
  than the window;
- Page Down, Page Up, Home, End: the pictures in its folder, by name;
- the status bar: `big.bmp   1100 x 800, 24 bits   25%   8 of 9`.

`pictures /photos/a.bmp` from Files: a `.bmp` opened there starts
Pictures (an `.html`, the Page Viewer).

Its memory: room for the picture's file and for its pixels, asked for
(`try_alloc`, sbrk) when a picture needs more than there is. Globals,
`room: [4194304]u32`, would cost 16 MiB as soon as Pictures starts: a
program's globals without a value, its BSS, come from sbrk when it
starts (`user/hob/data.hob`), and sbrk maps every page at once. The heap never shrinks (`alloc` gives nothing back): the
smaller rooms of earlier pictures are lost, but the biggest is kept for
the next. (`file_size`, new in `std.hob`, says how big a file is before
it's read.) The Page Viewer asks for its pool of pixels (4 MiB) the
first time a page has a picture.

## Sketch saves

S, in Sketch: the page, under its bar, into `sketch1.bmp` (then 2, 3...:
the first name not taken). `bmp_save` writes the header and then the
rows, bottom first, a row at a time from the window's memory: a 24-bit
BMP of 760 x 440 is 1 MB, and needs no more room than a row.

The bar says "saved sketch1.bmp", once.

## Pictures in pages

`view` now reads `<img src="..." alt="..." width="..." height="...">`:

- after the page is laid out and shown, each picture is fetched, from
  the disk or a server (`url_join` makes `src` whole, as a link's), and
  read by `bmp_read` into a pool of pixels for the page;
- a picture is laid out as a word: on the line if it fits, else on the
  next; the line is as tall as its tallest picture;
- `width` and `height`: its size, if the page says (one of them: the
  shape kept). Wider than the page: made to fit;
- in a link: a blue frame, and a click on it follows the link;
- one that can't be shown (another format, not there): a grey box with
  its alt text. The status bar says how many weren't, and why:

```
Done: 312 bytes, 2 pictures (1 not shown: not a BMP picture)
```

Most pictures on the web are PNG or JPEG: they're boxes, for now.

## hills.bmp

`tools/picture.py` draws the disk's picture, pixel by pixel: a sky, a
sun, three rows of hills, from sines. It writes the BMP by hand, 30
lines of Python, as `bmp_save` does in Hob. `index.html` shows it.

## Tests

`tests/screen.py`:

- Pictures: each kind of BMP, its quarters' colours at their places,
  its status; RLE: said; 1100 x 800: made 275 x 200, then its real size,
  around its middle; an arrow moves it 48 pixels; End: `sketch1.bmp`,
  its size and its red line;
- Sketch: S says "saved sketch1.bmp";
- (and, unrelated, Files' Terminal Here: its `cd` may be shown before
  sh's first prompt or after it; the test took one order only.)
- the Page Viewer: a page with a picture from the disk, one from `serve`
  in a link (its blue frame; a click follows it), and one that isn't
  there (its box, its alt text, the status bar).

## Exercises

- Draw a picture made smaller by averaging, not by the nearest pixel.
  Compare them on `hills.bmp` in a small window.
- Read RLE8: pairs of bytes, (count, colour), and escapes (0, 0: the
  row's end; 0, 1: the picture's end; 0, 2, dx, dy: move).
- Save the whole screen: a key in desk that writes `screen1.bmp`.
- Write a PNG reader. You'll need `inflate` first (step 127's exercises
  had it too): it's the bigger half.
