# Step 152: a CPU graph for each hart

**Goal:** how busy the computer has been, not only now. Processes gets
a second view: Graphs, a button next to End Process, shows each hart's
load over the last minute, a green bar for each second, the newest on
the right. List shows the table again.

```
+--------------------------------------------+
| Hart 0: 12%                                |
|-------------------------------------------.|
|                                         .:|
+--------------------------------------------+
| Hart 1: 100%                     ::::::::::|
|                                 :::::::::::|
...
```

## Measuring

Every second, when Processes measures the processes (step 148), it
also asks for the harts (`harts`, step 49). Each hart's busy time and
clock time grew by so much since the last second: their ratio is its
load.

```
up: i64 = hart_now[k].up - hart_was[k].up;
load = clamp((hart_now[k].busy - hart_was[k].busy) * 100 / up, 0, 100);
loads[k][loads_next] = load;
```

A minute of them is kept for each hart: 60 numbers in a ring.
`loads_next` is where the next one goes; once the ring is full, the
oldest is written over. `loads_count` says how many there are, until
the minute is full.

## Drawing

The space above the status is cut into one box per hart, one above the
other, 6 pixels apart. Each box is black, with dark lines across at 25,
50 and 75%. Then a bar per second: the oldest on the left of the last
ones, the newest at the right edge; each one as tall as its load is of
the box.

```
age: i64 = loads_count - 1 - s;
slot: i64 = (loads_next - 1 - age + 2 * GRAPH_SECONDS) % GRAPH_SECONDS;
col: i64 = GRAPH_SECONDS - 1 - age;
x0: i64 = bx + box_w * col / GRAPH_SECONDS;
x1: i64 = bx + box_w * (col + 1) / GRAPH_SECONDS;
bar: i64 = box_h * loads[k][slot] / 100;
gfx_rect(x0, by + box_h - bar, x1 - x0, bar, GRAPH_FILL);
```

Each bar's edges are computed from its column, not by adding a width:
336 pixels for 60 columns is 5.6 each, and rounding each edge on its
own keeps the bars touching, with no gap or overlap.

gfx.hob has no lines, only rectangles: bars it is. A graph of filled
bars is easier to read than a line anyway: the area is the work done.

On each graph, its hart's number and its last load, in white.

## Two views, one window

`graphs` says which one is shown. `draw` draws either the table or the
graphs, then the bottom: the status, End Process and the new button
(its label "Graphs" or "List"). A click on a row means nothing in the
graphs (no rows), and End Process still ends the process chosen in the
list. Both buttons got a little narrower, so the status before them
still has room for "Ended terminal and 1 more".

## The test

`tests/screen.py`'s `test_cpu_graphs`: `desk hang`, a click in hang's
window (it spins, step 148), Graphs: a box per hart (as many as QEMU
was given, `HOBBY_SMP`), each with its number. A few seconds later, the
last bars, at their right edge, add up to a hart's worth: hang's 100%.
(Not one full bar: with 4 harts, the scheduler moves it from one to
another, step 48, and a second's 100% is spread over two or three.)
List, then hang chosen and ended: a program that spins doesn't see desk
leave, and would spin on through the next tests.

## What's next

Steps 153 to 156: debugging inside hobby_os. First, breakpoints: one
process stops another at an address, and looks at its registers and
its memory.
