# Step 96: buttons, and a calculator

**Goal:** a window you can do something in. Start, Programs, Calculator:

```
+-----------------------------------+
| Calculator                 _ [] X |
| +-------------------------------+ |
| |                            42 | |
| +-------------------------------+ |
| [  Back  ] [   CE   ] [   C    ]  |
| [7] [8] [9] [/] [sqrt]            |
| [4] [5] [6] [*] [ % ]             |
| [1] [2] [3] [-] [1/x]             |
| [0] [+/-] [.] [+] [ = ]           |
+-----------------------------------+
```

Click its buttons, or type: the digits, `+ - * / %`, Enter for `=`,
Backspace, Esc to clear. Make the window bigger: its buttons grow.

```bash
make screen
```

```
hobby> desk
```

Three parts, each in its own place:

| | where |
|---|---|
| the arithmetic: what the keys do, what the display says | `disk/calc.hob`, a library, tested without a screen |
| a window that gets clicks and keys | desk: a window's event function |
| buttons: drawn, pressed, laid out | desk: `Button`, `push_button`, `calc_layout` |

## The arithmetic, on its own

calc.hob knows nothing about windows. A `Calc` takes keys, each a
character, and says what its display shows:

```
c: Calc;
c.reset();
c.keys("12+30=");
print(c.display());         // 42
```

The keys are the characters on the buttons, and a letter for those that
have more than one: `B` back, `C` clear, `E` clear the entry, `N`
negate, `S` square root, `R` 1/x.

```
struct Calc {
    entry: [32]u8,                      // what the display says: the number
    length: i64,                        // typed, or a result
    x: f64,                             // the display's number
    first: f64,                         // the number before the operator
    op: u8,                             // that operator, or 0
    fresh: bool,                        // the next digit starts a new number
    error: bool,                        // only C clears it
}
```

It works as pocket calculators do: an operator works out the one waiting
before it. `1 + 2 *` shows 3, and `1 + 2 * 3 =` is 9, not 7. There's no
precedence to know about, and you see each step's result.

```
} else if k == '+' || k == '-' || k == '*' || k == '/' {
    if c.op != 0 && !c.fresh {      // 1 + 2 *: the + first.
        c.work_out();
    }
    if !c.error {
        c.first = c.x;
        c.op = k;
        c.fresh = true;
    }
}
```

`fresh` means the display shows a result, or the number before an
operator: the next digit replaces it instead of going on its end. Two
operators in a row (`1 + *`) don't work anything out: the second
replaces the first.

### The text and the number

What's typed stays text: `0.10` shows as typed, with its 0. The number
is read from it after each key. A result goes the other way: it's kept
in `x` exactly, and written for the display. That's where floats show
their seams:

```
0.1 + 0.2 = 0.30000000000000004
```

An f64 has about 15 significant digits, and 0.1 isn't one of them
exactly. The display shows at most 15 digits, at most 9 after the
point, and drops the 0s at the end: 0.3. From 10^16 on it writes an
exponent: `1e16`. The calculators on desks do much the same: their
displays are narrower than their numbers.

### Errors

Dividing by zero, or the square root of a negative number, puts a
message on the display, "Cannot divide by zero", and every key but C
does nothing until then. The calculation can't go on: there's no
number to go on with.

### Tests, without a screen

calc.hob is in `disk/`, as calendar.hob is: its tests run as `hobc -t
calc.hob` (step 71), each a list of keys and what the display must say:

```
test "left to right" {
    expect(_after("1+2*3=", "9"));
    expect(_after("1+2*", "3"));        // The + is worked out at the *.
    expect(_after("1+*3=", "3"));       // The second operator replaces it.
    expect(_after("2+3=4", "4"));       // A digit after =: a new number.
    expect(_after("2+3==", "5"));
}
```

35 checks run in a moment. Each through the screen would take a
second, and fail for reasons that have nothing to do with arithmetic.
The screen test checks the rest: that clicks and keys get there.

Its helpers start with `_` (step 82): desk has its own `min` and `max`,
and calc.hob's mustn't clash with them.

## A window's events

Until now, a click inside a window only raised it. Now each window has a
function for what happens inside it, as it has one to paint it:

```
struct Window {
    ...
    paint: fn(*Window, i64, i64, i64, i64),     // its inside: x, y, w, h
    event: fn(*Window, i64, i64, i64),  // what happens there: EVENT_..., and
                                        // x, y or a key (step 96)
    ...
}
```

Four kinds of event:

