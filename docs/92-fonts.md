# Step 92: a font for windows

**Goal:** text that looks like a desktop's: letters as wide as they need
to be, a bold for titles.

```
gfx_text:     every character 6 pixels wide, "i" as wide as "W"
sans.font:    "i" 3 pixels, "W" 12, the space 4: a proportional font
```

The 5 x 8 font of step 31 is good for a terminal: a grid of cells, each
character in one. Windows, menus and buttons want text that reads like
print. That's this step: two fonts on the disk, `sans.font` and
`sans_bold.font`, and gfx.hob reading them.

```
sans: ?*Font = gfx_font_load("/sans.font");
...
x = f.draw(x, y, "File", 0x000000);     // -> where the next text goes
w = f.width("Calculator");              // 60 pixels
```

## Where the pixels come from

Drawing a good small font by hand is a craft: at 12 pixels, a letter is a
handful of dots, and which dots matters. We take a font already drawn
well, DejaVu Sans, and let FreeType turn it into pixels, on the build
machine, once: `tools/mkfont.py`, with Python's imaging library.

A TrueType font is OUTLINES: curves that say a letter's shape at any
size. To get pixels, the curves are placed on a grid of 12 pixels a line
and each pixel is either in or out. Done naively, the stems land between
pixels: an "n" with one leg two pixels wide and the other one, blurry
rows half on. A good font carries HINTING: small programs, run by
FreeType, that nudge the outline onto the grid at each size, so the two
legs of the "n" are one pixel each, and every "x" is as tall as the
others. DejaVu's hinting is good; that's why it was chosen.

We ask for black and white (`mode="1"`): no grey around the edges. Grey
looks smoother on today's screens; black and white is the crisp look of
the desktops of the late 1990s, and it's simpler to draw: a pixel is set
or not.

## The file

`mkfont.py` writes text, not bytes:

```
# Hob Sans, 12 pixels: drawn in pixels from DejaVuSans.ttf
# ... (the licence)
font 13 10
char 65 8 0
........
...##...
...##...
..#..#..
..#..#..
..#..#..
.#....#.
.######.
.#....#.
#......#
........
........
........
```

`font 13 10`: each character is 13 rows high, and the BASELINE, the line
letters sit on, is 10 rows down (the rows of "g", "j", "p" below it).
Then each character: its code (65, "A"), its ADVANCE (8: the next
character starts 8 pixels further) and where its pixels start, from the
pen. That's 0 for most, but "j" starts at -1: its hook reaches under the
character before. Then its rows: `#` a pixel, `.` none.

Why text? You can read it, and fix it: `edit sans.font` in the OS, find
`char 65`, move a `#`. The rows are the picture. It costs space: 13 KB
for what fits in 3 KB as bits. The disk doesn't mind.

The empty rows the font never uses, above the tallest letter and below
the deepest, are left out: DejaVu's 15 rows at 12 pixels become 13.

## Reading it: the file is the font

`gfx_font_load` reads the whole file, then goes through it once. For
each character, it notes four numbers in a `Glyph`:

```
struct Glyph {
    advance: i64,       // where the next character starts
    left: i64,          // where its pixels start, from the pen
    width: i64,         // its rows' width
    rows: i64,          // its first row, in the file
}
```

`rows` is a place in the file's text. The pixels stay there: drawing
reads the `#`s where they are, row after row, each row `width + 1` bytes
further (the `\n`). Nothing is copied or converted: the file in memory IS
the font.

It checks as it goes: a `font` line, numbers where numbers go, codes from
32 to 126, every row as wide as the first, all the rows there. Anything
else, and it returns `null`: no font, rather than one that draws
garbage. A character the file hasn't got draws as a space, and one
outside 32-126 as `?`.

## Drawing

```
fn Font.draw(f: *Font, x: i64, y: i64, text: []const u8, color: u32) -> i64 {
    for c: u8 in text {
        g: *Glyph = f.glyph(c);
        for row: i64 in 0..f.height {
            ...
                    if pixels[col] == '#' && px >= 0 && px < screen_width {
                        screen[py * screen_width + px] = color;
```

Only the `#` pixels are written: the text goes on whatever is there, a
window's grey or a title's blue, with no box around it. Pixels off the
screen are left out, so text can start at -2 and be cut cleanly.

What the font doesn't do: KERNING, the pairs that sit closer than their
advances say ("AV", "To"); a real font has a table of them. Without it,
some pairs show a gap. At 12 pixels, it's a pixel or nothing.

## The licence

DejaVu is free to copy, change and share, under Bitstream Vera's licence
(DejaVu's own changes are public domain). That licence asks two things of
a changed font: keep its copyright and licence, and don't call it
"Bitstream" or "Vera". Each .font file starts with the notice, and the
fonts are called Hob Sans and Hob Sans Bold.

## Tests

`programs/font` writes a font of its own, 3 rows and two characters,
loads it and draws with it on a screen of its own: gfx's `screen` is a
slice, so a test can point it at 12 x 3 pixels of memory and print them.
"AjA" at 1, with j's pixels starting left of its pen; text cut at both
edges; the widths; and seven files that aren't fonts.

`tests/screen.py` reads the real .font files in Python (`tools/machine.py`:
`read_hob_font`, `font_pixels`) and checks `sketch`'s bar, now written
with them: every pixel of its title and help, and none more.

## Try it

```bash
make screen
```

```
hobby> sketch
```

The bar's text is the new font. Then look at it: `cat sans.font | head
-80`, or `edit sans.font`.

### Exercises

- **Your own letter**: change `char 64` (`@`) in `sans.font`, then write
  a small program that draws it big, each pixel a 4 x 4 square.
- **Bits, not bytes**: store each row as bits in a `u16`, at load time.
  How much smaller is the font in memory? Is drawing faster?
- **Kerning**: add lines `kern 65 86 -1` ("AV" a pixel closer) to the
  file, and use them in `Font.draw` and `Font.width`.
- **Grey**: ask `mkfont.py` for mode `"L"`, 256 greys, and write them as
  `0`-`9`. Draw each pixel as a mix of the colour and what's under it.

## Next

A pointer, a font. Next, the desktop: windows with title bars, to drag
around, a taskbar and a clock.
