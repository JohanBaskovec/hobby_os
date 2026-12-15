# Step 180: themes

Since step 93 the front window's title has been a gradient from dark
blue to blue, the others' grey, and the start button's square orange.
Now those colours are a theme, and there are four: Classic (as before),
Forest, Plum and Slate.

| Theme   | the front title       | the others'           | the mark |
|---------|-----------------------|-----------------------|----------|
| Classic | `000080` to `1084d0`  | `808080` to `b5b5b5`  | `e8743b` |
| Forest  | `0c4a1c` to `3c9a50`  | `7a8a7a` to `b8c4b8`  | `d8a020` |
| Plum    | `4a1050` to `a050b0`  | `8a7a8a` to `c4b8c4`  | `40b0a0` |
| Slate   | `303840` to `708090`  | `888888` to `c0c0c0`  | `e05050` |

## Constants become globals

`ACTIVE_LEFT`, `ACTIVE_RIGHT`, `INACTIVE_LEFT`, `INACTIVE_RIGHT` and
`LOGO` were constants; they're globals now, `active_left`..., with the
same values to start with. Nothing else changes where they're used, and
they're used in more places than the titles: the lit item in a menu, the
start menu's band, Alt-Tab's choice, a menu bar's open title, the
selection on the desktop's icons, About's bars. A theme changes all of
them at once.

The themes are a table, five colours each:

```
THEME_COLORS: [_]u32 = {
    0x000080, 0x1084d0, 0x808080, 0xb5b5b5, 0xe8743b,
    0x0c4a1c, 0x3c9a50, 0x7a8a7a, 0xb8c4b8, 0xd8a020,
    ...
};
```

and `use_theme` copies theme k's five into the globals.

## In Settings

Settings' first item says which theme it is, "Theme: Classic"; a click
goes to the next one, and the screen is painted again. The menu opens
upward from the taskbar, so an item added at its top leaves the others
where they were. `keep_label` writes the item's text, as it does Keep
window places' and Bigger text's.

`/desk.txt` keeps it, a line: `theme forest`. Classic isn't written
down, so a file from before step 180 means what it meant.

## Programs

A program's window has its title drawn by desk, so a theme reaches every
program without them knowing. What's inside is theirs: the widgets'
grey buttons (step 96) stay grey.

## The test

`screen.py`'s themes test: the Clock's title dark blue; Settings' first
item, "Theme: Classic"; a click: Forest, the title dark green, the mark
gold, and `theme forest` in `/desk.txt`. desk started again reads it.
Plum, Slate, then Classic again, which `/desk.txt` doesn't mention.

## What's next

That's the four groups of steps 165-180 done. More ideas are in the
README's list.
