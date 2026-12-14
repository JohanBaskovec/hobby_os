# Step 101: the Calculator, a program of its own

**Goal:** the Calculator leaves desk. It's a program, `calculator`, in a
window of its own (step 100). It looks the same and works the same:
step 96's tests pass without a change. Only now it's a process.

```
hobby> desk
```

Start, Programs, Calculator. In Processes: `calculator`, with its own
PID and its own memory. From the shell, it has nothing to show:

```
hobby> calculator
calculator: start it from desk (Start, Programs, Calculator)
```

## What moves, and where

The Calculator of step 96 was three things in desk.hob:

- its arithmetic: already a library, disk/calc.hob, with its own tests;
- its buttons: a `Button` structure, `button_event` (pressed in while
  held, acting when let go), `push_button`, and the boxes they're drawn
  with, `raised`, `button`, `sunken`. The Editor's dialog (step 97) uses
  them too;
- its face: where the buttons go (`calc_layout`), the display, and what
  a key does (`calc_key`).

The buttons go into a new library, **disk/widgets.hob**: desk still
needs them for its dialog, and every program in a window wants the same
look. The colours go with them: FACE, LIGHT, WHITE, SHADOW, BLACK. desk
imports widgets.hob and loses its own copies.

The face goes into **user/calculator.hob**: 158 lines. desk is 180 lines
shorter.

```
calculator.hob  -- its face: the layout, the display, the keys
  calc.hob      -- the arithmetic (step 96)
  widgets.hob   -- the buttons, the boxes (step 101)
  window.hob    -- the talking to desk (step 100)
  gfx.hob       -- drawing, on the window's memory (step 99)
```

## A button that doesn't know about windows

In desk, `button_event` drew the button again itself, with desk's
`repaint`, and kept which window's button was held by its id:

```
fn button_event(w: *Window, list: []Button, kind: i64, x: i64, y: i64) -> i64 {
    ...
        repaint(w, list[i].x, list[i].y, list[i].w, list[i].h);
```

widgets.hob can't: in a program, "draw it again" means drawing in the
window's memory and then telling desk, `window_show`. So the widget
doesn't draw. It says what changed, and the caller draws:

```
fn button_event(owner: i64, list: []Button, kind: i64, x: i64, y: i64) -> (i64, i64) {
    i: i64 = button_at(list, x, y);
    if kind == EVENT_PRESS && i >= 0 {
        _held_owner = owner;
        _held_button = i;
        _held_over = true;
        return -1, i;
    } else if kind == EVENT_MOVE && _held_owner == owner && (i == _held_button) != _held_over {
        _held_over = !_held_over;       // On it, or off it: drawn again.
        return -1, _held_button;
    } else if kind == EVENT_RELEASE && _held_owner == owner {
        _held_owner = -1;
        if i == _held_button {
            return i, i;
        }
        return -1, _held_button;
    }
    return -1, -1;
}
```

Two results: the button that acts (let go on it), and the button to
draw again (it went in, or came out). `owner` is any number that says
which window: desk passes its windows' ids, a program its window's
number. The events, EVENT_PRESS and the others, are window.hob's: the
same numbers in desk and in the programs, since step 100.

desk wraps it for its own windows:

```
fn window_button_event(w: *Window, list: []Button, kind: i64, x: i64, y: i64) -> i64 {
    acted: i64, again: i64 = button_event(w.id, list, kind, x, y);
    if again >= 0 {
        b: *Button = &list[again];
        repaint(w, b.x, b.y, b.w, b.h);
    }
    return acted;
}
```

and the Calculator draws the button on its pixels, then shows that part:

```
acted: i64, again: i64 = button_event(0, buttons[..], m.kind, m.args[0], m.args[1]);
if again >= 0 {             // In, or out again.
    b: *Button = &buttons[again];
    window_draw_on(win);
    draw_button(0, buttons[..], again, 0, 0);
    window_show(win, b.x, b.y, b.w, b.h);
}
if acted >= 0 {
    k = buttons[acted].key;
}
```

A pattern worth seeing: the widget keeps STATE (which button is held)
and decides; the caller does the drawing, its own way. That's what lets
one widget work in two programs that draw so differently.

The font: `push_button` writes the label with `widget_font`, which the
program sets once it has loaded one (`widget_font = sans`).

## The Calculator's loop

```
while true {
    m: Message = window_next();
    k: u8 = 0;
    if m.kind == EVENT_SIZE {
        layout(win.w, win.h);
        window_draw_on(win);
        draw();
        window_show(win, 0, 0, win.w, win.h);
    } else if m.kind == EVENT_KEY {
        k = calc_key(m.args[0], m.args[1] as u8);
    } else if ...the buttons... {
    } else if m.kind == EVENT_CLOSE || m.kind == EVENT_END {
        return 0;
    }
    if k != 0 {
        calc.key(k);
        window_draw_on(win);
        draw_display();
        window_show(win, 0, 0, win.w, CALC_PAD + CALC_DISPLAY_H);
    }
}
```

A new size lays the buttons out again: maximized, they're bigger, as in
step 96. A key, or a button let go, goes to calc.hob, and only the
display is drawn again and shown. desk copies that strip of pixels, not
the whole window.

It opens where it did, at (600, 300), its inside 252 x 223, and can't be
made smaller than 212 x 193 inside (`window_smallest`), as before: step
96's tests click the same places.

## Started once

In step 96, Programs, Calculator brought the Calculator to the front if
it was there already (`show_window`). desk does the same for a program,
`show_program`: if one of its windows is from a program started as
"calculator", that window comes to the front; else the program starts.

```
fn show_program(command: []const u8) {
    for i: i64 in 0..count {
        w: *Window = &windows[i];
        if w.client >= 0 && equal(clients[w.client].command, command) {
            w.minimized = false;
            raise(i);
            ...
            return;
        }
    }
    start_program(command);
}
```

Greeter starts a new one each time (`start_program`): two greeters are
two processes, two windows.

## The cost

desk was one process with every window in it: a click went from desk's
event loop to the Calculator's function, a call. Now it's a message
through a pipe, the calculator's turn to run, its drawing, a message
back, and desk's copy. Each is small: a few microseconds of system
calls, and a copy of the part that changed. You can't see it. What you
get for it is the next steps: a program that crashes, or hangs, without
desk.

## Tests

- `tests/screen.py`: all of step 96's Calculator tests, unchanged; and,
  new: the Calculator in Processes, started once even when chosen twice;
  from the shell, no window;
- `programs/buttons`: widgets.hob's buttons without a screen: pressed,
  moved off and back on, another window's release ignored, let go on and
  off; a raised box's pixels and a pressed one's. (Not "widgets": a test
  called widgets.hob would import itself with `import "widgets"`.)

## Try it

Make a calculator with a second row of memory keys, M+, MR and MC: only
calculator.hob and calc.hob change, desk doesn't even need to be
compiled again.

### Exercises

- **Two Calculators**: let desk start several (`start_program` instead of
  `show_program`). Each has its own process, its own numbers. What does
  `held` in widgets.hob need, if one program has two windows with
  buttons?
- **A check box**: add one to widgets.hob, with a `button_event`-like
  function. Use it for a "scientific" mode in the Calculator, with more
  buttons.

## Next

The Editor and Processes leave desk too, and with them menus (the
Editor's File menu, drawn by desk for a program) and a second window
(its dialog).
