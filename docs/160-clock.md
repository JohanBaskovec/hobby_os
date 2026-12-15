# Step 160: a clock, with alarms

**Goal:** Start, Programs, Clock: the time, big; alarms that ring at a
minute of the day; a timer.

```
+-- Clock ---------------------------+
|  +------------------------------+  |
|  |   14 : 05 : 33   (segments)  |  |
|  +------------------------------+  |
|  Tue 2026-12-15 UTC                |
|                                    |
|  Alarms  [07:30|]      [Add Alarm] |
|    06:45                        x  |
|                                    |
|  Timer 1:10  [+1 min][+10 s][Stop] |
+------------------------------------+
```

## The time, in segments

Each digit is 7 bars, lit or not, as on a clock radio: `segments(digit)`
gives which, a bit each (a, the top, is bit 0; g, the middle, bit 6),
and `segment(s)` where each bar goes. The unlit ones are drawn too, dark:
that's how those clocks look. The time is `clock()`'s (step 50, from the
RTC), cut by calendar.hob's `date_of` (step 93): UTC, as everything in
hobby_os.

## Waking up

A clock must draw itself when nothing happens. `window_wait(250)`
(step 100) gives the next event, or `EVENT_NONE` after 250 ms: 4 times a
second, `tick` looks at the time; its second changed, it's drawn again.
(Once a second would sometimes skip one: the wake-ups and the seconds
don't line up.)

## Alarms

Typed in a field, `07:30` (after two digits the `:` comes by itself),
added with Enter or Add Alarm: kept as minutes after midnight, at most
6, in `/alarms.txt`, a line each: the next Clock reads them.

At its minute, an alarm rings once: `rang` keeps the day it last did.
Ringing is a notification (step 159), "Clock: Alarm: 07:30", and a tune
(`tone`, step 142), three high beeps, twice. An alarm added for a minute
already past today waits for tomorrow; for this very minute, it rings.

## The timer

+1 min and +10 s add to it, and it counts down from there (`uptime`'s
milliseconds: it doesn't care what the clock says). At 0: a
notification, "Time's up", and the tune. Stop: back to 0.

## The test

`tests/screen.py`'s `test_clock`: Start, Programs, Clock: its digits
show the time, within 3 seconds of the host's (each digit's 7 segments
read back from the screen); "(none)"; two alarms typed (0730, Enter:
the ":" comes itself), both in the list; the first's x takes it away;
+10 s: "Timer 0:10", counting down, and at 0 the notification "Time's
up" at the bottom right. Out of desk, `/alarms.txt` holds the one left:
21:05.

## What's next

Steps 161-164: two machines. Two hobby_os's on one network, files from
one to the other, the other's folders in Files, and a Sketch both draw
in.
