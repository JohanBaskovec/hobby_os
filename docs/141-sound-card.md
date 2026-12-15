# Step 141: a sound card

**Goal:** hobby_os makes a sound. QEMU has a virtio sound card; the
kernel finds it, starts its stream out, and a system call gives it
samples to play. `wave` plays a sine wave:

```
hobby> wave 440 500
```

is half a second of an A, 440 Hz.

## Sound, as numbers

A speaker's cone moves back and forth; a sound card moves it to where
each sample says, many times a second. Ours: 44100 samples a second
(what CDs use: more than twice the highest pitch we hear, about 20000
Hz), each a 16-bit number from -32768 to 32767, one channel. A second
of sound is 88200 bytes.

A sine wave is the purest tone: sample n is `sin(n * 2 * PI * hz /
44100)`, times how loud. `wave` makes them itself, a quarter as loud as
can be (8192), with a `sin` that math.hob has now: the angle brought
between -PI/2 and PI/2, then the first eleven terms of its series,
`x - x^3/3! + x^5/5! - ...`.

## The card

virtio's sound card (device 25) has streams: one out, to the speakers,
one in, from a microphone; and four queues: requests (0), events (1),
samples out (2) and samples in (3). We give it two queues, requests and
samples out, and four requests at boot, each answered with a status,
0x8000 for OK, as the GPU's commands (step 31) are:

| Request          | What it says |
|------------------|--------------|
| `PCM_INFO`       | what are your streams? One at a time: which way it goes |
| `PCM_SET_PARAMS` | the stream out: 16 bits, one channel, 44100 a second; buffers of 1764 bytes |
| `PCM_PREPARE`    | get ready |
| `PCM_START`      | play |

The formats and rates are numbers of the card's: 16 bits signed is 5,
44100 a second is 6.

From then on the card plays whatever buffers come in queue 2. A buffer
is three descriptors: the stream's number (the card reads it), the
samples (it reads them), and a status (it writes it). The card gives a
buffer back when it has *played* it, not when it has read it: at the
pace of the sound. That's what makes the rest simple.

## Buffers

The kernel has 5 buffers, a page each, of 20 ms (882 samples, 1764
bytes): 15 descriptors of the queue's 16, set up once at boot, never
changed. Buffer i is descriptors 3i, 3i + 1 and 3i + 2; when the card
gives back chain 3i, buffer i is free again.

`sound_put` copies a program's samples into the free buffers; a full
one goes to the card at once. When all five are the card's, it takes no
more: 100 ms of sound are waiting to be heard.

`sound_tick`, from the timer, 100 times a second, takes back the
buffers played. And the buffer being filled, if it's only part full: a
program's last samples rarely fill a buffer. If nothing more has come
for 2 ticks and the card has nothing left to play, it's sent as it is,
the rest silence.

## The system call

`sound_write(samples)` (SYS_SOUND, 43) returns once all the samples are
in buffers. With no buffer free it sleeps 10 ms, and tries again: a
buffer plays in 20. So a program can't get further than 100 ms ahead of
what's heard, and `wave` makes its samples 2048 at a time, without a
second's worth in memory. `sound_left()` (the same call, no samples)
says how many bytes are still to play: `wave` waits until it's 0, so
that the shell's prompt comes back when the sound ends.

Without a card: error -25, "no sound card".

## In QEMU

`make screen` adds a sound card in the sixth virtio slot, with
`AUDIO` to say where its sound goes: on Linux, `make screen AUDIO=pa`
(or `alsa`, `pipewire`); on a Mac, `AUDIO=coreaudio`. By default, into
a file, `build/sound.wav`, that any player plays.

The tests use that file: QEMU's `-audiodev wav` writes what the card
plays. QEMU only writes what's played: between two `wave`s, the card has
nothing, and the file has no silence; three sounds of 500, 300 and 300
ms are 1100 ms, back to back. And a file of one channel would be twice
as loud as what the card was given: QEMU's mixer works in two channels,
and adds them up for one. The test's file has two, the same, and reads
the left.

## The tests

`tests/sound.py`: without a card, the boot says `Sound: none`, and
`wave` says `no sound card`. With one, the boot says `Sound:
virtio-sound, 44100 Hz, 16 bits, one channel`; `wave 440 500` takes at
least 0.45 seconds (it waits for the sound); then `wave 880 300` and
`wave 262 300`. The file holds 1100 ms of sound; in each one's part,
its pitch (how often it crosses zero, going up, in a second) is within
2% of what was asked, and its loudest sample is about 8192.

`tests/programs/float_math.hob` checks `sin` and `cos`: `sin(PI / 6)`
is 0.5, `cos(1)` 0.540302306.

## What's next

Step 142: tones. A program shouldn't have to make samples to beep: a
system call asks the kernel for a tone, a pitch and a length, and the
kernel makes it, while the program goes on.
