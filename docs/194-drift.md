# Step 194: a puzzle of our own

hobby_os has a game you play against the clock (rally, step 34) and one
of luck (guess). This one is a puzzle, to think about: **drift**.

```
########        # a wall
#..##.o#        o a grey stone
#.##..##        * the gold stone
#......#        x the ring
##..*..#
##.#x..#
#.....##
########
```

An arrow tilts the board that way, and every stone slides until a wall or
another stone stops it. Get the gold stone to *stop* on the ring: passing
over it doesn't count. Here, the ring is just below the gold stone, but
Down slides it over the ring, to the wall under it. The answer is three
tilts: Right (to the wall), Down (one square, to the wall there), Left
(stopped by the wall just past the ring). The stones can't
be steered one at a time; the trick is to use the walls, and the other
stones, as places to stop.

```
U     undo a tilt
R     start the level again
N     the next level
Esc   quit
```

There are 8 levels. Each says its **par**: the fewest tilts that solve
it. Doing it in par is the real goal.

## The rules, as code

The board is 64 bytes: `#`, `.`, `o`, `*`. The ring isn't on the board:
it's where the gold stone has to be, so it's kept apart, as `ring`, a
square's number (`y * 8 + x`). A stone can be on the ring like on any
square.

A tilt is shown as it happens: each frame, every stone that can moves one
square, and when none can, the tilt is over. Which ones go first matters:

```
before:     . o o . #        Right
frame 1:    . . o o #        the right one first, then the left one,
                             into the square it left
```

Taking them from the far end first, as `front(k)` orders the squares, a
row of stones moves as one. From the near end first, the left one would
find the right one still in the way, and wait a frame behind it each
time: a row would spread out as it slid, and the frames shown would be
wrong. The positions where the stones stop are the same either way.

When nothing moves, `slide_once` looks at the ring: the gold stone on it
is solved, and the kernel plays a G then a C (`tone`, step 142).

A tilt that moves nothing isn't counted: `tilt` checks `moves()` first.
Otherwise Left, Left, Left would cost three tilts for nothing.

## Undo, with List

Before each tilt the board is pushed on `history`, a `List[Board]` (step
187); U pops it back. `Board` is a structure holding one array, so the
whole board is copied as a value, 64 bytes at a time: no pointers to
share. The number of tilts is just `history.count`.

## The levels, and their pars

Where did the levels come from? Not by hand, mostly. A Python program
(not part of hobby_os) made thousands of boards at random: walls on the
border, some walls and stones inside, the gold stone and the ring. For
each one, a **breadth-first search** tried every tilt, then every tilt
after each of those, and so on, keeping each position it had already
seen so it wouldn't look at it again:

```
positions after 0 tilts:   the start
             after 1 tilt:  up to 4
             after 2 tilts: up to 16, less those seen already...
```

The first time the gold stone stops on the ring, the tilts that led
there are the fewest possible: breadth first, every shorter answer was
tried before. That's the par. Boards with no answer, or with a dull one,
were thrown away; eight were kept, from par 3 to par 14.

A level's position is small (where 2 to 6 stones are), so even the
hardest one has a few hundred positions: the search takes a moment.
drift itself doesn't search: it plays the levels, and the pars are a
table.

The same program checked the levels as they are in drift.hob, after
they were typed in: three had been copied wrong.

## Drawing

Squares, as big as the window allows (`cell_size`), and round stones:
`disc` draws one a row of pixels at a time, each row half as wide as
`sqrt(r^2 - dy^2)`, which is the circle's equation. Each stone is two
discs: a darker one, then a lighter one 2 pixels smaller, which leaves
an edge. The ring is a red disc with a smaller one of the floor's
colour on it.

The bar says how it's going, with a `Format` (step 186):

```
level 2 of 8     tilts 3     par 5
solved in 5 tilts (par 5)     n: the next level
```

## In desk, or not

Like sketch and rally (step 108), drift runs in frames: in a window from
Start, Programs, Drift, or on the whole screen from the shell. `drift 4`
starts from the fourth level.

## Trying it

```
sh> drift
```

or Start, Programs, Drift. Level 3 is where it starts to need thought.

## What's next

Step 195: a tune editor, for the sound card of step 141.
