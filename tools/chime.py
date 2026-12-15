#!/usr/bin/env python3
"""chime.py - make chime.wav, a sound for hobby_os's disk (step 143).

    python3 tools/chime.py build/chime.wav

Four bells, one after the other, a chord going up: C, E, G and C again
(523, 659, 784 and 1047 Hz), 150 ms apart. A bell is a sine wave that
dies away (its loudness halves every 0.25 s), with a quieter one an
octave up, and starts in 5 ms. Written as WAV: 22050 samples a second,
16 bits, one channel, not the card's 44100: play changes the rate. No
sound library: a WAV file is a header of 44 bytes, then the samples.
"""

import math
import struct
import sys

RATE = 22050
NOTES = [523.25, 659.26, 783.99, 1046.50]
APART = 0.15                            # seconds between two bells
LENGTH = 1.4
LOUDEST = 12000                         # of 32767


def bell(hz, t):
    if t < 0:
        return 0.0
    rise = min(t / 0.005, 1.0)
    fall = 0.5 ** (t / 0.25)
    return rise * fall * (math.sin(2 * math.pi * hz * t)
                          + 0.3 * math.sin(4 * math.pi * hz * t))


def main():
    n = round(RATE * LENGTH)
    wave = [sum(bell(hz, i / RATE - k * APART) for k, hz in enumerate(NOTES))
            for i in range(n)]
    top = max(abs(v) for v in wave)
    samples = [round(v / top * LOUDEST) for v in wave]
    data = struct.pack(f"<{n}h", *samples)
    header = (b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVE"
              + b"fmt " + struct.pack("<IHHIIHH", 16, 1, 1, RATE, RATE * 2, 2, 16)
              + b"data" + struct.pack("<I", len(data)))
    with open(sys.argv[1], "wb") as f:
        f.write(header + data)


if __name__ == "__main__":
    main()
