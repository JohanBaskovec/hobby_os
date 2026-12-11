# Step 33: graphics for programs

**Goal:** a program draws on the screen itself, pixel by pixel, and gets
the keys as they go down and up. Three system calls, a graphics library in
Hob, `gfx.hob`, and a first program that uses them: `sketch`, which draws
with the arrow keys.

**Code:** [`src/display.s`](../src/display.s) (the three system calls),
[`src/virtio.hob`](../src/virtio.hob) (key events),
[`src/vm.s`](../src/vm.s) and [`src/proc.s`](../src/proc.s) (a page that
isn't the program's), [`src/screen.hob`](../src/screen.hob)
(`screen_present`), [`disk/gfx.hob`](../disk/gfx.hob) (the library),
[`user/sketch.hob`](../user/sketch.hob) (the program),
[`tests/screen.py`](../tests/screen.py)

## What you'll see

```bash
make screen
```

In the window:

```
hobby> sketch
```

The screen turns into a sheet of paper, with a dark blue bar at the top.
Hold an arrow key: a line follows. Hold two: it goes diagonally. Space
changes the colour (the square at the top right shows which), C clears
the page, Esc quits, and the shell's text is back, as it was.

## A program draws

Until now a program could only send characters, and the kernel drew them.
For a game, that's not enough: it wants pixels. There are two ways to give
a program the screen:

- **It sends the kernel what to draw**: "a rectangle here, this colour".
  A system call for each, and the kernel decides what's allowed.
- **It gets the pixels themselves**, in its own memory, and draws there
  as it likes. Then it says which part changed, and the kernel tells the
  GPU.

The second is simpler and faster: drawing is just stores into memory, no
system call at all. The kernel only has to put the framebuffer into the
program's page table. That's what virtual memory is for (step 13).

## Three system calls

| a7 | name | arguments | result |
|---|---|---|---|
| 9 | `screen` | `info`: 3 numbers to fill in | 0; -1 no screen, -2 taken, -6 bad address |
| 10 | `flush` | x, y, width, height | 0; -1 if not the program's screen |
| 11 | `key_event` | - | +code (a key went down), -code (up), 0 (none) |

**`screen`** maps the framebuffer's 768 pages into the program at
`0x60000000`, and writes there the address, the width and the height. That
address is above the program's heap: `sbrk` never grows it past
`HEAP_LIMIT`, `0x60000000`, and the stack starts at `0x7ffc0000`, so
there's room for 3 MiB in between. The pages are readable, writable and
`U`, the program's to touch. From then on, `screen[y * 1024 + x] =
0xff0000` is a red pixel.

Only one program at a time can have the screen: a second one gets -2.
The text console stops drawing (`screen_graphics`, from step 31: it keeps
its text, for later), and the keyboard's keys go to the program.

**`flush`** sends a rectangle of the framebuffer to the GPU (the
`TRANSFER` and `FLUSH` commands of step 31). The rectangle is the
program's: any four numbers at all. `screen_present`, in `screen.hob`,
brings them within the screen first. Careful: `x + width` can overflow
when `x` is huge, so `x` is clamped to `[-1024, 1024]` and the width to
`[0, 1024]` before they're added.

**`key_event`** gives the next key event. A game needs this: a character
says "someone typed a", once, but a game wants to know that the up arrow
is *held*, for as long as it is. So, while a program has the screen,
`kbd_event` doesn't make characters: it puts `+code` or `-code` into a
ring of 64 events, and `key_event` takes them out, without waiting (a
game can't wait: the ball keeps moving). The codes are the keyboard's: 30
is the A key, with or without Shift. The repeats of a key held down are
left out: the program knows it's still down. Ctrl-C still works: it's
caught before the ring and goes to `console_input`, which stops the
program.

## A page that isn't the program's

When a program ends, `vm_free_user` frees every page marked `U` in its
page table: its code, its heap, its stack. The framebuffer's pages are
marked `U` too. Freeing them would hand the screen's memory out again as a
program's heap, while the GPU still shows it!

A page table entry has two bits that the processor ignores, kept for the
operating system: bits 8 and 9, called RSW. Bit 8 is now `PTE_SHARED`,
"the program uses this page, but doesn't own it", and `vm_free_user`
leaves those pages alone. It still frees the page tables that point to
them: those are the program's.

## Giving the screen back

However a program ends (it returns, it crashes, Ctrl-C, `kill`), it goes
through `proc_exit`. There, `display_release` checks whether it had the
screen. If so, the console gets it back: `screen_graphics(false)` and a
flush redraw all its text, and the keys go back to being characters.

While the program had the screen, what anyone printed went into the
console's text, unseen, and shows now. That's why the text console keeps
its own text instead of reading it back from the pixels.

## gfx.hob: a library

`disk/gfx.hob` is imported like `std.hob`:

```
import "std";
import "gfx";

