#!/usr/bin/env python3
"""sound.py - test the sound card (step 141).

    python3 tests/sound.py          (make test runs it too)

QEMU's sound card plays into a WAV file here (-audiodev wav): what the
speakers would have heard, which the test reads back. It checks that:

- the kernel finds the card at boot, and says so; without one, it says
  there's none, and a program that plays is told so;
- wave 440 500: half a second of a 440 Hz sine wave, in the file: its
  frequency counted from where it crosses zero, its loudness;
- wave 880 300 then wave 262 300: one after the other, each its own pitch
  (QEMU writes only what the card plays: no silence between them);
- sound_left: wave waits until the card has played all it gave (it ends
  no sooner than the sound's length).
- step 142, tones: beep 440 1000 ends at once, the kernel plays the tone;
  beep -w 523 200 0 100 784 200 waits, its notes after the first one's:
  each its pitch, the rest silent, all as long as asked.
- step 144, desk's sounds: a tune when it starts (C E G C, up), the same
  one down when it ends; started again, the tune, then Settings, Turn
  sounds off: none when it ends, and /desk.txt keeps it ("sounds off"):
  the next time, none at all.
- step 143, play: WAV files made here, at other rates, in 8 bits and two
  channels: what they are, said; each played at its pitch, as long, as
  loud (the channels' average); chime.wav, the disk's; and files that
  aren't WAV, refused.
"""

import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, KERNEL, MKFS      # tools/machine.py
sys.path.insert(0, os.path.join(ROOT, "tests"))
import screen                                   # its desk helpers (step 144)

PROGRAMS = [os.path.join(ROOT, "build", "user", p) for p in ("wave", "beep", "play")]
CHIME = os.path.join(ROOT, "build", "chime.wav")
RATE = 44100

failed = 0


def check(name, ok, output=""):
    global failed
    if ok:
        print(f"ok   {name}")
    else:
        failed += 1
        print(f"FAIL {name}")
        if output:
            print("     " + str(output).replace("\n", "\n     "))


