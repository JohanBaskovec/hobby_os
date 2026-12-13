#!/usr/bin/env python3
"""mkfont.py - draw a TrueType font in pixels, as a text file for gfx.hob
(step 92).

    python3 tools/mkfont.py FONT.ttf SIZE NAME OUT.font

    python3 tools/mkfont.py /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf \\
        12 "Hob Sans" disk/sans.font

FreeType (through Python's PIL) draws each character from 32 to 126 at
SIZE pixels, in black and white: no grey, the font's hinting decides each
pixel, for the crisp look of an old desktop. Each one becomes rows of '#'
and '.' in the file: readable, and editable in the OS's own editor.

The file:

    # comments (the font's copyright and licence)
    font 14 11              its height in pixels, and its baseline: the
                            rows above where the letters sit
    char 65 8 0             a character: its code, its advance (where the
    ...##...                next one starts) and where its pixels start,
    ...##...                from the pen (-1: one to the left, as j's hook)
    (height rows, all as wide)

Only the build machine needs PIL: the .font files are in disk/, already
made.
"""

import sys

from PIL import ImageFont

FIRST, LAST = 32, 126


def draw(path, size):
    """Each character's (advance, left, rows of 0/1, from the font's
    ascent down), and the ascent."""
    font = ImageFont.truetype(path, size)
    ascent, descent = font.getmetrics()
    chars = {}
    for code in range(FIRST, LAST + 1):
        c = chr(code)
        advance = round(font.getlength(c))
        mask, (_, top) = font.getmask2(c, mode="1")   # (Where FreeType's
        left = font.getbbox(c)[0]       # hinting put it: its x is off.)
        width, height = mask.size
        pixels = {(left + x, top + y) for y in range(height) for x in range(width)
                  if mask.getpixel((x, y))}
        chars[code] = (advance, pixels)
    return ascent, descent, chars


def main():
    if len(sys.argv) != 5:
        sys.exit("Usage: mkfont.py FONT.ttf SIZE NAME OUT.font")
    path, size, name, out = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
    ascent, descent, chars = draw(path, size)
    # The rows no character uses, above and below, are left out.
    ys = [y for _, pixels in chars.values() for _, y in pixels]
    top, bottom = min(ys), max(ys) + 1
    lines = [f"# {name}, {size} pixels: drawn in pixels from {path.split('/')[-1]}",
             "# by tools/mkfont.py (step 92). It isn't Bitstream Vera: its name says so,",
             "# as the licence below asks.", "#"]
    lines += ["# " + l if l else "#" for l in NOTICE.strip("\n").split("\n")]
    lines.append(f"font {bottom - top} {ascent - top}")
    for code in range(FIRST, LAST + 1):
        advance, pixels = chars[code]
        xs = [x for x, _ in pixels] or [0]
        left, right = min(xs), max(max(xs) + 1, advance)
        lines.append(f"char {code} {advance} {left}")
        for y in range(top, bottom):
            lines.append("".join("#" if (x, y) in pixels else "." for x in range(left, right)))
    open(out, "w").write("\n".join(lines) + "\n")


NOTICE = """
Copyright (c) 2003 by Bitstream, Inc. All Rights Reserved. Bitstream Vera
is a trademark of Bitstream, Inc. DejaVu changes are in public domain.

Permission is hereby granted, free of charge, to any person obtaining a
copy of the fonts accompanying this license ("Fonts") and associated
documentation files (the "Font Software"), to reproduce and distribute the
Font Software, including without limitation the rights to use, copy,
merge, publish, distribute, and/or sell copies of the Font Software, and
to permit persons to whom the Font Software is furnished to do so, subject
to the following conditions:

The above copyright and trademark notices and this permission notice
shall be included in all copies of one or more of the Font Software
typefaces.

The Font Software may be modified, altered, or added to, and in
particular the designs of glyphs or characters in the Fonts may be
modified and additional glyphs or characters may be added to the Fonts,
only if the fonts are renamed to names not containing either the words
"Bitstream" or the word "Vera".

This License becomes null and void to the extent applicable to Fonts or
Font Software that has been modified and is distributed under the
"Bitstream Vera" names.

The Font Software may be sold as part of a larger software package but no
copy of one or more of the Font Software typefaces may be sold by itself.

THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL BITSTREAM
OR THE GNOME FOUNDATION BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR
CONSEQUENTIAL DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF THE USE OR INABILITY TO USE THE FONT
SOFTWARE OR FROM OTHER DEALINGS IN THE FONT SOFTWARE.

Except as contained in this notice, the names of Gnome, the Gnome
Foundation, and Bitstream Inc., shall not be used in advertising or
otherwise to promote the sale, use or other dealings in this Font
Software without prior written authorization from the Gnome Foundation or
Bitstream Inc., respectively. For further information, contact: fonts at
gnome dot org.
"""

if __name__ == "__main__":
    main()
