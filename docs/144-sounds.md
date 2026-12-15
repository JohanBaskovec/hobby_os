# Step 144: sounds in Rally and desk

**Goal:** the programs we have make sounds. Rally ticks off the walls
and the paddles and plays a tune at the end of a game. desk plays one
when it starts and when it ends, and dings when a dialog opens. A new
Settings item turns desk's sounds off.

No new system call: `tone` (step 142) is all they need. The kernel
plays the notes while the program goes on, so a game doesn't stop for a
sound, and a tune queued just before `exit` is still heard.

## Rally

Four sounds, each a tone where something happens in `update`:

| what                  | tone               |
|-----------------------|--------------------|
| the ball off a wall   | 330 Hz, 25 ms      |
| the ball off a paddle | 660 Hz, 35 ms      |
| a point               | 196 Hz, 250 ms     |
| the game is over      | a rest, then a tune|

```
if ball_y < top {
    ball_y = 2 * top - ball_y;
    ball_dy = -ball_dy;
    _ = tone(WALL_HZ, 25);
}
```

A paddle's tone is an octave above a wall's (twice the frequency), so
the two sound like one family: a game's rhythm, tick, tock. The point's
is lower and longer: something changed.

At the end, `tune` waits 150 ms (`tone(0, 150)`: a rest, step 142),
then plays C E G, going up, for a win, and G E C, going down, when the
computer won. A rest is a note too: it keeps its place in the queue, so
the tune starts after the point's tone and a little silence.

Rally ignores what `tone` returns. With no sound card it's an error
(-25), and the game is the same, silent.

## desk

desk's sounds go through `play`, which asks Settings first:

```
fn play(hz: i64, ms: i64) {
    if !quiet {
        _ = tone(hz, ms);
    }
}
```

- **Starting:** C E G C, up an octave, once the settings are read
  (before that, `quiet` isn't known yet).
- **Back to the shell:** the same notes, down. desk queues them and
  exits at once. The kernel plays them after it's gone: the notes are
  in the kernel's ring (step 142), not in desk's memory.
- **A dialog** (Not Responding, Program Ended): a ding, B then a lower
  G.
- **Files dropped on the Trash:** a low thud, if at least one was
  moved.

## Turn sounds off

Settings has a new item under Bigger text. Like Keep window places and
Bigger text, it says what it will do: "Turn sounds off", then "Turn
sounds on". Its icon is a speaker, with waves, or with a red cross when
the sounds are off.

```
} else if action == DO_SOUNDS {
    quiet = !quiet;
    keep_label();
    save_settings();
    play(784, 80);
```

Turned on, it plays a note at once: you hear that it worked. Turned off,
`play` is silent already.

`/desk.txt` keeps it as a line, `sounds off`, written only when they
are off, as `text big` is only written for bigger text. A file from
before this step has no such line: the sounds are on.

The Settings menu is one item taller now. It opens upwards from the
taskbar, so every item is 22 pixels higher than before: the tests that
click them (`tests/screen.py`) changed their numbers.

## A gap, found

The test below heard something wrong: the start tune's notes were each
in place, but between C and E there were 10 ms of silence. Step 142's
`snd_tones` fills every free buffer with the tones queued, at once. desk
queues the tune with four system calls; the first one finds only C
queued, 90 ms of it: 4.5 buffers. The fifth buffer got C's last 10 ms,
then silence, as the queue was empty, and went to the card. E came a
moment later, after it.

The kernel can't know if more notes will come; it can wait a little to
see. Now a buffer that the notes queued can't fill is kept back while
the card still has more than one buffer to play:

```
if tones_left(s) < SOUND_PERIOD / 2 && snd_busy(s) > SOUND_PERIOD {
    return;
}
```

The timer calls `snd_tones` again at each tick; when the card is down
to its last buffer, the part is sent, with its silence: the sound ends
there. A short beep alone, less than a buffer, goes at once: the card
has nothing else.

## The test

`tests/sound.py` starts desk three times on a machine with a screen
and a sound card. First as it is: a tune when it starts, the other one
when it leaves. Then again: the tune; Turn sounds off; and leave:
nothing. Then once more: `/desk.txt` says `sounds off`, and nothing at
all.

QEMU's WAV holds what the card played and nothing between (step 141):
three tunes, each 470 ms, each ended by the silence in its last buffer.
The test finds them by that silence and measures each note's pitch
where it should be, from its tune's start.

Rally's sounds aren't tested: they come from a game played by hand.
Play it with `make screen`, with your speakers on.

## What's next

Step 145: right-click menus, on the desktop, its icons, the windows,
and in the programs.
