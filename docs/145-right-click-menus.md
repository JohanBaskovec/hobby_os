# Step 145: right-click menus

**Goal:** the right button opens a menu where the pointer is, for
what's under it. On the desktop: programs and settings. On an icon:
Open (and for the Trash, Empty Trash). On a window's title or its
taskbar button: Restore, Minimize, Maximize, Close. Inside a program's
window: the program's own menu, if it has one: Files and the Editor do.

```
 the desktop          a title, a taskbar button      a row in Files
+----------------+   +----------+                   +------------+
| > Terminal     |   | Restore  |                   | Open       |
| [] Files       |   | Minimize |                   |------------|
|----------------|   | Maximize |                   | Cut        |
| Settings     > |   |----------|                   | Copy       |
| ? About        |   | Close    |                   | Paste      |
+----------------+   +----------+                   |------------|
                                                    | Rename     |
                                                    | Delete     |
                                                    |------------|
                                                    | New Folder |
                                                    +------------+
```

## The right button

The mouse's buttons come to desk as keys (step 91): `BTN_LEFT`,
`BTN_RIGHT`, and the wheel. Until now `BTN_RIGHT` went nowhere: desk
only acted on the left one, and passed keys below `BTN_LEFT` to the
window in front. Now its press calls `right_press`:

```
if key == BTN_LEFT {
    press();
} else if key == BTN_RIGHT {
    right_press();
}
```

`right_press` closes a menu that's open, then asks what's under the
pointer, in the order `press` asks it: the taskbar, a window, the
desktop's icons, the desktop itself.

## desk's menus: one more

desk's menus are a table of `Menu`s (step 95): the start menu, its
submenus, and `PROGRAM_MENU`, which is filled from a program's menu bar
when one opens (step 102). A right-click menu is one more,
`CONTEXT_MENU`, filled each time from what was clicked:

```
fn title_menu(i: i64) {
    w: *Window = &windows[i];
    context_window = w.id;
    if w.minimized || w.maximized {
        add(CONTEXT_MENU, "Restore", ICON_NONE, -1, DO_RESTORE);
    }
    if !w.minimized {
        add(CONTEXT_MENU, "Minimize", ICON_NONE, -1, DO_MINIMIZE);
    }
    if !w.maximized && !w.fixed {
        add(CONTEXT_MENU, "Maximize", ICON_NONE, -1, DO_MAXIMIZE);
    }
    add(CONTEXT_MENU, "", ICON_NONE, -1, DO_NOTHING);
    add(CONTEXT_MENU, "Close", ICON_NONE, -1, DO_CLOSE);
}
```

The menu has only the items that do something: a minimized window
can't be minimized. The window is kept by its `id`, not its place in
`windows`: places change when windows are raised, and the window could
even close while its menu is open. `window_action` finds it again when
an item is chosen, and does nothing if it's gone.

The desktop's menu has a submenu, Settings: the same `SETTINGS_MENU`
the start menu opens. Submenus opened on the right of their item; a
right-click menu can be at the right edge of the screen, so now a
submenu with no room on the right opens on the left.

`open_here` puts a menu's corner at the pointer, moved left if it
would leave the screen, and above the pointer if it would go under the
taskbar: a taskbar button's menu always opens upwards.

Everything else is the start menu's: hovering lights items, a click
chooses one, Esc or a click elsewhere closes it.

## A program's own menu

desk doesn't know what's under the pointer in Files: a row, which
file. The program does. So a right click in a program's window is two
things:

1. desk tells the program where: `EVENT_CONTEXT`, x and y in its
   inside. Files chooses the row there (unless it's one of several
   chosen already: then the menu is for all of them, as Delete is).
2. desk opens the program's menu there, at once. The program gave its
   items earlier, as it gives its menu bar's:

```
window_context_menu(win, "Open\n\nCut\nCopy\nPaste\n\nRename\nDelete\n\nNew Folder");
```

`window_context_menu` is `window_menu` with one more menu number,
`MENU_CONTEXT` (4: the bar has 0 to 3). desk keeps it with the bar's
menus, but doesn't add it to the bar. When an item is chosen, the
program hears it the same way as a bar menu's: `EVENT_MENU`, the menu
(`MENU_CONTEXT`), the item.

Why not ask the program for its menu at the click, and wait? desk
never waits for a program: a stuck one would freeze the desktop (step
109). The menu is known in advance, and `EVENT_CONTEXT` is only news.
The two messages race: desk may draw the menu before Files draws the
row chosen. That's fine: they're both on the screen a frame later.

The Editor's menu is its Edit menu's first items, in the same order,
so it needs no new code: `MENU_CONTEXT` goes where Edit's items go.

```
} else if m.kind == EVENT_MENU && (a == 1 || a == MENU_CONTEXT) {
    edit(b);
```

Files' items come from both its menus: `context_item` maps each to the
File menu's action or the Edit menu's.

## Empty Trash, from the desktop

The Trash's icon has Empty Trash. Deleting for good asks first, and
Files has that dialog (step 140), so desk starts `files -empty`: Files
opens `/trash`, and when its window has its size, asks. desk doesn't
need a dialog of its own.

## The test

`tests/screen.py`'s `test_right_click`: a right click on the desktop,
and Files from its menu; on Files' title, Minimize: its title is gone;
on its taskbar button, Restore: back. In `/junk`, a right click on
`a.txt` chooses it, and Delete from Files' menu moves it to the Trash.
On the Trash's icon, Empty Trash: Files in `/trash`, asking; Enter, and
"Emptied the Trash: 1 deleted".

## What's next

Step 146: the keyboard. Alt-Tab between windows, keys for the start
menu and for the windows.
