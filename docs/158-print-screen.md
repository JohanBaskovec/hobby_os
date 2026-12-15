# Step 158: Print Screen, in BMP files

**Goal:** the Print Screen key saves what the screen shows, in a
picture: `/screenshots/screen1.bmp`, then `screen2.bmp`... Alt-Print
Screen, the window in front only.

## desk has it all

The screen is desk's: every pixel of it was drawn by desk (step 93), in
memory the kernel shows (step 31). So a screenshot is desk writing those
pixels to a file. bmp.hob writes BMP files since step 128 (Sketch's S);
`bmp_save` takes the pixels with a *stride*, the distance from a row to
the next. For the screen, the stride is its width, whatever part is
saved: a window's pixels are `screen[y * width + x..]`, rows `width`
apart.

```
fn print_screen(window_only: bool) {
    x, y, w, h: the screen, or the front window's frame (cut at the
                screen's edges: a window can be partly off it)
    mkdir("/screenshots")               (there already: fine)
    the first /screenshots/screenN.bmp that isn't there (file_size < 0)
    gfx_pointer_hide()
    bmp_save(name, w, h, screen[y * screen_width + x..], screen_width)
}
```

The pointer is drawn on the screen's pixels (step 91: what it covers is
kept aside), so it would be in the picture: it goes first, and the
frame's end draws it again.

A full screen, 1024 x 768, 3 bytes a pixel: 2.3 MB, a quarter of the
disk. Each row is padded to a multiple of 4 bytes, and the rows go from
the bottom up: BMP's way. If the disk is full, the half-written file
goes, and a low tone says it didn't work; else a camera's click.

## The key

It's a key desk keeps for itself, as Alt-Tab (step 146): it never goes
to the window in front. Linux calls it SysRq (99): the code virtio's
keyboard gives for Print Screen (QEMU's "print"). Alt-Print Screen is
the same key with Alt held.

## The test

`tests/screen.py`'s `test_print_screen`: the Calculator in front, Print
Screen, then Alt-Print Screen; then the shell's `ls screenshots`: two
files, 2,359,350 bytes (54 + 1024 x 3 x 768), and 195,054: the
Calculator's frame, 260 x 250 (54 + 780 x 250). Pictures opens the
second: "screen2.bmp   260 x 250, 24 bits", the Calculator's keys where
they were. Then both go: the test disk has room for one more, no more.

## What's next

Step 159: notifications: desk says the screenshot's name, and any
program can say something.
