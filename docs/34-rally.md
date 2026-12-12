# Step 34: a game

**Goal:** a game, in Hob, on hobby_os: **rally**, two paddles and a ball.
One player against the computer, or two players at the same keyboard. It
uses only what the last three steps built: the screen, the keys held down,
frames.

**Code:** [`user/rally.hob`](../user/rally.hob) (the game),
[`disk/gfx.hob`](../disk/gfx.hob) (step 33),
[`tests/screen.py`](../tests/screen.py)

## What you'll see

```bash
make screen
```

In the window:

```
hobby> rally
```

The title, `rally.`, with a yellow ball for a full stop. Press 1 to play
against the computer, or 2 for two players.

- **The left paddle** (coral) goes up and down with W and S. With one
  player, the arrows move it too.
- **The right paddle** (turquoise) is the computer's, or the second
  player's, with the arrows.
- **The ball** (yellow, with a short trail) bounces off the walls and the
  paddles. Miss it and the other side scores.
- **The scores** are in the band at the top. First to 7 wins (`rally 3`:
  first to 3). P pauses, Esc quits, and the shell's text comes back with
  the result:

```
hobby> rally
rally: 7 - 4, you win!
hobby>
```

## A game is a loop

Like `sketch`, `rally` runs in frames, 50 a second:

```
while read_keys() {
    if state == PLAY && !paused {
        update();
    }
    draw();
    gfx_flush();
    ... sleep until the next frame
}
```

- `read_keys` takes every key event since the last frame. It keeps which
  keys are down in `held`, and handles the keys that *do* something once:
  1 and 2 on the title, P, Space, Esc.
- `update` moves everything one frame further: the paddles, the ball, and
  what happens when they meet.
- `draw` draws everything, from scratch.

The game is in one of three **states**: `TITLE`, `PLAY`, `OVER`. A key
means something different in each: 1 starts a game on the title and does
nothing during one. Writing the state down, rather than guessing it from
the scores, keeps `read_keys` and `draw` simple: one `if` on `state`.

## Drawing everything, every frame

Step 31's console redraws only the lines that changed. A game could do the
same: erase the ball where it was, draw it where it is. But step 33
measured it: clearing the whole screen takes 3 ms, and a flush of all of
it less than 1 ms. Out of 20 ms a frame, that's cheap, and it makes
drawing trivial: no "where was it?", no leftovers when two things
overlap. The banner draws over the court, the ball draws over the middle
line, and nothing needs to be repaired afterwards.

## Moving: pixels per frame

Positions are in pixels, and speeds in **pixels per frame**: the ball's
`ball_dx` and `ball_dy`. Each frame:

```
ball_x += ball_dx;
ball_y += ball_dy;
```

