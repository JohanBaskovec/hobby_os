# Step 195: a tune editor

The sound card (step 141) can play tones (step 142), and `beep` plays a
tune given as numbers: `beep 262 200 330 200 392 400`. That's a tune for
a computer, not for a person. **tunes** is one for people: a grid, the
steps of the tune across, the notes up, and a click puts a note in a
step.

```
C6 |
B5 |
...
G4 |        #
F4 |
E4 |     #
D4 |
C4 |  #
     1  2  3  4  5 ...                 32 steps
```

```
click, or Space     a note in a step (again: taken out)
arrows              the square outlined
P                   play, or stop
+  -                faster, slower
C                   clear
S                   save
Esc                 quit
```

## The notes

Two octaves of a piano's white keys, C4 (middle C) to C6: 15 notes,
which are enough for most simple tunes and can't sound wrong together,
since they're all from the scale of C major. Each has its frequency in a
table:

```
C4  262 Hz     C5  523 Hz     C6  1047 Hz
```

An octave up is twice the frequency; a semitone is the twelfth root of
2, about 1.0595 times more. Between C and D there are two semitones, so
D4 is 262 x 1.0595^2 = 294 Hz.

Each note's row has a colour, the same an octave apart: all the Cs red,
all the Gs green. The Cs' rows are a little lighter, to find your way,
and every fourth step too: the beats.

## One note a step

A tone is one frequency at a time: the kernel plays the tones it's
asked for one after the other (step 142). So a step holds one note or
none, `tune[step]`: 0 to 14, or -1 for a rest. A click on a step that
has another note moves it to the one clicked.

## Playing in time

`tone(hz, ms)` returns at once, and the kernel plays the tones in order.
So tunes could give all 32 at once and let the kernel play them. But
then it couldn't show *where* it's playing, and P couldn't stop it: the
tones would be queued in the kernel, out of the program's hands.

Instead, the program keeps time itself. Its frames are short (10 ms);
each one asks whether the next step's time has come:

```
if playing && uptime() >= play_next:
    the next step: tone(its note, tempo - tempo / 8)
    play_next += tempo
```

The note lasts seven eighths of the step, so two of the same note one
after the other are heard as two, with a short gap between them.
`play_next` grows by exactly a step each time, not from when the frame
happened to run: a late frame doesn't make the rest of the tune late.

The column being played is lit, and the bar says `playing: step 5 of
32`. P again stops at once: only one note is ever waiting in the kernel.

## The file

S saves the tune as text:

```
tempo 200
C4 E4 G4 C5 . G4 E4 .  D4 F4 A4 D5 . A4 F4 .  ...
```

`tempo` is a step's length in milliseconds (200: five steps a second);
then a word for each step, the note's name or `.` for a rest, 8 to a
group. It can be read, and written in the Editor too: `tunes song.txt`
opens it. A word it doesn't know is a rest; a file with fewer than 32
words leaves the rest as rests.

The bar's text comes from `Format` (step 186):

```
tune.txt     200 ms a step     C5 4
```

the file, the tempo, and the square outlined: its note and step.

## Trying it

Start, Programs, Tunes; or

```
sh> tunes
```

Click C4, E4, G4, C5 in the first four steps, then P.

## What's next

Step 196: a screensaver.
