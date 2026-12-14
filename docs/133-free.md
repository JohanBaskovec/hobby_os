# Step 133: free, and a heap allocator in std

**Goal:** since step 14, `alloc` has given memory and nothing could give
it back. A Hob program asked the kernel for more (`sbrk`) and kept it all
until it exited. For hobc that's right: it runs for a second. For desk,
which runs for hours, and for the windows that open a picture after a
picture, it isn't. Now there's `free`:

```
a: []u8 = alloc(100);
...
free(a);                    // given back: the next alloc can use it
b: []u8 = alloc(100);       // the same bytes, all 0 again
```

and `resize`, which makes bytes `alloc` gave longer or shorter, in place
when it can.

This step is the allocator, in std.hob. The next ones use it: step 134
gives memory back in the programs, step 135 gives it back to the kernel,
and step 136 is a long test that the memory comes back to where it was.

## What was there

The old `alloc` was ten lines: round the size up to 8, `sbrk` it, return
it. Memory from `sbrk` is new pages, all 0, so `alloc`'s bytes were 0
without it doing anything.

```
   heap start                                    the break (sbrk)
   |  a  |   b   | c |        d        |  e  |   |
```

To give `b` back, someone must know that `b` was 112 bytes, and the next
`alloc` must be able to find it. That's what an allocator is: a way of
keeping track of the blocks, used and free.

## Blocks with their size at both ends

Each block, used or free, starts with a word that says its size, and two
flags in its low bits (sizes are multiples of 16, so the low 4 bits are
free for flags):

```
  +0     size | USED | DIRTY        the header
  +8     used: MAGIC ^ the address
  +16    used: what alloc gave       free: the next and the one before
  ...                                      on its list
  size-8 size | USED | DIRTY        the footer
```

The size is there twice, at the start and at the end: a **boundary tag**.
From a block, the next one is at `b + size`; the one before ends just
before `b`, so its footer is at `b - 8`, and it starts at `b - its size`.
That's what makes giving back cheap: `free` looks at both neighbours, and
if they're free, it joins them with this one, in a few instructions.
Without joining, the heap would end up as dust: many small free blocks,
none big enough for a bigger `alloc`.

A used block's bytes before what `alloc` gave (16) and its footer (8) are
`HEAP_EXTRA` = 24 bytes. An `alloc(100)` takes a block of 128: 100 + 24,
rounded up to 16.

At each end of a region `sbrk` gave, there's a **fence**: a used block of
16 bytes, header and footer in one. Joining stops there, so a block is
never joined with memory that isn't the heap's. When the heap grows and
the new region starts where the last one ended (it nearly always does),
the end fence becomes part of a free block, and a new fence goes at the
new end.

## Free blocks on lists, by size

`alloc` must find a free block that's big enough, quickly. The free
blocks are on doubly linked lists, a list for each size class: blocks of
16 to 31 bytes, 32 to 63, 64 to 127, ... (`_heap_bins`, 48 of them; the
class is the highest bit set). A free block's bytes are free, so the
links are kept in them, at +16 and +24.

`alloc(n)`:

1. The block size it needs: n + 24, rounded up to 16, 48 at least.
2. The lists from its class upward: the first block big enough. (In its
   own class some are smaller; in the classes after, all are bigger.)
3. None: the heap grows (`sbrk`, 64 KiB at least, whole pages), the new
   free block goes on its list, and it looks again.
4. The block is taken off its list. Much bigger than needed (48 bytes
   more or more): cut in two, and the rest goes back on a list.
5. Marked used, with `MAGIC ^ its address` at +8.
6. Zeroed if it's DIRTY.

`free(bytes)`: the block starts 16 bytes before `bytes.ptr`. It's marked
free (DIRTY: it holds old bytes), joined with its neighbours if they're
free, and put on its list.

## alloc's bytes are still 0

Every Hob program counts on `alloc`'s bytes being 0: a structure's fields
start at 0, an array of counts too. Memory from `sbrk` is 0, but a block
given back holds what was in it. So a free block remembers whether it
might hold old bytes: the DIRTY flag. A block `free` gave back is dirty;
joined with a clean one, the whole is dirty. A dirty block is zeroed when
`alloc` takes it; a clean one, the new memory, isn't, and costs nothing
more than before.

## Mistakes: given back twice

C's `free` of a block given back already is the start of many security
holes: the block is on a list twice, two `malloc`s give the same memory,
and writes into one change the other. std's `free` checks: the word at
+8 must be `MAGIC ^ the block's address`, and the block must be used.
`free` sets the word to 0, so a second `free` of the same bytes sees it:

```
hobby> heap_twice
once
free: not memory alloc gave, or given back twice
[exited with code 98]
```

The same for bytes `alloc` didn't give (a text in the program, an array
on the stack): there's no `MAGIC ^ address` before them. The program stops
there, at the mistake, not a thousand allocations later.

A check isn't proof: a program that writes past the end of its bytes can
still break the heap. Hob's slices are checked, so that's harder in Hob
than in C: `bytes[100]` of `alloc(100)` panics.

What `free` can't see is bytes used after they were given back. That's a
mistake too, and it's the program's: give back only what nothing points
to any more.

## resize

`resize(bytes, n)` is for a buffer that grows: a list of rows, a text
being typed.

- n fits in the block (it's often a little bigger than what was asked):
  the same bytes, longer or shorter. The new bytes are set to 0.
- Else: a new block, the bytes copied into it, the old one given back.
- Out of memory: no bytes (length 0), and the old ones are still there.

## heap_used and heap_size

`heap_used()` is the bytes of the used blocks, headers included;
`heap_size()` the bytes `sbrk` gave. A program can check that it gives
back everything it takes: `heap_used()` before and after must be the
same. That's what tests/programs/heap.hob does, after each part:

```
a: 100 bytes, a block of 128
given back: 0
the same block: 1
zeroed
used: 576
all back: 0
500 where the three were: 1
...
the heap, grown again: 0
```

Three blocks side by side given back in another order are joined into
one: a block of 500 fits where they were. 64 blocks of different sizes,
taken and given back three times in a mixed-up order: the heap doesn't
grow the second and third time.

## Two programs that counted on the old way

`sort` read its input in pieces of 4 KiB, each from `alloc`, and counted
on each piece coming right after the one before, to make one block: with
the old `alloc`, it did. Now there are 24 bytes of a block's header and
footer between them, and `count 10000 | sort` (more than 4 KiB) would
have found its second piece elsewhere, and stopped. Its `read_all` now
has one block, which `resize` doubles when it's full.

`burn -m` (step 52) takes pages one at a time and checks that they're
all still as it left them, as one block. It wants pages from the kernel,
not blocks of the heap, so it now asks `sbrk` itself.

## What it costs

The old `alloc` took 8 bytes of rounding at most; now each block has 24
bytes more, and sizes are rounded to 16. hobc, which allocates a lot of
small things, uses a little more memory, and it compiles itself into the
same bytes as before. `alloc` does a little more work, but it's not what
takes hobc's time.

## Try it

The tests are in tests/programs:

```
python3 tests/run.py heap heap_twice
```

## What's next

The allocator is there, but nothing gives memory back yet. Step 134:
Pictures, the page viewer and Files give back the pictures, pages and
files they no longer show.
