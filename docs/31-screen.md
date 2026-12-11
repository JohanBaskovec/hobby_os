# Step 31: a screen

**Goal:** hobby_os on a monitor. Until now, everything went through the
serial port, to your terminal. `make screen` gives the machine a screen, a
virtio GPU shown in a window, and the kernel draws on it everything it
prints: the boot messages, the shell, the programs, the editor.

**Code:** [`src/virtio.hob`](../src/virtio.hob) (the GPU's driver, in Hob),
[`src/screen.hob`](../src/screen.hob) (a text console, in Hob),
[`src/font.s`](../src/font.s) (the font),
[`src/display.s`](../src/display.s) (the framebuffer, and the glue),
[`tools/machine.py`](../tools/machine.py) (screenshots),
[`tests/screen.py`](../tests/screen.py)

## What you'll see

```bash
make screen
```

QEMU opens a window. The boot messages appear in it, with one new line:

```
hobby_os 0.11 - booted on hart 0
RAM: 128 MiB at 0x0000000080000000, 31462 pages of 4 KiB free
Virtual memory on (Sv39), page tables use 69 pages
Screen: 1024 x 768 pixels (virtio-gpu)
Disk: 2048 KiB (virtio)
File system: HobbyFS, 1120 KiB free

Welcome to hobby_os! Type 'help' to see the commands.

hobby> _
```

They're light grey characters on a very dark blue, in a font drawn for
hobby_os. The terminal shows the same, and you still type there: the
window gets its keyboard in the next step. Type `ls`, `help`, `edit
hello.txt`: everything shows in both places, the editor's status line in
reverse video included.

`make run` is unchanged. Without a GPU, the kernel says
`Screen: none (make screen adds one)` and carries on.

## A GPU, in a virtual machine

A real graphics card has its own memory, the *video memory*, and the
screen shows what's in it. A virtual machine's GPU has no memory of its
own. QEMU's virtio GPU works the other way round: we draw in our own RAM,
then tell the GPU which part changed, and QEMU copies it into the window.

The drawing memory is the **framebuffer**: one number per pixel, row after
row. At 1024 × 768 pixels of 4 bytes, that's 3 MiB. The pixel at (x, y) is
at `framebuffer + (y × 1024 + x) × 4`. In the format we chose
(`B8G8R8X8`), its bytes are blue, green, red, then one unused. Read as a
little-endian 32-bit number, that's `0x00RRGGBB`, the way colours are
written on the web: `0xff0000` is red.

The GPU is a virtio device like the disk: registers, the same start-up
handshake, a queue of requests in RAM. A request is a **command**, a small
structure that starts with a 24-byte header (its type), and gets an
answer, a header whose type says if it worked. Setting up the screen takes
three commands, and showing a change takes two:

| Command | What it says |
|---------|--------------|
| `RESOURCE_CREATE_2D` | "make image 1: 1024 × 768 pixels, B G R X" |
| `RESOURCE_ATTACH_BACKING` | "its pixels are in our memory, at this address, this long" |
| `SET_SCANOUT` | "show image 1 on screen 0" |
| `TRANSFER_TO_HOST_2D` | "copy this rectangle of our memory into image 1" |
| `RESOURCE_FLUSH` | "show this rectangle of image 1 again" |

The image the GPU shows is a copy. Drawing in the framebuffer changes
nothing on the screen until the last two commands. That's
`gpu_update(x, y, w, h)` in `virtio.hob`.

## Finding the devices

QEMU's `virt` board has 8 virtio slots, at 0x10001000, 0x10002000 and so
on. Each one has a device, or nothing. The disk has always been in the
first. `make screen` puts the GPU in the second and the keyboard (step 32)
in the third:

```
-device virtio-gpu-device,bus=virtio-mmio-bus.1
-device virtio-keyboard-device,bus=virtio-mmio-bus.2
```

The driver doesn't count on those positions. `virtio_find` reads each
slot's *device ID*: 2 for a disk, 16 for a GPU, 18 for an input device. It
takes the first one with the ID it wants. `vm.s` now maps the 8 slots'
registers (8 pages) instead of the disk's alone.

## A driver in Hob

The disk's driver is assembly (step 6). The GPU's is Hob, a part of the
kernel compiled by `hobc -k`, as step 30 made possible. Its first half is
what any virtio device needs, written once: `virtio_find`,
`virtio_start` (the handshake), `virtio_submit` (offer a request),
`virtio_take` (take a finished one). Its second half is the GPU's
commands.

The queue is a Hob structure:

```
struct Desc {
    addr: u64,                          // the buffer's physical address
    len: u32,                           // its length
    flags: u16,                         // DESC_F_NEXT, DESC_F_WRITE
    next: u16,                          // the next descriptor in the chain
}

struct Queue {
    desc: [QUEUE_SIZE]Desc,             // offset 0
    avail_flags: u16,                   // 256
    avail_idx: u16,                     // how many requests we've offered
    avail_ring: [QUEUE_SIZE]u16,
    used_flags: u16,                    // 292
    used_idx: u16,                      // how many the device has finished
    used_ring: [QUEUE_SIZE]UsedElem,    // 296
}
```

The device reads and writes these bytes directly in RAM, so the layout has
to be exactly the one the virtio specification gives. Hob lays out a
structure's fields in order, each aligned to its size, as C does (step 15).
So declaring the fields in the specification's order is enough. In
`disk.s`, the same layout is a list of offsets (`Q_AVAIL = 128`...),
computed by hand.

Two things Hob can't do: the `fence` instruction, which keeps the CPU from
reordering the writes the device watches, and writing to the device's
registers at the right size. The first is a one-line assembly function,
`memory_barrier`. The second Hob does, with a pointer of the right type:

```
fn vio_write(base: i64, offset: i64, value: i64) {
    *((base + offset) as *u32) = value as u32;     // sw: 32 bits
}
```

A part of the kernel has no global variables (step 30), so the driver's
state, a `Gpu` structure, lives in `display.s`'s `.bss` as 512 bytes,
and every function gets a pointer to it.

**Spinning, not sleeping.** The disk driver sleeps until the disk's
interrupt. The GPU's driver doesn't wait for an interrupt. After a
command, `virtio_wait` polls the used ring until the GPU has answered,
which takes a few microseconds. It's simpler, and the processor has
nothing better to do in such a short time.

## The framebuffer

The framebuffer is 3 MiB in the kernel's `.bss`:

```
.balign 4096
framebuffer:    .space SCREEN_W * SCREEN_H * 4
```

Why not take it from the page allocator, like everything else since step
4? The GPU wants it in **one piece**: `ATTACH_BACKING` takes a list of
pieces, but a list of 768 pages would be a long one. The allocator hands
out pages one at a time, from a free list, in no particular order. The
`.bss` is one piece by construction, and the kernel's memory is mapped to
itself (step 5), so its address is also its physical address, which is
what the GPU needs.

It costs 768 pages, with or without a GPU: the RAM line now says 31,462
pages free instead of 32,239. And it doesn't make the kernel file any
bigger. The `.bss` isn't in the file, and the kernel clears it at boot.

## A font

To show text, you need a font: a picture of each character. `font.s` has
the 95 printable ASCII characters, 5 pixels wide and 8 tall, written as
binary numbers, so the file shows them:

```
# 'A' (65)
    .byte   0b01110
    .byte   0b10001
    .byte   0b10001
    .byte   0b11111
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b00000
```

Capitals take 7 rows; the 8th is for the tails of g, j, p, q and y. The
font was drawn for hobby_os, one character at a time, in this file. Change
a character there, rebuild, and the screen shows it.

5 × 8 pixels would be tiny on a 1024 × 768 screen. So each pixel of the
font is drawn as a 2 × 2 square, with a column and a row of space around
the character: a **cell** of 12 × 18 pixels. That gives 85 columns and 42
rows, with 2 and 6 pixels left over, which become margins.

## A console: draw later

`uart_putc` sends a character to the serial port, as it always did, then
jumps to `display_putc`, which hands it to `screen_putc`. Every character
the kernel prints reaches the screen.

The simple way would draw each character as it arrives, then send it to the
GPU. That's 216 pixels, two commands and two waits for one character.
Scrolling would move 3 MiB of pixels for every new line at the bottom. `ls`
prints 70 lines: 70 scrolls.

So `screen_putc` doesn't draw. The truth is a grid of characters,
`s.text`, 85 × 42 bytes (and `s.attr`, for reverse video). A character
goes into the grid, and its row is marked as changed. A new line at the
bottom moves the grid up a line (3,570 bytes, not 3 MiB) and counts it in
`s.scrolled`. The pixels are just a picture of the grid, brought up to
date by `screen_flush`:

1. If lines scrolled, move the pixels up by that many lines, once. 70
   scrolls cost one move.
2. Draw the rows that changed, from the grid.
3. Draw the cursor, a line under its cell.
4. Tell the GPU about those rows: one `gpu_update`.

When does the kernel flush? When the output pauses:

| When | Where |
|------|-------|
| the shell (or a program) waits for a key | `console_getc_timeout` |
| a program sleeps | `sys_sleep` |
| a program wrote something, at most every 20 ms | `sys_write`: `display_flush_soon` |
| a program runs for a while, every 20 ms | the timer interrupt, from user mode |
| the kernel stops, on a panic | `panic`, `hob_panic`, an unexpected trap |

One rule makes the timer's flush safe. The kernel is never preempted (step
8): when the timer interrupts a *program*, no kernel code is in the middle
of changing the grid. The timer never flushes when it interrupts the
kernel itself.

