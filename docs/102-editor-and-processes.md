# Step 102: the Editor and Processes: menus and dialogs across processes

**Goal:** the last of desk's big windows leave it. The Editor (step 97)
is a program, `editor`, with two windows: itself, and the dialog that
asks for a file's name. Processes is a program, `processes`, which draws
itself again each second. desk keeps only what's desk's: the frames, the
taskbar, the start menu, Welcome and About. And it draws the programs'
MENUS for them.

```
hobby> desk
```

Processes, at the start, has a line for itself: `processes` (PID 2,
just after booting).
Programs, Editor: the same Editor, its File menu, its Save As dialog;
step 97's tests pass, every one, unchanged. File, Exit: its process ends.

desk.hob is 1712 lines, down from 2275 at step 100. editor.hob is 585,
processes.hob 100.

## Three new things to say

Moving the Editor's code out is mostly copying. What it used of desk's
isn't:

1. **Ctrl.** Ctrl-S saves: the Editor looked at desk's `held` table, the
   keys down. A program has no such table: it only gets the keys desk
   sends. So desk says, with each key, which of Shift and Ctrl are held:
   EVENT_KEY's third number, `MOD_SHIFT | MOD_CTRL`.
2. **The menu.** The Editor's File menu was one of desk's menus: drawn
   over every window, on top of the Editor's own pixels, closed by a
   click anywhere. A program can't draw outside its window.
3. **The dialog.** A second window, which must appear in front of the
   Editor. The Editor doesn't know where its window is on the screen:
   desk moves it, and doesn't say.

## A menu bar that's desk's

The first way that comes to mind: the program draws its menu bar in its
window; on a click there, it asks desk "open this menu here, with these
items", and desk answers with the item chosen.

Try it with step 97's test: click File, then, a twentieth of a second
later, click Save. The first click goes to desk, then to the Editor, which
runs, and sends its request; desk opens the menu. If the Editor takes
longer than the twentieth of a second, the second click comes to desk
before the menu is open: it lands in the text, and moves the cursor.
Two processes, and a user faster than their round trip.

So desk owns the menu bar. The program describes it once, when its
window opens:

```
window_menu(editor, 0, "File\nNew\nOpen...\nSave\nSave As...\n\nExit");
```

menu 0 of the bar, its title, then its items, a line each, "" a line
across. desk keeps the text (`menus` in the program's Client), draws the
bar above the inside, and opens the menu at once when the title is
clicked, without asking anyone:

```
} else if w.bar > 0 && mouse_y < w.y + EDGE + TITLE_H + 1 + BAR_H {
    press_bar(w);                   // Its menu bar (step 102).
```

When an item is chosen, the program hears about it, then: EVENT_MENU,
the menu and the item.

```
} else if m.kind == EVENT_MENU {
    act(b);                         // (a: the menu, File, the only one)
```

That's how Windows does it: the menu bar is part of the window's frame,
the system's to draw (its "non-client area"); the program learns which
item was chosen (WM_COMMAND). The Mac puts every program's menu bar at
the top of the screen, the system's too.

A window that gets a menu bar grows by its height: the inside stays the
size the program asked for. So the Editor's window is where it was in
step 97, its bar at the same pixels, its text box too: the Editor's
inside is 20 pixels lower, and the Editor draws from 0 what it drew from
20 before.

The one menu slot desk has for programs, PROGRAM_MENU, is filled from
the text when it opens (`press_bar`). The items' labels are slices of
the text desk keeps: nothing to copy. The menu is closed as desk's own
are; `close_menus` tells the program if an item was chosen:

```
if first == PROGRAM_MENU && menu_client >= 0 {
    ...
        paint(w.x, w.y, w.w, EDGE + TITLE_H + 1 + BAR_H);
        if menu_choice >= 0 {
            tell(w, EVENT_MENU, menu_bar, menu_choice);
        }
```

## A dialog, in front of its window

```
d: ?*Win = window_dialog(title, 332, 113, editor);
```

`window_dialog` opens a window that can't change size, and says which of
the program's windows it's about: REQUEST_OPEN's seventh number, the
window's number + 1. desk puts it where the Editor's dialog always went,
in front of that window:

```
if over >= 0 {
    x = windows[over].x + (windows[over].w - ww) / 2;
    y = windows[over].y + 60;
}
```

X11 calls it a "transient" window, Windows an "owned" one: the window
system knows the two belong together.

The dialog is the program's window 1: its events come with `window` 1,
and the Editor's main loop sends them to `dialog_event`. Its buttons are
widgets.hob's (step 101). OK closes it (REQUEST_CLOSE), and the Editor's
window is in front again: it was the one under it.

## Processes: waiting with a timeout

Processes showed what std.hob's `processes` says, once a second, desk
drawing it again. As a program, it has no frames to count.
It waits for desk, a second at most:

```
next: i64 = uptime() + 1000;
while true {
    m: Message = window_wait(max(next - uptime(), 0));
    ...
    if m.kind == EVENT_SIZE || (m.kind == EVENT_NONE && shown) {
        draw();
        window_show(win, 0, 0, win.w, win.h);
    }
    if uptime() >= next {
        next = uptime() + 1000;
    }
}
```

`window_wait` is `poll` on its input with a timeout (step 85): EVENT_NONE
when nothing came. A window that changes on its own, a clock, a game,
does the same.

desk starts it when it starts, as it opened its window before. It
arrives a moment later: its window shows when the program has drawn it.
In the table, `processes` is running when it draws (it's the one asking),
and desk is sleeping, in its `poll`.

## What desk is now

- frames, title bars, their buttons; dragging, resizing, maximizing;
- the taskbar, the clock, the start menu and its submenus;
- menu bars, and their menus, for programs;
- two windows of its own, Welcome and About, which only show text;
- for each program: two pipes, its windows' memory, their titles and
  menus.

That's a WINDOW MANAGER and a window server in one. X11 splits them: the
server draws what it's told, and a window manager, another program,
draws the frames and decides where windows go.

## Tests

- `tests/screen.py`: step 97's Editor tests, all of them, on the Editor
  as a program: the menu, Ctrl-S, the dialog, the scroll bar; File,
  Exit, and its process gone from Processes. Processes in its own table
  at the start. From the shell, `editor` and `processes` say they need
  desk. Step 100's and 101's checks find greeter and the Calculator one
  line lower in Processes: processes is above them now.

## Try it

Give greeter a menu bar: "Greeter\nClear\nAbout" and do something for
each item. desk needs no change.

### Exercises

- **Two menus**: add an Edit menu to the Editor, with "Select all" and
  "Delete line". desk has room for 4 menus in a bar.
- **Keyboard**: Alt-F opens the File menu. Whose is that key, desk's or
  the program's?
- **Owned**: desk knows the dialog is the Editor's. Make minimizing the
  Editor minimize its dialog too, and clicking the Editor bring the
  dialog to the front (a dialog should stay in front of its window).

## Next

A program that crashes, or is killed, or hangs: desk must stay up. And
desk itself ending must end its programs.