def samples(path):
    """The WAV file's samples (16 bits), its left channel, as numbers. (Its
    header's sizes are written when QEMU quits: the data starts at 44.)"""
    data = open(path, "rb").read()[44:]
    return struct.unpack(f"<{len(data) // 2}h", data[:len(data) // 2 * 2])[0::2]


def sounds(values, quiet=200, gap=RATE // 20):
    """The parts that aren't silent: [(start, end)], apart by more than gap
    samples (a sine crosses zero: a few quiet samples aren't a gap)."""
    parts = []
    for i, v in enumerate(values):
        if abs(v) > quiet:
            if parts and i - parts[-1][1] <= gap:
                parts[-1][1] = i + 1
            else:
                parts.append([i, i + 1])
    return parts


def pitch(values):
    """Its frequency: how often it crosses zero, going up, a second."""
    ups = sum(1 for a, b in zip(values, values[1:]) if a < 0 <= b)
    return ups * RATE / len(values)


def tones(tmp, image):
    """Step 142: tones the kernel makes."""
    wav = os.path.join(tmp, "tones.wav")
    m = Machine(image, sound=wav)
    try:
        start = time.time()
        out = m.command("beep 440 1000")
        took = time.time() - start
        check("beep 440 1000: it doesn't wait", out == "" and took < 0.8,
              f"{out!r} {took:.2f} s")
        start = time.time()
        out = m.command("beep -w 523 200 0 100 784 200")
        took = time.time() - start
        check("beep -w: it waits for all of them", out == "" and took >= 0.5,
              f"{out!r} {took:.2f} s")
    finally:
        m.stop()
    values = samples(wav)
    parts = sounds(values)
    check("tones: two sounds, the rest between them", len(parts) == 2,
          f"{[(a / RATE, b / RATE) for a, b in parts]}")
    if len(parts) != 2:
        return
    a = parts[0][0]
    length = (parts[1][1] - a) * 1000 / RATE
    check("tones: 1500 ms in all", abs(length - 1500) < 30, f"{length:.0f} ms")
    for hz, start, end in ((440, 50, 950), (523, 1030, 1170), (784, 1330, 1470)):
        part = values[a + start * RATE // 1000:a + end * RATE // 1000]
        heard = pitch(part)
        check(f"  tone {hz} Hz: its pitch", abs(heard - hz) < hz * 0.02, f"{heard:.1f} Hz")
        loud = max(abs(v) for v in part)
        check(f"  tone {hz} Hz: a quarter as loud as can be", 7900 < loud < 8400, loud)
    rest = values[a + 1210 * RATE // 1000:a + 1290 * RATE // 1000]
    check("  the rest: silence", max(abs(v) for v in rest) == 0, max(abs(v) for v in rest))


def wav_file(path, rate, channels, bits, waves, ms):
    """A WAV file: waves[c] = (hz, loudness) for channel c."""
    frames = rate * ms // 1000
    values = []
    for i in range(frames):
        for hz, loud in waves[:channels]:
            v = round(loud * math.sin(2 * math.pi * hz * i / rate))
            values.append(v + 128 if bits == 8 else v)
    data = bytes(values) if bits == 8 else struct.pack(f"<{len(values)}h", *values)
    block = channels * bits // 8
    with open(path, "wb") as f:
        f.write(b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVE"
                + b"fmt " + struct.pack("<IHHIIHH", 16, 1, channels, rate, rate * block,
                                        block, bits)
                + b"data" + struct.pack("<I", len(data)) + data)


def wav_files(tmp):
    """Step 143: play."""
    low = os.path.join(tmp, "low.wav")      # 22050 a second, two channels
    wav_file(low, 22050, 2, 8, [(600, 96), (600, 32)], 400)     # of 8 bits
    high = os.path.join(tmp, "high.wav")    # 48000, one, 16 bits
    wav_file(high, 48000, 1, 16, [(1000, 8000)], 300)
    text = os.path.join(tmp, "note.txt")
    open(text, "w").write("not a sound\n")
    image = os.path.join(tmp, "play.img")
    subprocess.check_call([sys.executable, MKFS, "--new", image, KERNEL, low, high, text, CHIME]
                          + PROGRAMS, stdout=subprocess.DEVNULL)
    wav = os.path.join(tmp, "played.wav")
    m = Machine(image, sound=wav)
    try:
        out = m.command("play low.wav")
        check("play low.wav: what it is", out == "low.wav: 22050 Hz, 8 bits, 2 channels, 0.40 s\n",
              out)
        out = m.command("play high.wav")
        check("play high.wav: what it is", out == "high.wav: 48000 Hz, 16 bits, one channel, 0.30 s\n",
              out)
        out = m.command("play note.txt")
        check("play note.txt: not a WAV file",
              out.startswith("play: note.txt: not a WAV file\n"), out)
        out = m.command("play nothing.wav")
        check("play nothing.wav: not there", out.startswith("play: can't read nothing.wav: "), out)
        out = m.command("play chime.wav")
        check("play chime.wav, the disk's",
              out == "chime.wav: 22050 Hz, 16 bits, one channel, 1.40 s\n", out)
    finally:
        m.stop()
    values = samples(wav)
    parts = sounds(values)
    if not parts:
        check("play: something played", False)
        return
    a = parts[0][0]
    for name, hz, loud, start, end in (("low.wav", 600, 16384, 50, 350),
                                       ("high.wav", 1000, 8000, 450, 650)):
        part = values[a + start * RATE // 1000:a + end * RATE // 1000]
        heard = pitch(part)
        check(f"  {name}: its pitch", abs(heard - hz) < hz * 0.02, f"{heard:.1f} Hz")
        top = max(abs(v) for v in part)
        check(f"  {name}: as loud", abs(top - loud) < loud * 0.04, top)
    chime = values[a + 700 * RATE // 1000:]
    check("  chime.wav: after them, its loudest about 12000",
          11000 < max(abs(v) for v in chime) < 12500, max(abs(v) for v in chime))


def desk_sounds(tmp):
    """Step 144: desk's tunes, and its setting that turns them off."""
    image = os.path.join(tmp, "desk.img")
    subprocess.check_call([sys.executable, MKFS, "--new", image, KERNEL, screen.DESK,
                           screen.PROCESSES, screen.SANS, screen.SANS_BOLD, screen.CAT],
                          stdout=subprocess.DEVNULL)
    wav = os.path.join(tmp, "desk.wav")
    m = Machine(image, screen=True, sound=wav)
    try:
        for turn in range(3):           # Sounds on; turned off; off.
            start = len(m.out)
            m.type_text("desk")
            m.press("ret")
            shown = screen.until(lambda: screen.pixel(m, 5, 5) == screen.D_DESKTOP, 10)
            time.sleep(1)               # (The tune: half a second.)
            if turn == 1:
                screen.settings_item(m, screen.SOUNDS_Y)
                time.sleep(0.3)
            out = screen.leave_desk(m, start)
            time.sleep(1)
            check(f"desk, {('sounds on', 'turned off', 'off')[turn]}: started, left",
                  shown and "exited" not in out, out)
        out = m.command("cat /desk.txt") or ""
        check("desk: Turn sounds off, kept", "sounds off\n" in out, out)
    finally:
        m.stop()
    values = samples(wav)
    parts = sounds(values, gap=RATE // 200)     # (Each tune's last buffer
    lengths = [(b - a) * 1000 / RATE for a, b in parts]     # ends in silence.)
    check("desk: three tunes, 470 ms each, then nothing",
          len(parts) == 3 and all(abs(n - 470) < 10 for n in lengths),
          f"{[round(n) for n in lengths]}")
    for k, ((a, _), notes) in enumerate(zip(parts, ([523, 659, 784, 1047],
                                                    [1047, 784, 659, 523],
                                                    [523, 659, 784, 1047]))):
        for n, hz in enumerate(notes):
            at = n * 90
            part = values[a + (at + 10) * RATE // 1000:a + (at + 80) * RATE // 1000]
            heard = pitch(part)
            check(f"  tune {k + 1}: {hz} Hz at {at} ms", abs(heard - hz) < hz * 0.03,
                  f"{heard:.1f} Hz")


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_sound_")
    try:
        image = os.path.join(tmp, "disk.img")
        subprocess.check_call([sys.executable, MKFS, "--new", image, KERNEL] + PROGRAMS,
                              stdout=subprocess.DEVNULL)
        m = Machine(image)                      # No card.
        try:
            check("no card: said at boot",
                  "Sound: none (make screen adds one)" in (m.boot_text or ""), m.boot_text)
            out = m.command("wave") or ""
            check("no card: wave says so", "wave: no sound card" in out, out)
            out = m.command("beep") or ""
            check("no card: beep too", "beep: no sound card" in out, out)
        finally:
            m.stop()

        wav = os.path.join(tmp, "heard.wav")
        m = Machine(image, sound=wav)
        try:
            check("a card: found at boot",
                  "Sound: virtio-sound, 44100 Hz, 16 bits, one channel" in (m.boot_text or ""),
                  m.boot_text)
            start = time.time()
            out = m.command("wave 440 500")
            took = time.time() - start
            check("wave 440 500: done", out == "", out)
            # (QEMU takes the last buffers into its own, to be heard up to
            # 100 ms later: wave may end that much before 500 ms. Without
            # waiting at all, it would take a few ms.)
            check("wave: it waits for the sound to be played", took >= 0.35, f"{took:.2f} s")
            out = m.command("wave 880 300")
            out2 = m.command("wave 262 300")
            check("two more", out == "" and out2 == "", f"{out!r} {out2!r}")
        finally:
            m.stop()
        values = samples(wav)
        parts = sounds(values)
        length = sum(b - a for a, b in parts) * 1000 / RATE
        check("the file: 1100 ms of sound, all three",      # (QEMU's file
              abs(length - 1100) < 60, f"{length:.0f} ms")  # holds no silence
        if parts:                                           # in between.)
            a = parts[0][0]
            for hz, start, end in ((440, 50, 450), (880, 550, 750), (262, 850, 1050)):
                part = values[a + start * RATE // 1000:a + end * RATE // 1000]
                heard = pitch(part)
                check(f"  {hz} Hz: its pitch", abs(heard - hz) < hz * 0.02, f"{heard:.1f} Hz")
                loud = max(abs(v) for v in part)
                check(f"  {hz} Hz: a quarter as loud as can be", 7800 < loud < 8600, loud)
        tones(tmp, image)
        desk_sounds(tmp)
        wav_files(tmp)
    finally:
        shutil.rmtree(tmp)
    print("all passed" if failed == 0 else f"{failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