**What the hook must not break.** Assembly all over the kernel calls
`uart_putc` and counts on it changing `t0` and `t1` only. `screen_putc`,
compiled Hob, may change any `t` and `a` register. So `display_putc`
saves 14 registers on the stack before calling it, and puts them back
after. `display_flush` does the same, since it's called from places just
as unprepared, like `console_getc`.

**What came before the screen.** The GPU is set up after virtual memory
(it needs `page_alloc` for its queue, and its registers mapped). By then
the kernel has printed its banner, the RAM and the page tables. Until the
screen exists, `display_putc` keeps the characters in `early_log`, 4 KiB.
`display_init` replays them onto the screen once it's ready, so the screen
shows the whole boot, as the terminal does.

## Escape sequences

The shell's `clear` sends `ESC [ 2 J ESC [ H` to the terminal: "clear the
screen, cursor to the top left". The editor sends many more. They're the
VT100's, a terminal from 1978 whose codes every terminal program still
understands. The screen understands the ones hobby_os sends:

| Sequence | What it does |
|----------|--------------|
| `ESC [ row ; col H` | move the cursor (from 1) |
| `ESC [ A` / `B` / `C` / `D` | move it up, down, right, left |
| `ESC [ 2 J` | clear the screen (`0 J`: from the cursor on, `1 J`: up to it) |
| `ESC [ K` | clear to the end of the line (`1 K`, `2 K`: the start, all of it) |
| `ESC [ 7 m`, `ESC [ m` | reverse video on, off |
| `ESC [ ? 25 l`, `h` | hide, show the cursor |

