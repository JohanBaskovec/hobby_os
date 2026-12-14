# Step 134: programs give memory back

**Goal:** step 133 gave std a `free`. Now the programs use it: what they
read only to show it, or no longer need, goes back to the heap, and the
next file, picture or page uses the same memory. And since a text no
longer has to fit in a fixed array, the Editor opens files bigger than
64 KiB.

```
hobby> desk
```

Editor, File, Open, `/big.txt`: 3000 lines, about 180 KiB. Until now:

```
Can't open /big.txt: more than 64 KiB
```

## The Editor's text, on the heap

text.hob (step 97) kept the text in the structure itself:

```
struct Text {
    bytes: [TEXT_SIZE]u8,               // 65536
    ...
```

64 KiB was a guess: enough for a program's source, and a Text had to
have a size fixed when the program was compiled. Now `bytes` is a slice
from the heap: the room, and `length` says how much of it is the text.

```
struct Text {
    bytes: []u8,                        // from the heap: the room
    length: i64,                        // and the text's bytes in it
    ...
```

Two helpers give it room:

- `_room(t, n)`: room for n bytes more, for typing and pasting. When
  there isn't, `resize` makes the room twice as big (4 KiB at least): in
  place if the block after it is free, else moved. Doubling means a
  thousand keys typed don't move the text a thousand times: the room grows
  eight times for the first megabyte.
- `_fit(t, n)`: room for a new text of n bytes, `set` or `load`. If the
  room it has is much too big (more than twice the text, and 64 KiB
  more), it's given back, and a smaller one taken. Open a big file, then
  a small one: the big room goes back.

And `Text.drop()` gives it all back.

A text that can't get the memory it needs: `insert` and `insert_text`
say false, and nothing changed; `load` says `TEXT_TOO_BIG`, and the
Editor says "Can't open /big.txt: not enough memory".

`insert_text` (a paste) used to put its bytes in one at a time, each
moving everything after the cursor: a paste of k bytes in a text of n
moved k × n bytes. Now it makes room once, and moves what follows once.

## Pictures

Pictures (step 128) read a file into `file`, as big as the biggest
picture so far, and decoded it into `room`, the pixels, also as big as
the biggest so far. Neither was given back: "what was taken before is
lost, but rarely."

Now:

- The file is read into memory taken for it, and given back as soon as
  the picture is decoded (a `defer free(file)`: however `load` returns).
  The file is only needed for a moment; the pixels stay.
- The room for the pixels: too small for the next picture, it's given
  back before a bigger one is taken (before, both stayed). Much too big
  (more than twice the pixels, and 256 KiB more), it's given back, and a
  room as big as needed is taken.

`room` is a `[]u32`, but `free` wants the bytes `alloc` gave:

```
fn room_bytes() -> []u8 {
    return (room.ptr as i64 as *u8)[0..room.len * 4];
}
```

## The page viewer

View (step 117) keeps the pages' pictures in `pool`, 4 MiB of pixels,
and fetches each picture's file into `image_file`, 2 MiB. Both were
taken on the first page with pictures, and kept for ever.

- `image_file` is now taken by `load_images`, and given back when it
  returns: it's only used while the pictures are fetched.
- `pool` is given back when a page has no pictures.
- A page read from the disk (`read_file`) is copied into `page`, then
  its bytes are given back.

## The rest

- `edit` (the terminal's editor, step 16) moved its text to a buffer
  twice as big when it was full, and kept the old one: now it's given
  back. And the file it read, once copied into the buffer.
- `gfx_font_load` gave nothing back when a file wasn't a font: now it
  does. `gfx_font_free` gives a font back.
- desk gives back /desk.txt's bytes once it has read its settings.

## What doesn't change

Most programs keep their memory in global arrays (Files' rows, the
Terminal's lines): fixed, taken once. That's still the simplest, when
there's a most. The heap is for what has no most: a file, a picture, a
page.

The memory given back goes back to the program's heap, not yet to the
kernel: the program's pages don't get fewer. Pictures shown one after
the other use the same memory again; but when it's done with a big one,
the kernel still counts its pages. Step 135 gives them back.

## Tests

`screen.py` opens /big.txt (3000 lines, about 180 KiB) in the Editor,
finds its last line (Ctrl-F: "Ln 3000, Col 11"), types " end" there,
saves it, and `grep` finds the line in the file. text.hob's tests (in
`programs/disk_text.expect`): a text of 10,000 lines, 280 KiB, typed,
then a small one set (most of the room given back: `heap_used()`), then
`drop`: the heap as it was.
