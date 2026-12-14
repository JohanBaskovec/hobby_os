# Step 131: Bigger text

**Goal:** a setting for text that's easier to read. Start, Settings,
Bigger text: the Editor, Files and the Page Viewer show their text 15
pixels high, not 12. The windows already open change at once, and desk
remembers the choice.

```
hobby> desk
```

## A second size of the font

The desktop's font is drawn from DejaVu Sans by `tools/mkfont.py` (step
92), at 12 pixels, into `disk/sans.font`. A font file is pixels, not
outlines, so a font can't simply be scaled: 12 pixels drawn 1.25 times
bigger would be blurry or uneven. The way to get a bigger font is to
draw it again, from the same TrueType file, at the bigger size:

```
python3 tools/mkfont.py /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf \
    15 "Hob Sans" disk/sans_big.font
python3 tools/mkfont.py /usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf \
    15 "Hob Sans Bold" disk/sans_bold_big.font
```

The first line of each says how it came out: `font 13 10` for 12 pixels
(13 rows, 10 of them above the baseline), `font 16 12` for 15. Like the
first two, they are in `disk/`, so every new disk has them.

## Whose setting?

The setting is desk's: it's in its Settings menu, and in `/desk.txt`
(step 115), as a line:

```
text big
```

But the text is drawn by the programs, each in its own process, in its
own window's memory (step 100). desk can't change how the Editor draws;
it can only tell it. So the protocol learns two things
(`disk/window.hob`):

- **EVENT_HELLO**, the first message a program gets, has one more
  number: `args[4]` is 1 when the text is bigger. A program started
  after the change knows from the start.
- **EVENT_TEXT_SIZE** (12) tells the programs already running that it
  changed: 1 bigger, 0 not. desk sends it to each of them when the menu
  item is chosen (`tell_text_size`).

`window.hob` keeps the setting (`_win_big_text`), and gives the font that
goes with it:

```
fn window_text_font(bold: bool) -> ?*Font
```

It loads each of the four fonts (sans, bold, and both bigger) the first
time it's asked for one, and keeps it: switching back and forth doesn't
load them again (`alloc` never frees). If the bigger font isn't
on the disk, the usual one is given.

## What gets bigger

Not everything. The setting is for TEXT: what you read in a window, a
file's lines, a page, a folder's list. Each of these programs now has
two fonts, the usual one for its own frame (status bar, buttons, the
address field, dialogs), and the text's:

| Program     | Bigger                       | Same                          |
|-------------|------------------------------|-------------------------------|
| Editor      | the text                     | status bar, errors list, dialogs |
| Files       | the list's rows              | the path, the header, status  |
| Page Viewer | the page, bold and headings  | address, Back, status         |

The frames keep their sizes because their geometry is fixed: a status
bar is 22 pixels high, a button 24. Text 16 pixels high still fits in
them, but a frame that grows has to move everything below it. That's a
bigger change (see the exercises); the text is where size matters most.

desk's own title bars and menus, the Terminal (a fixed grid of 8 x 16
cells) and the Calculator don't change either.

## Line heights follow the font

A bigger font needs taller lines. Each program had its line height as a
constant: `LINE_H` 16 in the Editor, 18 in the Page Viewer, `ROW_H` 20
in Files. Now each is a variable, worked out from the font:

```
fn set_text_font() {
    f: ?*Font = window_text_font(false);
    if f != null {
        text_font = f;
    }
    line_h = text_font.height + 3;      // 16, or 19
}
```

Every place that used the constant for the text now uses the variable:
drawing the lines, finding the line under a click (`cursor_at`), how
many lines the box shows (`rows`), scrolling by a page. The rest (the
Editor's list of errors) keeps the constant.

The Page Viewer's underline for a link sat at `y + 15`, under the 13
pixels of letters: now it's `y + page_line - 3`, under the letters
whatever their size. A list's bullet is in the middle of the line the
same way.

## At once

When EVENT_TEXT_SIZE comes, `window_next` notes the new setting, and the
program sees the event:

```
} else if m.kind == EVENT_TEXT_SIZE {   // Bigger text, or not (131).
    set_text_font();
    first_line = clamp(first_line, 0, last_top(ih));
    editor_changed();
```

It takes its font again, and draws again. The scroll position is
clamped: with bigger lines, fewer fit, and the last line the text can
scroll to changes.

## The tests

`tests/screen.py`, `test_bigger_text` (and `test_settings`, whose items
moved up by 30 pixels: Settings has a line and an item more):

- Bigger text, then the Editor: two lines typed, drawn in the 15-pixel
  font, 19 pixels apart; the status bar is still in the usual font.
- Normal text, chosen while the Editor is open: its lines, in the usual
  font, at once.
- Bigger again: `/desk.txt` has `text big`.
- desk again, a new Editor: bigger from the start (EVENT_HELLO).

## Exercises

1. Bigger frames: make the status bars and the Editor's dialog as tall as
   their font needs (`STATUS_H` from the font), and check every place
   that adds it up.
2. The Terminal: draw its cells with the 8 x 16 font at scale 2 (that's
   16 x 32), or make a monospaced font with `mkfont.py` from
   DejaVuSansMono, and work out the columns from it.
3. Three sizes: small (10), normal, big; the setting becomes a number,
   and `window_text_font` takes it.
4. desk's own text: menus and title bars, bigger, with their heights.
