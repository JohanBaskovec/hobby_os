# Step 99: 16 file descriptors; gfx.hob draws into any memory

**Goal:** two small things that the next steps need. A process gets 16
file descriptors instead of 8, and `poll` watches up to 16 of them. And
gfx.hob draws wherever it's told, not only on the screen:

```
pixels: []u8, _: i64 = share(7, 400 * 300 * 4);    // step 98
gfx_surface((pixels.ptr as *u32)[0..400 * 300], 400, 300);
gfx_clear(0xd4d0c8);                                // draws there
gfx_text(10, 10, "Hello", 0, 1);
```

## Why more descriptors

From step 100 on, desk starts each of its programs with two pipes: one
to send it events (a click, a key), and one that the program writes its
requests to (a new window, "show this part again"). desk keeps one end
of each: two descriptors a program. With 0, 1 and 2 taken (its input,
output, errors), and a font file open while it starts, 8 descriptors
were enough for two programs. With 16, desk has room for its six (there
are 8 process slots: the shell, desk and six more).

The whole kernel had 32 open files, a table that every process shares
(step 35): a pipe takes two Files, each of its ends. 32 is 64 now.

## Where the descriptors are

They were in each process's record, in proc.s: 8 addresses, at offset
384, then the parent's PID at 448. 16 don't fit there, so they moved to
the end of the record, and everything after them moved up by 64 bytes:

```
.equ P_PARENT,      384
...
.equ P_CODE,        704
.equ P_FILES,       712         # 16 addresses of Files, or 0
.equ PROC_SIZE,     840
```

Nothing else uses the numbers: proc.s says `P_FILES(s0)`, never 712.
file.hob only knows `FD_COUNT`, which proc.s's `proc_files` gives it the
address of, so changing 8 to 16 there is the whole change in file.hob:
every loop goes `for i: i64 in 0..FD_COUNT`. Even `poll`'s list of the
Files it watches, in file.hob, is a `[FD_COUNT]*File`: it got bigger on
its own. Only the check in syscall.s, before it, had an 8 of its own:

```
    addi    t0, s1, -1          # count - 1, unsigned, below 16?
    li      t1, 16
    bgeu    t0, t1, 1f
```

(The 16 Files take 128 bytes of the kernel stack while `poll` waits:
there's room, the stack is a page.)

## Surfaces

gfx.hob has drawn on the screen since step 33. "The screen" there is
three globals:

```
screen: []u32;                  // the pixels
screen_width: i64;
screen_height: i64;
```

and every function draws through them: `gfx_rect` writes
`screen[row * screen_width + x]`, inside the clip, which is inside
`screen_width` and `screen_height`. Nothing ever checked that `screen`
was the screen. The font test of step 92 already drew into memory of its
own by setting the three globals itself.

`gfx_surface` does that, properly:

```
fn gfx_surface(pixels: []u32, w: i64, h: i64) {
    screen = pixels[0..w * h];
    screen_width = w;
    screen_height = h;
    gfx_clip_count = 0;
    gfx_unclip();
    gfx_load_font();
}
```

- `pixels[0..w * h]`: if there are fewer pixels than that, the program
  stops there (Hob checks slices), and not later in the middle of a
  `gfx_rect`;
- the clips are thrown away: a clip pushed on another surface means
  nothing on this one;
- the font is loaded, for a program that never called `gfx_open`.

A SURFACE is just that: memory, a width and a height. A program can have
several and switch between them: everything draws on the last one
given. And `gfx_flush` still shows the screen: a surface isn't shown by
the kernel; its owner shows it, somehow.

That somehow is step 100: a program shares memory with desk, makes it
its surface, and draws its window there, without having the screen.
desk copies the pixels to the screen.

## Tests

- `programs/many_fds`: 6 pipes, a file (descriptor 15, the 16th), then
  -11; `poll` on a list of 16 that names each pipe's read end a few
  times, before and after a write; a list of 17 is refused;
- `programs/surface`: a child (`fork`) draws on a surface, in memory it
  shares with its parent: a rectangle cut by two corners, text. The
  parent counts the pixels. Then two surfaces of its own, switching
  between them;
- `programs/files` and `programs/folders` count the descriptors until
  there are none left: 12 more files instead of 4, 6 pipes instead of 2.

## Try it

```
make screen
```

then, in a program: share memory, draw into it with gfx, and in another
program, which has the screen (`gfx_open`), copy it to the screen:

```
for row: i64 in 0..h {
    for col: i64 in 0..w {
        screen[(y + row) * screen_width + x + col] = window[row * w + col];
    }
}
gfx_flush_rect(x, y, w, h);
```

That's what desk will do (with `gfx_copy`, step 100: the same loop,
cut by the clip).

### Exercises

- **Off the screen**: a game that draws straight on the screen can show
  a frame half drawn, if a flush comes in the middle. Draw each frame on
  a surface instead, then copy it to the screen and flush. Is it slower?
  By how much?
- **Saving**: `gfx_surface` loses the screen: a program that draws on a
  surface, then wants the screen again, has to remember it. Add
  `gfx_screen()`, which goes back to what `gfx_open` took.
- **Many**: a program whose 16 descriptors are taken can't open a file.
  Make the number of descriptors grow: a page of them, allocated the
  first time a process needs more than 16.

## Next

Windows for other programs: desk starts a program with two pipes, and
shows the window it draws.
