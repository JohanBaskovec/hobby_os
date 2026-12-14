# Step 136: a long test, memory comes back to where it was

**Goal:** steps 133 to 135 gave hobby_os's programs a `free`, used it,
and gave memory back to the kernel. Each step had tests of its own, short
ones. This step is a long one: many blocks, many sessions of desk, the
same things done again and again, and memory checked to come back to
exactly where it was. It found two bugs, which the short tests had
missed.

## Two long tests

**tests/programs/heap_long.hob**: 4000 operations at random on 64 slots:
take a block (1 byte to 100 KB, mostly small), give one back, or resize
one, longer or shorter. Each block is filled with a pattern of its own,
and checked before anything is done to it:

- no block overlaps another: each still has its pattern;
- `resize` keeps the bytes, wherever it moves them;
- every new byte is 0, from `alloc` or from `resize`.

At the end everything is given back: `heap_used()` is 0, and the heap is
small again.

```
allocs, frees, resizes: 1007, 960, 2033
every block intact, every new byte 0
at the end, nothing used
and the heap small again: 128 KiB at most
```

The numbers come from a generator with a fixed seed: the same 4000
operations every time, so that a failure can be looked at again.

**screen.py, test_memory_comes_back**: three sessions of desk. In each,
Pictures goes through its pictures, Sketch's (760 × 440) and big.bmp
(1100 × 800) included, then a small one; the Editor opens /big.txt, then
/hello.txt in its place; Files and the Calculator open; then desk ends,
and its programs with it. After each session, the kernel shell's `mem`
says how many pages are free. On a test disk with only what the test
needs:

```
free pages after each: [30989, 30989, 30989]
```

The same, to the page: nothing lost by the programs, by desk, by the
windows' shared memory, by the kernel. (The first session reads the
files, and the block cache, step 50, keeps up to 1 MiB of them: a cache
not yet full would count. big.bmp alone fills it.)

Within the first session, `ps` in a Terminal says what Pictures has:

```
8436 KiB at big.bmp, then 148 KiB at a1.bmp
```

## The first bug: a new block that wasn't all 0

heap_long stopped at its 36th operation:

```
a new block that isn't all 0, round 36
```

`alloc`'s bytes must be 0. Step 133 zeroed a block when `alloc` took it
only if it was DIRTY, given back by `free`; a block of new memory from
`sbrk` was clean, all 0 already. But "clean" was wrong in two places:

- A free block keeps its list's links at +16 and +24: in what `alloc`
  then gives. They're 0 when the block is alone on its list, which is
  why the short tests passed.
- Two clean blocks joined: the words where they met (the first one's
  footer, the second's header and links) were in the middle of the new
  block. When the heap grew, the old end fence too. The byte heap_long
  found was 16: a fence's size.

So "clean" now means: all 0 but for the block's own header, +8, links
and footer. When clean blocks join, the words where they met, the SEAM,
are set to 0 (`_heap_seam`); when `alloc` takes a clean block, its links
are set to 0. A dirty block is zeroed whole, as before.

## The second bug: memory that didn't come back

The first run of the desk test: Pictures had 8436 KiB at big.bmp, and
8436 KiB at a1.bmp. Nothing given back. A short program, the same
`alloc`s and `free`s as Pictures, showed why:

```
r2 at 4985816 len 3520000          big.bmp's pixels, at the heap's end
a at 8505848 len 3654              a1.bmp's file: after them
free r2 ...  end 8572928           the heap's end: the same
```

big.bmp's room was the last block but one. After it, a free block: what
was left when the heap grew for it. Then a1.bmp's file, 3654 bytes,
needed a block. `alloc` looks in the lists from the smallest size that
fits upward: the free block at the end, a few KiB, came before the big
one in the middle (all the earlier pictures' memory). So the small file
went to the end of the heap, and when big.bmp's room was given back, it
wasn't at the end any more: nothing to give back.

The free block at the end of the heap is special: it's the one that can
go back to the kernel. Allocators call it the TOP (or the "wilderness")
and take from it last. std's `alloc` now does too: if the first block big
enough is the one at the end, it goes on looking, and takes it only if
there's no other.

```
            if c + c_size == _heap_fence {
                top = c;
            } else if c_size >= need {
                b = c;
            }
```

With it, Pictures went from 8436 KiB to 148 KiB.

## What long tests are for

Both bugs were in code that had tests. Short tests check what their
writer thought of: a block given back, the same one taken again; a big
block freed at the end. Long ones, at random or in sessions, do things
in an order nobody planned, many times: a clean block on a list with
another, a small block taken just after a big one. And comparing with
"where it was" (heap_used() back to 0, the same free pages) checks
everything at once, without knowing in advance what could go wrong.

## Tests

- `programs/heap_long.hob`: as above.
- `screen.py`: as above.
