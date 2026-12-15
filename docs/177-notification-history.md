# Step 177: notifications, kept

A notification (step 159) is a box at the bottom right, for 5 seconds.
Look away, or be busy in a full-screen window, and it's gone without a
trace. Now desk keeps the last ones, and says how many weren't seen.

```
                                         ┌──────────────────────────┐
                                         │ Notifications         _□x│
                                         │┌────────────────────────┐│
                                         ││10:41  Print Screen      ││
                                         ││       /screenshots/scr..││
                                         ││10:40  notify            ││
                                         ││       four              ││
                                         ││  ...                    ││
                                         │└────────────────────────┘│
                                         │        [ Clear ][ Close ]│
                                         └──────────────────────────┘
 [h Start][Terminal]                                   [ 6 ][ 10:41 ]
```

## Kept

`toast`, which shows one, now also calls `keep_note`: from whom, what,
and when (`clock()`), into a ring of 16. `kept_count` counts all those
ever kept; the newest is at `(kept_count - 1) % 16`, the one before at
`(kept_count - 2) % 16`, and so on, as far back as 16. Older ones are
written over: no memory to give back, nothing to move.

## Not seen

`unread` counts those kept since the list was last open. While it's
more than 0, the taskbar has a blue badge by the clock with the number
(99 at most). To make room, the taskbar's window buttons stop 28 pixels
sooner, and the clock painted each minute is painted with its badge.

## The list

A click on the clock (or on the badge) opens the list: desk's own
window, "Notifications", at the bottom right, over where they were
shown. Newest first, a row each: the time it came (here: step 167's
zone), from whom in bold, and under it what it said, on one line (its
`\n` a space). Opening it is seeing them: the badge goes. With the list
open, a new one goes in it at once, and isn't counted.

Clear empties it; Close closes it. It's a desk window like About or
the Trash's: `show_window(DO_HISTORY, ...)` with its own paint and
event functions, two buttons from `widgets.hob`.

## The test

`screen.py`'s notifications test goes on after the 5 seconds: the
badge says 6 (backup, one to four, Print Screen); a click on the clock
opens the list, Print Screen first, then "notify / four", and the first,
"Copied 12 files nothing left out", sixth; the badge is gone; Clear says
"No notifications yet."; Close closes it.

## What's next

Step 178: a Calendar, with things on its days that come as
notifications.
