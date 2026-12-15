# Step 146: Alt-Tab, and keys for windows

**Goal:** the desktop works without the mouse. Alt-Tab goes from
window to window; Alt-F4 closes the one in front; the logo key opens
the start menu, and the arrows and Enter choose in it; F10 opens the
front window's menu bar.

| keys              | what they do                                   |
|-------------------|------------------------------------------------|
| Alt-Tab           | a list of the windows; Tab again, the next     |
| Shift-Alt-Tab     | the one before                                 |
| (Alt let go)      | the window chosen, in front (even minimized)   |
| Esc, Alt held     | the list closes, nothing changes               |
| Alt-F4            | the window in front closes, as its X does      |
| the logo key      | the start menu (Ctrl-Esc too)                  |
| F10               | the front window's first menu, from its bar   |
| Up, Down          | in a menu: the item before, after              |
| Right, Left       | a submenu opens, closes; in a bar, the next    |
| Enter             | the item lit: done                             |

## Whose key is it?

Until now desk kept only Esc, to close a menu; every other key went to
the window in front (step 105). Now a key goes through `desk_key`
first:

```
} else if desk_key(key) {
    key_window[key] = 0;
} else if key == KEY_ESC && depth > 0 {
    close_menus();
} else if ... {
    w.event(w, EVENT_KEY, key, ...);    // the window's
}
```

`desk_key` returns true for the keys desk keeps; they never reach the
window. `key_window` remembers which window a key went down in, so its
release goes there too (step 108): a key desk kept is released to no
one.

The modifiers aren't keys of their own for desk: Alt goes to the window
in front, as Shift does, and desk looks at `held[]` to see if it's down
when Tab or F4 comes. That's why Alt-F4 never reaches a program, but
Alt alone still does.

gfx.hob got the codes it needs: `KEY_LEFTALT` (56), `KEY_RIGHTALT`
(100), `KEY_F4` (62), `KEY_F10` (68), `KEY_LEFTMETA` (125),
`KEY_RIGHTMETA` (126). They're Linux's: the kernel's keyboard (step 32)
passes every code below 512 as it comes.

## Alt-Tab

The list is drawn by `paint`, over everything, while `switching` is
true, as the menus are: a row for each window, the front one first,
the chosen one lit.

```
fn switch_step(back: bool) {
    if !switching {
        switching = true;
        switch_pick = 0;
    }
    if back {
        switch_pick = (switch_pick + count - 1) % count;
    } else {
        switch_pick = (switch_pick + 1) % count;
    }
    paint_switcher();
}
```

The first Tab chooses 1: the window behind the front one, the one you
were in before. Alt-Tab, Alt-Tab, Alt-Tab goes back and forth between
two windows; holding Alt and pressing Tab twice reaches the third.

Nothing moves while the list shows. The windows are only raised when
Alt is let go: `switch_done` brings the chosen one to the front, back
on the screen if it was minimized. desk sees Alt's release as a key
going up (a negative code from `gfx_key`).

## Menus by keys

The menus keep a lit item, `hot`, for the mouse (step 95). The keys
move it:

- **Up and Down** go to the item before or after, around the end, past
  the lines across.
- **Right**, on an item with a submenu, opens it and lights its first
  item; **Left** closes the deepest one. In a menu bar's menu, where
  there's no submenu, Right and Left open the bar's next menu or the
  one before (`bar_step`).
- **Enter** does what a click does: the action, or for a program's
  menu, `EVENT_MENU` with the item.

The logo key opens the start menu with Programs lit. F10 opens the
front window's first bar menu (the menu bar is desk's: step 102),
through `open_bar_menu`, which a click on the bar calls too now.

## Alt-F4

Alt-F4 is the front window's close button: `window_action(DO_CLOSE)`,
which the title's right-click menu uses (step 145). A program's window
is asked (`EVENT_CLOSE`: the Editor may want to save), one that's not
responding gets the End It dialog, and desk's own close at once.

## The test

`tests/screen.py`'s `test_keys`: with the Calculator and the Editor
open, the Editor in front, Alt-Tab shows the list with the Calculator
lit, and letting Alt go brings it to the front; Alt-F4 closes it. The
logo key, Down, Down, Enter: About. In the Editor, "abc", then F10
(File), Right (Edit), Down four times (Select All), Enter, and "x"
replaces it all.

## What's next

Step 147: a picture as the desktop's wallpaper.
