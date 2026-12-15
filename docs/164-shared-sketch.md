# Step 164: a shared Sketch

**Goal:** two machines, one page: what's drawn on one shows on the
other.

```
hobby> sketch -share                    (on alpha)
hobby> sketch alpha                     (on beta)
```

## Lines as text

Sketch draws a line of squares from where the pen was to where it is
(step 33), every frame. Now each such line is also sent to the others,
on a TCP connection, as a line of text:

```
L 120 64 123 64 2       from (120, 64) to (123, 64), colour 2
C                       a new page
```

Its coordinates are the page's, under the bar: two windows of
different sizes draw in the same place from their top left corners.
What comes is drawn as if it were ours, in its own colour.

## Who talks to whom

`sketch -share` listens on port 7779; `sketch alpha` finds alpha
(`find_machine`, step 162) and connects. The one that shares is the
middle of a star: what one sends, it draws and passes on to the others
(not back to the one that sent it). Up to 4 can join. A connection that
breaks is dropped, and the bar says how many are left.

Every frame (50 a second) Sketch asks `poll` (step 85), without
waiting, if anything came on each connection, or a new one on the
listening socket; what came is cut into lines (a line may come in two
pieces, or two in one piece: TCP is a stream, step 42).

Two people drawing at once: each line is drawn by both in the order it
arrived; two lines crossing come out the same either way. A clear (C)
clears every page.

## The test

`tests/two.py`: both machines with screens; alpha runs `sketch -share`,
beta `sketch alpha`. beta draws with the arrow keys: alpha's page shows
beta's colour there; alpha changes colour and draws: beta's page shows
it. C on beta clears alpha's too. Esc on both.

## What's next

That's the end of the roadmap's two machines.
