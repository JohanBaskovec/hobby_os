# Step 167: local time

**Goal:** the time here, not in UTC: `date`, `ls -l`, Files, the Clock
and the taskbar's clock.

```
hobby> zone +01:00 eu
+01:00 eu: Tue 2026-12-15 11:42:07 UTC+01:00
hobby> date
Tue 2026-12-15 11:42:09 UTC+01:00
hobby> zone utc
UTC: Tue 2026-12-15 10:42:12 UTC
```

## The clock stays in UTC

The board's clock (system call 34) counts seconds since 1970 in UTC, and
so do the file system's times (step 138). They don't change: a file
written in Paris and read in New York was written at one moment, and
UTC names it. What changes is only how it's *shown*: the hours of a
moment depend on where you are. So the kernel knows nothing of zones;
`calendar.hob`, the programs' library, does.

## /zone.txt

A line: the offset from UTC in winter, and when summer time is.

| line | where | summer |
|---|---|---|
| `+01:00 eu` | Paris, Berlin, Rome | +02:00 from the last Sunday of March to the last of October, at 01:00 UTC everywhere in the Union at once |
| `+00:00 eu` | London, Lisbon | +01:00, the same days |
| `-05:00 us` | New York | -04:00 from the second Sunday of March to the first of November, at 02:00 here: each zone in turn |
| `+05:30` | Mumbai | none |
| `+09:00` | Tokyo | none |

No file: UTC, as before. `zone` writes it, after checking it's one
(`zone +01:00 eu`), shows it (`zone`), or removes it (`zone utc`).

Real systems keep the whole history of every place (the tz database:
Paris had no summer time from 1946 to 1975; the US moved its dates in
2007), by name: `Europe/Paris`. Two rules and an offset cover most of
today's clocks, in a line anyone can read.

## calendar.hob

- `zone_load()` reads /zone.txt into a `Zone`: its offset, in seconds,
  and its summer rule.
- `zone_offset(&z, t)`: the seconds to add to t for the time here. For
  summer time it needs the year's dates: "the last Sunday of March" is
  `days_of(year, 3, 31)`, less its weekday. `days_of` is `date_of`'s
  other way: a date to a day count, in the same eras of 400 years.
- `local_of(&z, t)`: the `Date` here: `date_of(t + zone_offset(&z, t))`.
- `format_zone`: "UTC", "UTC+05:30", "UTC-04:00".

In October an hour happens twice in Paris: 02:00 to 02:59 in summer
time, then again in winter time. Going from UTC to the time here, that's
no trouble: each moment has one offset. (The other way, from "02:30
here" to UTC, would be ambiguous; nothing needs it yet. The Clock's
alarms are compared in the time here, minute by minute.)

## The programs

`date` and `ls -l` load the zone once; Files when it starts. The Clock
and desk load it again each minute, so `zone` changes them within a
minute, without a restart. The Clock shows the zone after the date
("UTC+05:30") and rings its alarms in the time here.

## The test

`calendar.hob`'s tests: `days_of`; zones read; both summer rules, a
second before and at each change; the zone written. tests/shell.py:
`zone +05:30`, then date and `ls -l` 5 hours 30 later than UTC;
`zone -05:00 us`; what isn't a zone; `zone utc`. tests/screen.py: the
Clock at UTC+05:30, its zone, and the taskbar's clock.

## What's next

Step 168: every key.
