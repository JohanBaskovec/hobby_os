# Step 142: tones, and the first beep

**Goal:** a program beeps without making samples. It asks the kernel
for a tone, a pitch and a length, and goes on at once; the kernel makes
the tone's samples as the sound card needs them.

```
hobby> beep
hobby> beep 262 200 0 100 392 400
```

The first is the beep: 880 Hz, 120 ms. The second a tune: a pitch, then
a length, for each note; 0 Hz is a rest. The prompt comes back at once,
while the notes play. `beep -w` waits until they're heard.

In a Terminal, the bell rings: the character 7, BEL, beeps, as it does
in terminals since the teleprinters' bell.

## The system call

```
fn tone(hz: i64, ms: i64) -> i64      // SYS_TONE, 44
fn beep() -> i64                      // tone(880, 120)
```

The kernel keeps 16 notes waiting, in a ring in the sound card's state:
a pitch, and a length in samples. A 17th waits for room, as
`sound_write` waits for a free buffer (step 141): a long tune still
plays in order. `sound_left` counts the tones still to make too, so
`beep -w` waits as `wave` does.

## Making a tone, in the kernel

The timer's `sound_tick` (step 141) now fills the free buffers with the
tones' samples too, and sends them (`snd_tones`); `tone` does it once
at once, not to wait for the next tick. A program's own samples come
first: while one is putting them in a buffer, the tones wait.

A tone's wave isn't `sin`: the kernel doesn't use the float registers
(only the programs' are saved and restored, step 72), and its parts
can't have tables (no globals). So each half of the wave is a
parabola, `4t(1 - t)` for t from 0 to 1, in integers:

```
        t: i64 = (s.phase >> 16) & 0x7fff;     // In its half turn: 0..32767,
        v = t * (32768 - t) >> 13;              // up to 32767, the parabola:
        v = v * TONE_LOUDNESS >> 15;            // as loud as it should be,
        if s.phase & 0x80000000 != 0 {          // under 0 the second half.
            v = -v;
        }
```

It's 5.6% off sin's curve where it's furthest: some of the next odd
harmonics, quietly. The ear hears the same note.

`phase` is where the wave is in its turn: 32 bits for a whole one. Each
sample moves it on by `hz * 2^32 / 44100`; at 440 Hz, 440 turns a
second. A pitch that doesn't divide 44100 evenly still comes out right
on average: the fraction stays in `phase`, a little each sample.

A sound that starts at full strength clicks: the cone jumps. So each
tone rises over its first 2 ms (88 samples), and falls over its last.

## The tests

`tests/sound.py`, with a second machine: `beep 440 1000` ends in less
than 0.8 s, before its sound has played; `beep -w 523 200 0 100 784 200`
then takes at least 0.5 s. The file holds 1500 ms from the first note
to the last: 440 Hz for a second, 523 Hz, 100 ms of silence (a rest is
played: zeros), 784 Hz; each pitch within 2%, each about 8192 loud.
Without a card, `beep` says so.

## What's next

Step 143: a WAV player. Sound files hold samples at other rates, in
two channels, in 8 bits: `play` turns them into the card's.
