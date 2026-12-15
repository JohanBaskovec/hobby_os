# Step 143: a WAV player

**Goal:** play sound files. `play` reads a WAV file and plays it;
Files opens a `.wav` with it, in a Terminal.

```
hobby> play chime.wav
chime.wav: 22050 Hz, 16 bits, one channel, 1.40 s
```

The disk has `chime.wav` now: four bells, a chord going up, made by
`tools/chime.py` as `tools/picture.py` draws `hills.bmp` (step 128).

## A WAV file

A WAV file is a RIFF file: a header, `RIFF`, its length and `WAVE`,
then chunks, each a 4-letter name, a length, and that many bytes (and
one more if it's odd: chunks start on even bytes).

```
RIFF ....WAVE
fmt  16 bytes   1 (plain samples, PCM), channels, samples a second,
                bytes a second, bytes a frame, bits a sample
data n bytes    the samples: frame after frame, each channel's in turn
```

Other chunks may come between (`LIST`, the song's name...): `play`
skips what it doesn't know. `fmt ` must come before `data`. A format
other than 1 is compressed: `play` says so, and plays nothing.

## The card's samples, from the file's

The card plays 44100 samples a second, 16 bits, one channel (step
141). A file may be anything else: 8000 a second (a telephone), 22050,
48000 (a film); 8 bits; two channels. `play` changes each, as it goes:

- **8 bits** are unsigned, 128 the middle: `(b - 128) << 8` is the same
  sound in 16.
- **Two channels**, left and right: their average. Both the same, it's
  that sound; one only on the left, it's half as loud. (More: the
  average of all.)
- **Another rate**: our sample k is at `k * rate / 44100` of the file's
  frames: between frame i and i + 1, a part of the way. It's that far
  along the line between them:

```
fn sample_at(w: *Wav, k: i64) -> i64 {
    p: i64 = k * w.rate;
    i: i64 = p / RATE;
    part: i64 = p % RATE;
    a: i64 = frame_value(w, i);
    if part == 0 {
        return a;
    }
    b: i64 = frame_value(w, i + 1);
    return a + (b - a) * part / RATE;
}
```

In integers: `p` counts in 44100ths of a frame. Lines between the
points aren't the curve the sound made, and a file at a rate below
ours gets a little roughness above its highest pitch; at 22050 it's
past 11 kHz, quiet. Better resamplers use more of the file's samples
around each one (a windowed sinc); for a beep or a chime, the line
does.

The file is read whole (`read_file`): a disk of a few megabytes holds
no long songs. The samples are made 2048 at a time and given to the
kernel, which waits while the card's buffers are full: the program
keeps pace with the sound. At the end it waits for `sound_left` to be 0,
as `wave` does.

## In Files

A double click on a `.wav` opens a Terminal that runs `play` on it:
`terminal play /chime.wav`. It says what the file is, plays it, and the
Terminal's prompt comes back when it's heard.

## The tests

`tests/sound.py` makes WAV files: `low.wav`, 22050 a second, 8 bits,
two channels (600 Hz, as loud as 96 on the left, 32 on the right);
`high.wav`, 48000 a second, 16 bits, one channel (1000 Hz, 8000 loud).
`play` says what each is; what the card played has each pitch (within
2%) and its loudness (the channels' average for `low.wav`: 64, so
16384). `play note.txt`: "not a WAV file"; a file that isn't there:
"can't read". And `chime.wav`, the disk's: 1.40 s, its loudest about
12000.

## What's next

Step 144: sounds in Rally, and in desk.
