# Step 108: sketch and rally in windows

**Goal:** sketch (step 33) and rally (step 34) took the whole screen:
started from desk, they would fight it for the screen. Now Start,
Programs, **Sketch** and **Rally** run them in windows, next to the
others. From the shell, they still take the whole screen. It's the same
programs, with only a few lines changed in each.

## Two ways to draw

The two kinds of programs are built differently:

| | sketch, rally | the Editor, Files |
|---|---|---|
| runs | in **frames**, 50 a second, whether anything happened or not | when an **event** comes, then waits |
| input | `gfx_key`: every key down *and up*; `gfx_mouse`: where the pointer is | desk's events: keys typed, presses, drags |
| draws | on the screen: `screen`, `screen_width` | on its window's pixels |
| shows | `gfx_flush`, `gfx_flush_damage` | `window_show` |

Drawing is the easy part. Since step 99, gfx.hob draws on any memory:
`window_draw_on(win)` makes the window's pixels the "screen", and
`screen_width` and `screen_height` the window's inside. All of sketch's
and rally's drawing works there unchanged. rally's court is as wide as
`screen_width`, and sketch's bar is too.

Input is the hard part, and so is showing what was drawn. So window.hob
has a layer that gives a frame program what it had on the screen.

## Frames, in window.hob

```
frame_open(title, x, y, w, h, resizable) -> bool
frame_key() -> i64                  // +code, -code, 0: as gfx_key
frame_mouse() -> (x, y, buttons)    // as gfx_mouse
frame_resized() -> bool             // a new size since last asked
frame_show()                        // as gfx_flush
frame_show_damage()                 // as gfx_flush_damage
frame_pointer_show(x, y)            // the screen's pointer only
frame_pointer_hide()
```

`frame_open` asks `window_start` whether desk started the program. If it
did, it opens a window and draws on it. If not, it calls `gfx_open`.
Each `frame_` function then does one thing or the other:

- **frame_key**, on the screen, is `gfx_key`. In a window, it reads
  desk's events without waiting (`window_wait(0)`) and turns them into
  keys:
  - `EVENT_KEY` is +code and `EVENT_KEY_UP` is -code;
  - a press is `BTN_LEFT`, a release `-BTN_LEFT`, and a press, a drag or
    a release moves the pointer;
  - the close button, or desk's end, is Esc: the program ends the way it
    already does.

  Several events can come in one frame. They wait in a small ring, 64
  keys, and come out one at a time.
- **frame_show_damage** takes the rectangles gfx_damage noted (step 33)
  and sends one `REQUEST_SHOW` for a rectangle around all of them. On the
  screen, each rectangle is flushed on its own. A window's are one
  request, so desk copies once.
- **frame_pointer_show** and **frame_pointer_hide** do nothing in a
  window. gfx's pointer is drawn into the pixels: in a window it would
  be a picture of a pointer that desk then shows, under desk's own.

In sketch, a dozen `gfx_` calls became `frame_` calls. It also has one
new thing: when `frame_resized()` says so, it starts a new page. In
rally, three did: it opens, reads keys and shows its court through
frames.

## Keys let go: EVENT_KEY_UP

rally moves a paddle while W is **held**. sketch draws while an arrow is
held. On the screen, `gfx_key` gives the up of each key as -code. desk's
windows were only told keys going down (`EVENT_KEY`, step 100): enough
for typing, not for a game.

So desk now tells a program when a key goes up: `EVENT_KEY_UP` (9), with
the key's code. It goes to the window where the key went **down**, not
to the window in front. Otherwise, if you hold W and click another
window, rally would never hear W go up, and its paddle would go down
forever. desk keeps `key_window[code]`: the id of the window that got
the key down. The other programs ignore the new event: their event
loops don't know it.

## A game's pace in a window

rally draws all of its court each frame, and `frame_show` sends it all:
900 × 620 pixels, 50 times a second. desk copies them to the screen
(`gfx_copy`) and flushes. The window protocol has no "frame done" reply.
If desk is slower than rally, rally's requests pipe fills and its
`window_show` waits, so the game slows down rather than piling frames
up. That's back-pressure, from a pipe.

## rally's title

rally's title screen had its places written for a 1024 × 768 screen:
`gfx_text(250, 390, ...)`. In a 900 × 620 window, half of it was cut off.
Now they're measured from the court's middle and the screen's centre. On
a 1024 × 768 screen they come to the same numbers as before, so the old
tests don't move:

```
middle: i64 = (top + bottom) / 2;   // (428 on a 1024 x 768 screen)
left: i64 = screen_width / 2 - 262; // (250)
gfx_text(left, middle - 38, "1", BALL_COLOR, 3);
```

## The Programs menu

Two items more: Sketch (a page with a red line) and Rally (a court).
desk's menus held 8 items at most, so now 10. Sketch starts another one
each time. Rally comes to the front if it's running, the way the Editor
does.

## Tests

`tests/screen.py`, `test_games_in_windows`:

- sketch from Programs: its bar in its window, its pen.
- → held half a second: a line. Let go: it stops (it doesn't reach 250
  pixels further), which only works with `EVENT_KEY_UP`.
- Space: the swatch is red. A drag draws.
- Maximized: a new page as big as the window. Esc: it ends, and the
  window goes.
- rally from Programs: its title, the full stop in its place. `2`: the
  paddles in the middle of the window's court. S held: the left paddle
  goes down, and stops when S goes up. Esc: gone.

The full-screen tests of sketch and rally (steps 33, 34, 91, 92) pass
unchanged: from the shell, the frames are gfx's.

## Exercises

- **Pause when not in front**: desk could tell a window it's no longer
  in front (a new event). rally would pause.
- **One flush for all**: desk flushes each `REQUEST_SHOW` on its own. It
  could note them and flush once per frame of its own, as gfx_damage
  does.
- **Resizable rally**: on `frame_resized()`, move the paddles and the
  walls to the new size.

## Next

desk, more patient: Not Responding only after a while, a question before
a program is ended, a notice when one crashes.
