# Step 95: a start menu

**Goal:** the start button opens a menu, with everything in it:

```
Programs        >  Welcome
                   Processes
Settings        >  Teal desktop, Night desktop, Sand desktop
About hobby_os
---------------
Shut Down       >  Back to the shell, Restart, Power off
```

The menu has a band on its left, the system's name written up it. The
item under the pointer is lit. An item with a small triangle opens a
submenu, to its right, as soon as the pointer is on it. A click on an
item does what it says and closes the menus. Esc, or a click anywhere
else, closes them too.

```bash
make screen
```

```
hobby> desk
```

## Menus as data

A menu is a list of items. An item has a label, a picture, and either a
submenu or an action:

```
struct Item {
    label: []const u8,                  // "": a separator
    icon: i64,                          // ICON_FOLDER...
    submenu: i64,                       // the menu it opens, or -1
    action: i64,                        // or what it does: DO_WELCOME...
}

struct Menu {
    items: [ITEMS]Item,
    count: i64,
    x: i64, y: i64, w: i64, h: i64,     // where it is, when it's open
    hot: i64,                           // the item lit, or -1
}
```

The menus are made once, at the start, one line per item:

```
add(START_MENU, "Programs", ICON_FOLDER, PROGRAMS_MENU, DO_NOTHING);
add(START_MENU, "Settings", ICON_SETTINGS, SETTINGS_MENU, DO_NOTHING);
add(START_MENU, "About hobby_os", ICON_HELP, -1, DO_ABOUT);
add(START_MENU, "", ICON_NONE, -1, DO_NOTHING);
add(START_MENU, "Shut Down", ICON_COMPUTER, SHUT_DOWN_MENU, DO_NOTHING);
add(PROGRAMS_MENU, "Welcome", ICON_WINDOW, -1, DO_WELCOME);
...
```

Their sizes come from their items: a menu is as tall as its items, and
the start menu's items are taller than a submenu's (30 pixels, 22).

Menus refer to each other by number, not by pointer. Numbers are easy
to compare ("is this submenu already open?"), and a table of four menus
needs nothing allocated.

## Open menus: a stack

At most three menus are open at once: the start menu, a submenu, and
one more. They're a stack:

```
open: [LEVELS]i64;                      // the menus open: the start menu,
depth: i64;                             // then submenus. 0: none
```

Opening a submenu at a level closes everything above that level first.
Closing from a level paints again where each menu was: they're gone
from the stack, so `paint` doesn't draw them, and what was under them
shows:

```
fn close_from(level: i64) {
    while depth > level {
        depth -= 1;
        m: *Menu = &menus[open[depth]];
        paint(m.x, m.y, m.w, m.h);
    }
}
```

`paint` draws the open menus last, in order: they're above the windows,
and each submenu is above the menu that opened it.

## Where a menu goes

The start menu goes above the start button, its bottom on the taskbar's
top. A submenu goes to the right of its item, its first item level with
it. Near the bottom of the screen (Shut Down's submenu) it moves up, so
it doesn't go under the taskbar:

```
m.x = ix + iw;
m.y = min(iy - 3, screen_height - TASKBAR_H - m.h);
```

## The pointer, with menus open

While menus are open, they take the pointer:

- **Moves** go to `menu_hover`. It looks at the open menus from the
  deepest down. In one of them, the item under the pointer is lit; if
  that item has a submenu, it opens; if it hasn't, the deeper menus
  close. Outside all of them, nothing changes: a submenu stays open
  while the pointer goes the long way round to it.
- **Clicks** go to `menu_press`. On an item: its action. On an item with
  a submenu: nothing more, the submenu is open already. Outside the
  menus: they close, and that's all the click does. It doesn't also
  raise the window under it: you were only closing the menu.

Only the menu whose lit item changed is painted again, not the screen.

## Text written upward

The band's text is the font's glyphs turned a quarter turn: each pixel
at (col, row) in its character goes to (x + row, pen - col), and the pen
goes up by each character's advance:

```
fn draw_up(f: *Font, x: i64, y: i64, text: []const u8, color: u32) {
    pen: i64 = y;
    for c: u8 in text {
        g: *Glyph = f.glyph(c);
        for row: i64 in 0..f.height {
            for col: i64 in 0..g.width {
                if f.data[g.rows + row * (g.width + 1) + col] == '#' {
                    gfx_rect(x + row, pen - g.left - col, 1, 1, color);
                }
            }
        }
        pen -= g.advance;
    }
}
```

Behind it, a vertical gradient: `mix`, from step 93's titles, one row at
a time.

## Icons from rectangles

Each item's picture is 16 by 16, a few `gfx_rect`s: a folder is a tab
and a body; a help sign is three overlapping rectangles that make an
octagon, with a bold "?"; the colour items show their colour. No image
files, no image format: that can come later.

## Shut Down: a new system call

"Back to the shell" is `exit(0)`. Restart and Power off are new: the
shell had `shutdown` and `reboot` as built-in commands, but a program
couldn't do either. System call 35 does:

```
sys_power:
    ...
    bnez    a0, 1f
    la      a0, msg_power_off
    call    uart_puts
    call    sbi_shutdown        # Doesn't return if it worked.
    j       2f
1:  la      a0, msg_restart
    call    uart_puts
    call    sbi_reboot
2:  li      a0, -1
```

In std.hob they're `power_off()` and `restart()`. Nothing needs saving
first: the block cache writes through (step 50).

Anyone can call it. A system with users would ask who's asking first.

## Settings

The desktop's colour is a variable now, not a constant. Settings has
three; choosing one paints the whole screen again. It's forgotten when
desk exits: remembering it would mean a file, and a format for it.

## Tests

screen.py's `test_start_menu`:

- the start button opens the menu above it: "Programs" and "Shut Down"
  pixel for pixel, the band's dark blue at its bottom;
- the pointer on Programs lights it and opens its submenu; on Welcome,
  Welcome is lit, and so is Programs, still;
- a click on Welcome closes the menus and brings Welcome to the front;
- Settings: a desktop of another colour;
- Esc, and a click elsewhere, close the menu, and the click does nothing
  else;
- About hobby_os opens a window;
- Shut Down, Back to the shell: the shell's prompt, desk exited cleanly;
- Shut Down, Power off: QEMU stops, with 0.

desk notices where the pointer is once a frame, every 20 ms. A test that
moves the pointer from one place to another must stay long enough at
each place for desk to see it: `slide` pauses at each point. And the
pointer must not cover the text being checked.

## Try it

```bash
make screen
```

```
hobby> desk
```

Open Programs, then Settings, going down the start menu: one submenu
closes as the other opens. Try Sand desktop. Then Shut Down, Power off.

### Exercises

- **Keyboard**: the arrows to move through a menu, Enter to choose,
  Right to open a submenu, Left to close it.
- **A delay**: real menus wait a moment before opening a submenu, so the
  pointer can cross other items on its way to it diagonally. Add one.
- **Programs from the disk**: list the programs in `/bin` in a
  submenu. Starting one needs `spawn`: what happens to the screen?
- **Remember**: save the desktop colour in a file, and read it when
  desk starts.

## Next

Windows with things inside you can press: buttons, and a calculator made
of them.