A frame is 20 ms whatever happens (the loop sleeps what's left of it), so
6 pixels a frame is 300 pixels a second, on any computer.

**The walls**: if the ball went past one, it bounces back by as much as it
went past, and its vertical speed changes sign:

```
if ball_y < top {
    ball_y = 2 * top - ball_y;
    ball_dy = -ball_dy;
}
```

## Hitting a paddle

The ball moves in jumps, up to 15 pixels. It's never exactly *at* the
paddle. So the test is: did it cross the paddle's face in this frame, and
is it level with the paddle?

```
if ball_dx < 0 && old_x >= left_x + PADDLE_W && ball_x < left_x + PADDLE_W
    && ball_y + BALL > left_y && ball_y < left_y + PADDLE_H {
```

Checking "is the ball inside the paddle?" instead would miss a fast ball:
in one frame it could jump from in front of the paddle to behind it, and
never be inside. That's called **tunnelling**. Here it can't happen, but
only because of a limit: the ball's top speed, 15 pixels a frame, is less
than a paddle's width plus the ball's (16 + 14). `old_x` makes sure it
came from the front: a paddle moving onto a ball that's already behind it
doesn't send it back.

Then **where** it hit decides where it goes:

```
ball_dy = (ball_y + BALL / 2 - (paddle_y + PADDLE_H / 2)) / 6;
```

Near the paddle's middle, `ball_dy` is close to 0: almost straight. Near an
end, up to 9: steep. That's what makes the game a game: you aim with the
part of the paddle you hit with. Each hit also adds 1 to the horizontal
speed, up to 15, so a long rally gets faster and faster.

## The computer

A computer that always reached the ball would be no fun. This one plays
by three rules:

1. It moves at 5 pixels a frame. The players' paddles move at 9.
2. It only follows the ball once the ball is coming towards it, in its
   half. Otherwise, it goes back to the middle.
3. It aims at where the ball *is*, not where it will be.

```
fn computer_target() -> i64 {
    if ball_dx > 0 && serve_wait == 0 && ball_x > screen_width / 2 {
        return ball_y + BALL / 2;
    }
    return (top + bottom) / 2;
}
```

A slow, straight ball, it always gets. A steep one goes up or down faster
than it can follow (9 pixels a frame, against its 5). And once a rally has
sped the ball up, it has less time to get there. Hit with the ends of your
paddle.

## Random numbers

The serve goes up or down, at a speed from 2 to 5. A computer has no dice:
`random` is a **linear congruential generator**, one of the oldest tricks:

```
seed = seed * 6364136223846793005 + 1442695040888963407;
return ((seed >> 33) & 0x7fffffff) % n;
```

Each number comes from the previous one, wrapping around 64 bits (Hob's
integers wrap, by definition), and the sequence looks random enough for a
game. Its low bits are the least random, so it uses the top ones. The
first seed is the time since boot, in milliseconds: different each time
you play.

## A trail, and a colour in between

The ball leaves a short trail: its last 4 places, smaller and darker. The
colours in between the ball's and the court's are mixed, red with red,
green with green, blue with blue:

```
fn mix(a: u32, b: u32, part: i64, whole: i64) -> u32 {
    result: i64 = 0;
    for i: i64 in 0..3 {
        shift: i64 = i * 8;
        from_a: i64 = (a as i64 >> shift) & 255;
        from_b: i64 = (b as i64 >> shift) & 255;
        result |= (from_a * part + from_b * (whole - part)) / whole << shift;
    }
    return result as u32;
}
```

## Testing a game

`tests/screen.py` plays too. It reads pixels, as for `sketch`, and finds a
paddle by going down its column until the paddle's colour starts
(`paddle_top`). It checks the title, the paddles in the middle at the
start, W moving the left one up, a whole two-player game (`rally 1`, first
to one point: the left paddle waits at the top, the right one in the
middle, and someone misses), the result on the serial port, the computer
moving its paddle, and the arrows with one player.

That found a bug in the tests' own tools. `screenshot()` read QEMU's PPM
file by splitting its header on spaces, and the first pixel of `rally`'s
band is `0x0b1826`, whose first byte, 11, counts as a space (a vertical
tab) for Python. It was eaten, and the picture came out one byte short.
Now the pixels are the file's last width × height × 3 bytes.

## The cost

| | |
|---|---|
| `rally.hob` | 440 lines |
| `rally` | 14,268 bytes |
| the kernel | unchanged: everything here is a program |
| a frame | about 5 ms of drawing, out of 20 |

## Try it

```bash
make screen
```

```
hobby> rally
```

Then change it, from inside hobby_os: `edit rally.hob`, make the ball
bigger (`BALL`) or the computer faster (`CPU_SPEED`), `hobc rally.hob`,
`rally`.

### Exercises

- **A smarter computer**: make it predict where the ball will cross its
  side, bounces included, and go there. Then make it miss on purpose,
  sometimes, so you can still win.
- **Serve with a key**: the player who lost the point serves, with Space
  or Enter, instead of waiting.
- **Two balls**: after 5 hits in a rally, a second ball. What do `update`
  and `draw` need for that?
- **Spin**: give the ball a little of the paddle's speed. A paddle going
  up when it hits sends the ball more up.
- **Sound**: QEMU has a virtio sound device. What would a driver for it
  need that the GPU's didn't?

## Next

hobby_os started as a few lines of assembly printing to a serial port.
It now has a compiler for its own language, rebuilds itself from its own
source, and runs a game on a screen, typed at on a keyboard, every line
of it written here. Where to go from there is yours: the exercises of each
lesson are a start.
