#!/usr/bin/env python3
"""picture.py - draw hills.bmp, a picture for hobby_os's disk (step 128).

    python3 tools/picture.py build/hills.bmp

A sky that fades from blue to pale yellow, a sun, three rows of hills,
nearer ones darker, drawn pixel by pixel, and written as BMP, 24 bits per
pixel, the rows from the bottom up, as disk/bmp.hob reads them
(docs/128-pictures.md). No picture library: a BMP file is simple enough
to write by hand.
"""

import math
import struct
import sys

W, H = 320, 200


def mix(a, b, t):
    """Between colours a and b: t = 0 is a, 1 is b."""
    t = min(max(t, 0), 1)
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


def color_at(x, y):
    sky = mix((70, 130, 200), (250, 225, 170), y / 130)     # Top to horizon.
    sun = math.hypot(x - 230, y - 70)
    if sun < 22:
        sky = (255, 240, 190)
    elif sun < 34:                                          # Its glow.
        sky = mix((255, 240, 190), sky, (sun - 22) / 12)
    hills = [(120, 18, 0.030, 1.0, (120, 150, 170)),        # far, pale,
             (145, 14, 0.045, 2.0, (70, 130, 90)),          # then nearer,
             (170, 10, 0.070, 4.0, (40, 90, 50))]           # darker
    color = sky
    for base, height, freq, phase, hill in hills:
        top = base - height * (math.sin(x * freq + phase) + 0.5 * math.sin(x * freq * 2.3))
        if y >= top:
            color = mix(hill, (20, 40, 25), min((y - top) / 120, 1) * 0.5)
    return color


def bmp(w, h, pixel):
    row_size = (w * 3 + 3) // 4 * 4
    rows = []
    for y in reversed(range(h)):                            # Bottom row first.
        row = b"".join(bytes(reversed(pixel(x, y))) for x in range(w))  # B, G, R
        rows.append(row + b"\0" * (row_size - len(row)))
    data = b"".join(rows)
    head = struct.pack("<2sIHHI", b"BM", 54 + len(data), 0, 0, 54)
    info = struct.pack("<IiiHHIIiiII", 40, w, h, 1, 24, 0, len(data), 2835, 2835, 0, 0)
    return head + info + data


if __name__ == "__main__":
    with open(sys.argv[1], "wb") as f:
        f.write(bmp(W, H, color_at))