`screen_putc` reads them one character at a time: `s.escape` remembers
whether it's after an ESC, or inside `ESC [`, where digits and `;` build up
the numbers. A letter ends the sequence, and `scr_escape` acts on it. Any
other sequence is read and ignored.

The editor also asks the terminal for its size (`ESC [ 6 n`), and the
terminal answers on the serial port. The screen doesn't answer, so the
editor still uses the terminal's size.

## A bug from step 30

The first call to `page_alloc` from Hob failed to compile:

```
virtio.hob:141:28: error: expected a type: i8, i16, ...
```

A function declared without a body is the kernel's, and its value in
hobc's table of names is `OUTSIDE`, -2. The built-in `size_of` has the
value `BUILTIN_SIZE_OF`, also -2, and the expression parser checked the
value without checking the kind. So `page_alloc()` was read as
`size_of(...)`, and a type was expected inside the parentheses. Step 30's
test called only `uart_putc`, a function with an argument and no result,
used as a statement: it never went through that path. The fix checks the
kind too (`expr.hob`), and `tests/programs/kernel_part.hob` now calls a
kernel function that returns a value.

## Testing a screen

A test can't look at a window. But QEMU can save what its screen shows,
with `screendump`, a command of its control interface (QMP: JSON on a
socket). `Machine(image, screen=True)`, in `tools/machine.py`, starts QEMU
with the GPU, the keyboard and a QMP socket, and adds:

- `screenshot()`: the screen's pixels;
- `screen_text()`: the screen read back as text. Each cell is compared
  with the characters of `font.s`, which the test reads too: exact, since
  the screen draws exactly that font;
- `screen_cells()`: the same, with reverse video.

The screen changes a moment after the serial port, at the next flush, so
`screen_cells` takes screenshots until two in a row are the same.

`tests/screen.py` checks that the boot messages and the shell show on the
screen exactly as on the serial port, every character of the font, 100
lines scrolling, `clear`, the escape sequences (from a Hob program), and a
kernel without a GPU.

## The cost

| | |
|---|---|
| `virtio.hob` → `virtio.s` | 5,296 bytes of code |
| `screen.hob` → `screen.s` | 9,588 bytes |
| `font.s` | 760 bytes |
| the kernel | 28,704 → 40,992 bytes |
| the framebuffer | 3 MiB of `.bss` |

## Try it

```bash
make screen
```

In the terminal (the window gets its keyboard in step 32):

```
hobby> ls
hobby> edit hello.txt
hobby> clear
hobby> cat hobbyfs.txt
```

Watch the window. Then change a character in `src/font.s`, `make
screen` again, and look for it.

### Exercises

- **Colours**: the VT100's successors have colours, `ESC [ 31 m` for red
  text, `ESC [ 42 m` for a green background. Add a colour to each cell
  (`s.attr` has room for it), and make `ls` show folders in blue.
- **Any screen size**: the GPU says which size its window prefers, with
  the command `GET_DISPLAY_INFO`. Use it, within the framebuffer's 3 MiB.
- **A faster scroll**: scrolling still moves 3 MiB of pixels in Hob, with
  each index checked. Time it (`uptime` before and after `cat` of a long
  file), then try moving the pixels with an assembly function that copies
  64 bytes at a time.
- **A blinking cursor**: the timer could flip the cursor every half
  second. Which of the rules above does that break, and how would you
  keep it safe?
- **The early log on a panic**: a panic before the screen is set up shows
  only on the terminal. Is that a problem? When could it happen?

## Next

The window shows hobby_os, but you still type in the terminal. Next, a
keyboard: QEMU's virtio keyboard sends a message for each key pressed and
each key released. They become characters for the shell, and in step 33
they become events for programs.