| | | |
|---|---|---|
| `EVENT_PRESS` | the left button went down inside it | x, y in the inside |
| `EVENT_MOVE` | the pointer moved, the button still held | x, y |
| `EVENT_RELEASE` | the button went up | x, y |
| `EVENT_KEY` | a key went down, the window active | the key's code, its character |

The positions are from the inside's top left corner: a window's function
doesn't know or care where the window is.

### Capture

A press inside a window gives it the pointer until the button goes up:
`captured`. The moves go to it, wherever the pointer goes, and so does
the release, even outside it. That's how a button knows that the click
it started has ended somewhere else. Windows systems call this
capturing the mouse.

```
} else {                            // Its inside: its own business.
    captured = true;
    to_front(EVENT_PRESS, mouse_x, mouse_y);
}
```

### Keys

Keys go to the active window, the one with the blue title. They come
as codes, `KEY_8`; Shift with 8 is `*`. gfx.hob has the kernel's US
keyboard table now, `gfx_char_of(key, shift)`, so a window gets both:
the code for keys without characters (Delete), the character for the
rest.

### Drawing again

A window's function says when it changed: `repaint(w, x, y, width,
height)`, a part of its inside, drawn again with everything over it.
The Calculator repaints its display after a key, and one button when it
goes in or out.

Windows that do nothing with events have `no_event`.

## Buttons

A button is a rectangle, a label, and what it does:

```
struct Button {
    x: i64,
    y: i64,
    w: i64,
    h: i64,
    label: []const u8,
    key: u8,                            // what it types: calc.hob's keys
    color: u32,                         // its label's
}
```

`push_button` draws one, raised or pressed in, its label in the middle,
moved a pixel down and right when it's in: the button seems to go into
the screen.

A button acts the way the title's buttons have since step 94:

- pressed: it goes in;
- the pointer leaves it, the button still held: it comes out; back on
  it: in again;
- released on it: it acts. Released anywhere else: nothing.

You can change your mind halfway through a click. That's why a button
acts on release, not on press: the press is a question, the release the
answer.

```
} else if kind == EVENT_MOVE && held_button >= 0 && (i == held_button) != held_over {
    held_over = !held_over;         // On it, or off it: drawn again.
    paint_button(w, held_button);
} else if kind == EVENT_RELEASE && held_button >= 0 {
    pressed_one: i64 = held_button;
    held_button = -1;
    paint_button(w, pressed_one);
    if i == pressed_one {
        calc.key(buttons[i].key);
        ...
```

Digits are blue and operators red, the convention of the 1990s'
calculators on screens.

### Layout: sharing the room

The buttons aren't at fixed places. `calc_layout` works out where they
go from the inside's size, each time it's needed: a grid of 5 columns,
a row of 3 above. `share` cuts a length into n parts with gaps between
them:

```
fn share(i: i64, n: i64, from: i64, to: i64) -> (i64, i64) {
    start: i64 = from + i * (to - from + CALC_GAP) / n;
    end: i64 = from + (i + 1) * (to - from + CALC_GAP) / n - CALC_GAP;
    return start, end - start;
}
```

Each part's start and end come from the same formula, so the gaps are
all 6 pixels and the rounding goes into the parts, a pixel here or
there, and the last part ends exactly at `to`. (Working out a width and
adding it n times would leave the last button short, or over the edge.)

Resize the window, maximize it: the buttons grow. The window can't be
made smaller than 220 x 220, or the buttons couldn't hold their labels:
each window has its own smallest size now, `min_w` and `min_h`.

## Tests

- `disk/calc.hob`'s tests (`tests/run.py calc`): typing numbers, the
  four operations, left to right, Back, CE, +/-, sqrt, 1/x, %, errors,
  big numbers.
- screen.py's `test_calculator`: the Calculator from the Programs menu;
  7 * 6 = with its buttons; a button held, in, then out as the pointer
  leaves it, and let go off it: nothing typed; typed keys; dividing by
  zero, then Esc; maximized, its buttons where `calc_layout` says, the
  test working them out the same way.

## Try it

```bash
make screen
```

```
hobby> desk
```

Start, Programs, Calculator. `2 sqrt * =`: is it 2? Then maximize it.

### Exercises

- **Memory**: MC, MR, MS, M+ buttons, and a small M on the display when
  something's kept.
- **Keys you can see**: a key typed presses its button in for a tenth of
  a second.
- **Precedence**: make `1 + 2 * 3` 7. You need to keep a stack: an
  operator waits while the ones after it come first if they bind
  tighter.
- **Focus**: a button that Tab can go to, with a dotted rectangle
  around its label, Space to press it.

## Next

A text editor in a window: a menu bar (File: New, Open, Save, Exit),
typing, a cursor, scrolling.
