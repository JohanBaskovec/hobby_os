# Step 129: Icons on the desktop

**Goal:** the desktop is no longer empty. On its right, a column of
icons: Files, Terminal, Editor, Page Viewer, Pictures, Sketch,
Calculator. Click one to choose it, double-click it to start its program,
drag it anywhere, and desk remembers where.

```
hobby> desk
```

## Pictures twice as big

The Start menu has drawn 16 x 16 pictures since step 95: `draw_icon`
draws each one from a few rectangles. On the desktop they should be
bigger, 32 x 32, and a second set of drawings would be twice the work.

So each rectangle now goes through `icon_rect`, which takes it in the
icon's own pixels, (dx, dy) from its corner, and multiplies everything by
a scale:

```
fn icon_rect(x: i64, y: i64, dx: i64, dy: i64, w: i64, h: i64, color: u32) {
    gfx_rect(x + dx * icon_scale, y + dy * icon_scale,
             w * icon_scale, h * icon_scale, color);
}
```

`icon_scale` is 1 for the menus, and `draw_desk_icon` sets it to 2 while
it draws. The text in a picture (the Terminal's `>`, the help's `?`)
scales the same way: `gfx_text` already took a scale.

Every pixel becomes a 2 x 2 square, so the icons look blocky. That's the
style: an icon is a sign, not a photograph. A program that wants finer
pictures would need real 32 x 32 drawings, a BMP each (step 128) for
example.

One new picture: the Page Viewer had a plain window; now it has a page
with a globe on it, in the menu too.

## Where an icon is

```
struct DeskIcon {
    label: []const u8,      // "Page Viewer": under it
    name: []const u8,       // "view": in /desk.txt
    picture: i64,           // ICON_PAGE
    action: i64,            // DO_VIEW: what a double click does
    x: i64,                 // its place: 76 x 64
    y: i64,
}
```

Each icon has a place, a cell of 76 x 64 pixels: the picture at the top
in the middle, the name under it. The cell is what the mouse hits, so a
click on the name counts, and one between two icons doesn't.

`make_icons` puts them in a column, 8 pixels from the right edge and from
the top. The right side, because windows open on the left (the Welcome
window, step 93; programs at (100, 50)), and the icons should be seen.

The name is white with a black shadow one pixel down and right, so it can
be read on any desktop colour (step 115 lets you choose it). A chosen
icon's name is on dark blue, like a selected row in Files.

## Under the windows

`paint` draws, from the back: the desktop, the icons, the windows, the
taskbar, the menus. The icons are part of the background: a window over
one hides it, and moving the window shows it again, with no more work
than for the desktop's colour. `paint` is asked for a rectangle, and
draws only the icons that touch it.

## Clicks and double clicks

A press that hits no window used to do nothing. Now it goes to
`press_desktop`:

```
k = icon_at(mouse_x, mouse_y)       the one hit, or -1
chosen_icon = k                     (none, if it's the desktop)
twice on the same one, in 400 ms:   act(its action): the program starts
otherwise:                          it's held, the pointer may drag it
```

`act` is the Start menu's: an icon does exactly what its menu item does,
`DO_TERMINAL` starts the Terminal. The time between two clicks is
`DOUBLE_CLICK_MS`, the title bars' (step 94).

## Dragging, and keeping

While the button holds an icon, `frame` calls `drag_icon`: its place
follows the pointer, keeping where it was taken (an icon taken by its
right side stays under the pointer by its right side). It can't go under
the taskbar or off the screen. Each move repaints two rectangles: the old
place, now showing what was behind, and the new one.

When the button is released, if the icon moved, `save_settings` writes
`/desk.txt` (step 115). Only the icons that aren't in their first place
are written:

```
colour 0 128 128
icon pictures 462 480
```

When desk starts, `load_settings` reads the line and moves the icon. A
place that doesn't fit the screen any more (a smaller screen) is pulled
back inside it.

## The tests

`tests/screen.py`, `test_desktop_icons`:

- Files, Terminal and Calculator's names are where they should be, and
  the folder's yellow is drawn twice as big: two pixels for each of the
  menu's.
- A click on the Terminal: its name on dark blue.
- A double click: the Terminal starts, its `sh>` prompt.
- Pictures dragged to (500, 496): its name is at its new place, and the
  old place is the desktop's colour.
- `/desk.txt` has `icon pictures 462 480`.
- desk again: Pictures is still there.

## Exercises

1. Arrange: an item in the Settings menu that puts every icon back in
   its column.
2. Snap: when an icon is put down, move it to the nearest point of a
   76 x 64 grid, so the desktop stays tidy.
3. Keyboard: with an icon chosen, the arrows choose the next one, and
   Enter starts it.
4. Files on the desktop: a folder, `/desktop`, whose files are shown as
   icons too, with the file's picture from Files (step 107).