fn main() -> i64 {
    if !gfx_open() {
        print("No screen: try make screen.\n");
        return 1;
    }
    gfx_clear(0x101820);
    gfx_rect(100, 100, 200, 50, 0xe63946);
    gfx_text(100, 200, "Hello!", 0xf4f0e6, 4);
    gfx_flush();
    while gfx_key() != KEY_ESC {
        sleep(20);
    }
    return 0;
}
```

| | |
|---|---|
| `gfx_open() -> bool` | take the screen; sets `screen`, `screen_width`, `screen_height` |
| `gfx_clear(color)` | the whole screen |
| `gfx_rect(x, y, w, h, color)` | a rectangle; what's outside the screen is left out |
| `gfx_text(x, y, text, color, scale)` | characters, each pixel `scale` × `scale` |
| `gfx_text_width(text, scale) -> i64` | how wide that is |
| `gfx_flush()`, `gfx_flush_rect(x, y, w, h)` | show it |
| `gfx_key() -> i64` | the next key event |
| `KEY_ESC`, `KEY_SPACE`, `KEY_UP`, `KEY_A`... | the codes |

It needs its own copy of the font: the kernel's is in the kernel's memory,
not the program's. It's the same font, packed into strings: each row of a
character is one character, `'0'` plus its 5 bits. `'0'` is an empty row,
`'O'` (`'0'` + 31) a full one. Those 32 characters, from `'0'` to `'O'`,
need no escaping in a string.

```
gfx_font[2] = ">ACEIA>04<4444>0>A1248O0...";  // 01234567
```

`'>'` is `'0'` + 14, binary `01110`: the top of the 0.

## Frames

`sketch` is built like a game. About 50 times a second, it:

1. reads every key event since the last frame, and keeps, in `held`,
   which keys are down;
2. moves the pen 3 pixels for each arrow held;
3. draws the pen, and flushes only the rectangle that changed;
4. sleeps until the next frame.

```
next += FRAME_MS;
wait: i64 = next - uptime();
if wait > 0 {
    sleep(wait);
}
```

Sleeping a fixed 20 ms would make each frame 20 ms *plus* the time spent
drawing. Aiming at the next frame's time keeps the pace steady, whatever
the drawing costs.

## Testing pixels

`tests/screen.py` now reads pixels too. It starts `sketch` with the
keyboard, checks the bar's colour, the paper, and the pen; holds the right
arrow for 0.4 s (`key("right")`, then `key("right", down=False)`) and
checks that the line reaches 30 pixels further; checks Space, C, Esc and
that the shell's text is back, and the keys are characters again; then
Ctrl-C, and one program at a time (`sketch &` has the screen: a second
`sketch` can't take it, until `kill`). A compiler test,
`tests/programs/no_screen.hob`, checks the system calls on a machine
without a screen.

## The cost

| | |
|---|---|
| the kernel | 45,088 → 49,184 bytes |
| `sketch` | 8,676 bytes |
| clearing the whole screen, in Hob | 3 ms |
| a flush of the whole screen | less than 1 ms |
| a 16 × 16 rectangle and its flush | 0.06 ms |

A game can redraw everything at each frame, and still sleep most of the
time.

## Try it

```bash
make screen
```

```
hobby> sketch
```

Then write your own: `edit pic.hob`, type the example above, `hobc
pic.hob`, `pic`.

### Exercises

- **A mouse**: QEMU has a virtio tablet too (`-device
  virtio-tablet-device`): device 18 again, with `EV_ABS` events, the
  pointer's position. Find it, and make `sketch` draw where you click.
- **Save the picture**: the pixels are in memory. Write them to a file,
  as a PPM (the format `screendump` uses): a short header, then 3 bytes a
  pixel. `tools/machine.py` can read it.
- **Double buffering**: draw into a buffer of your own (`alloc`), then
  copy it to the screen in one go. Why would a game want that? (Hint: a
  flush might come in the middle of your drawing.)
- **A faster rectangle**: `gfx_rect` checks every index. Time it, then try
  writing 2 pixels at a time with a `*u64`.
- **A program that crashes**: what does the screen show when a program
  with the screen crashes? Try it, with an index out of bounds.

## Next

Everything a game needs: a screen, keys held down, frames. Next, a game:
two paddles and a ball.
