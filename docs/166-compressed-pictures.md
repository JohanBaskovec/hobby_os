# Step 166: compressed pictures

**Goal:** Pictures, the Page Viewer and the desktop's wallpaper read the
BMP files that are compressed, instead of saying "compressed (RLE): not
read".

## RLE

A picture of 8 bits per pixel (or 4) is often mostly runs of one colour:
a drawing, a screenshot of windows, an icon. BMP's compression, RLE
("run-length encoding"), says each run in 2 bytes: how many, which
colour. A row of 40 pixels, 20 red then 20 green, is 4 bytes instead of
40. Pairs of bytes, the bottom row first:

| bytes | means |
|---|---|
| `n c` (n > 0) | n pixels of colour c |
| `0 0` | the end of a row: on to the next one up |
| `0 1` | the end of the picture |
| `0 2 dx dy` | skip dx pixels to the right and dy rows up |
| `0 n ...` (n ≥ 3) | n pixels as they are, a byte each, then a zero if that's an odd number of bytes |

That's compression 1, RLE8. Compression 2, RLE4, is the same for
pictures of 4 bits: a run's byte holds two colours, which take turns
(`6 0x12` is 1, 2, 1, 2, 1, 2), and pixels as they are are two to a
byte. A pixel no pair gives (skipped, or after a row ended early) keeps
the palette's first colour.

The idea is older than BMP: fax machines send a page's black and white
runs (1964), and PCX, an early picture format of the PC, was RLE too.
It wins when runs are long, and loses (a little) when they aren't, which
is why pixels as they are exist: noise costs a byte a pixel plus 2,
not 2 bytes a pixel.

## bmp.hob

`bmp_read` used to stop at compression 1 or 2. Now, for those (with 8
bits for 1, 4 for 2), it fills the picture with the palette's first
colour and calls `bmp_rle`, which reads the pairs: a run is drawn a
pixel at a time with `bmp_put`, which leaves out what's past the edges
(a file can say anything); a file that ends early shows what it gave;
the end of the picture, or of the last row, stops it.

An RLE picture is always from the bottom up: one with a negative height
says "compressed from the top down: not read". Other compressions (4,
JPEG inside; 5, PNG inside) still say "compressed: not read".

## Tests in bmp.hob

bmp.hob gets tests of its own (`// hobc -t`, step 71), run by
tests/run.py as calc.hob's and calendar.hob's are: small pictures built
in memory, 4 pixels wide, with runs, ends of rows, pixels as they are,
a skip, RLE4's turns, runs past the edge, a file cut short, and what it
can't read.

## The test

tests/screen.py: a7.bmp, which Pictures couldn't show, is now the same
4 quadrants as the others, compressed (its rows start with 4 pixels as
they are, then runs). Pictures shows it, "a7.bmp 40 x 30, 8 bits".

## What's next

Step 167: local time.
