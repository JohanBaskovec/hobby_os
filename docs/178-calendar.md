# Step 178: a calendar

The Clock (step 160) has alarms, the same minute every day. Things
happen on one day, though: a dentist on the 3rd, dinner on the 24th.
Start, Programs, Calendar:

```
 ┌ Calendar ─────────────────────────────┐
 │ [<]        December 2026         [>]  │
 │  Mo   Tu   We   Th   Fr   Sa   Su     │
 │       1    2    3    4    5    6      │
 │       ·                               │
 │  7    8    9    10   11   12   13     │
 │  14  [15]  16   17   18   19   20     │
 │  21   22   23   24   25   26   27     │
 │                 ·                     │
 │  28   29   30   31                    │
 │                                       │
 │ Thu 2026-12-24                        │
 │ [18:00 Dinner at Ana's      ] [ Add ] │
 │   18:00 Dinner at Ana's            x  │
 └───────────────────────────────────────┘
```

## The program

`user/agenda.hob`. Its window says "Calendar", but the program can't be
called `calendar`: `calendar.hob` is the library of dates (step 93) that
it imports, and a program's name is its file's.

Everything in it is a day number, as `days_of` counts them: 0 is
1970-01-01. The month shown is a year and a month; the grid starts at
the Monday on or before its 1st:

```
first: i64 = days_of(shown_year, shown_month, 1);
return first - (weekday_of(first) + 6) % 7;     // (weekday_of: 0 Sunday)
```

and has 6 rows of 7, enough for any month (a 31-day month starting on a
Sunday needs all 6). A cell whose day is in another month stays empty.
`date_of(day * 86400)` gives a day's year, month and day back. Today is
framed in blue and written in bold, Saturday and Sunday are greyer, the
day picked is light blue, and a day with something on it has a red dot.

The month's name comes from one string constant (step 169) and a table
of where each name ends, `MONTHS[MONTH_ENDS[m - 1]..MONTH_ENDS[m]]`.

## Events

Under the grid: the day picked, a field, and what's on that day,
sorted by time. Type `0930Dentist`: as in the Clock, the `:` comes by
itself after the hour, and here a space after the minute too. Enter or
Add puts it on the day picked: `add_event` finds its place, so they stay
sorted by day, then minute. A click on an event's x takes it away. At
most 32 events, 40 characters each.

They're kept in `/events.txt`, a line each, written whole after each
change:

```
2026-12-03 09:30 Dentist
2026-12-24 18:00 Dinner at Ana's
```

## The notification

An alarm that only rings while its window is open is easy to miss, so
desk does it: each minute, when it draws its clock again, `remind` reads
`/events.txt` and looks for lines that start with this minute, here
(`format_date`'s "Thu 2026-12-24 18:00:07", bytes 4 to 20). Each is a
notification from "Calendar", "18:00 Dinner at Ana's", and since step
177 it's kept in the list too. The Calendar's window can be closed.

## The test

`screen.py`'s calendar test writes an event at this minute into
`/events.txt` and starts desk: a notification from Calendar. Then the
window: this month's name, today framed with a dot, today's event under
the grid; `>` gives the next month's name, `<` twice the one before.
The 1st picked: its date, "(nothing)". `1800Late` and `0930Dentist`
typed: sorted, Dentist first, and a dot on the 1st; Late's x takes it
away. `/events.txt`: the two lines left, sorted.

## What's next

Step 179: several desktops.
