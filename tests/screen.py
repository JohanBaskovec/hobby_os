#!/usr/bin/env python3
"""screen.py - test the screen (step 31), the keyboard (step 32), the
screen and keys for programs (step 33), a game (step 34), and the mouse
(step 91).

    python3 tests/screen.py         (make test runs it too)

This boots hobby_os with a screen (a virtio GPU), types commands into its
shell, and reads the screen back as text (tools/machine.py: screen_text
compares each cell with src/font.s's characters). It checks:

- that the screen shows what the serial port shows: the boot messages,
  printed before the screen was set up, then the shell;
- every character of the font, drawn and read back: all different;
- scrolling, many lines at once;
- the escape sequences the shell and the editor send: clear the screen,
  move the cursor, clear a line, reverse video;
- the keyboard: typing commands, with Shift for capitals and symbols,
  Backspace, Caps Lock, Ctrl-C, and the editor's arrows and Ctrl keys;
- a program that draws (sketch, step 33): its pixels, the keys it gets
  as they go down and up, Esc and Ctrl-C giving the shell its text back,
  one program at a time;
- desk, more patient (step 109): Not Responding after 5 seconds without
  an answer to its pings, a dialog before it ends a program, a notice
  when one crashes, a size a busy program missed sent again;
- the fonts (step 92): sketch's bar, the pixels the .font files say;
- the desktop (step 93): windows drawn, raised, dragged, closed; the
  start button, the clock; and date;
- the start menu (step 95): lit items, submenus, raising a window, a
  setting, About, Esc, back to the shell (desk's programs ending too),
  power off;
- the Calculator (step 96): its buttons, held and let go, the keyboard,
  an error, its buttons laid out again when maximized; a program of its
  own since step 101, started once;
- the Editor (step 97): typing, the cursor's keys, saving with a dialog,
  New, Open, a file that isn't there, scrolling four ways, Exit; a
  program of its own since step 102, its menu drawn by desk, its dialog
  its second window; Processes too;
- sketch and rally in windows (step 108): keys held and let go, the
  mouse, a new size, Esc;
- a file browser (step 107): a folder made, gone into, a Terminal
  there, a file it wrote opened in the Editor, deleted, the folder
  too; a program run in a Terminal, another in its window;
- the clipboard (step 106): the Calculator's result into the Editor,
  the Editor's selection into the Terminal, the Terminal's into the
  Editor, Cut from the Edit menu, a paste into the Calculator;
- a terminal (step 105): sh in a window, its output, a line typed and
  changed, Ctrl-C for what sh runs and at its prompt, the console's
  escape sequences, a new size, exit, the close button;
- room for more (step 104): desk with 10 programs, 12 processes;
- programs that go wrong (step 103): one that crashes, its window gone,
  desk carrying on; one that doesn't read its events, not responding,
  ended by its close button; desk's end, the end of its programs;
- a program in a window of its own (step 100): greeter, a process that
  draws its window's inside, clicks and keys sent to it, its title,
  maximized and resized, closed; from the shell, no window;
- its windows (step 94): minimized, back from the taskbar, maximized and
  back with a double click, resized by an edge and a corner, the pointer
  on an edge;
- the mouse (step 91): found at boot, its pointer in sketch, drawing with
  the left button held, the right button and the wheel, a click;
- the game, rally (step 34): its title, a game between two players, the
  computer's paddle;
- a kernel without a GPU, a keyboard or a mouse: "Screen: none",
  "Keyboard: none", "Mouse: none".
"""

import calendar
import datetime
import os
import re
import subprocess
import sys
import tempfile
import shutil
import struct
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS, HOBC, STD, read_font, read_hob_font, font_pixels

HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")
SPIN = os.path.join(ROOT, "build", "user", "spin")
EDIT = os.path.join(ROOT, "build", "user", "edit")
SKETCH = os.path.join(ROOT, "build", "user", "sketch")
RALLY = os.path.join(ROOT, "build", "user", "rally")
DESK = os.path.join(ROOT, "build", "user", "desk")     # step 93
DATE = os.path.join(ROOT, "build", "user", "date")
GREETER = os.path.join(ROOT, "build", "user", "greeter")    # step 100
CALCULATOR = os.path.join(ROOT, "build", "user", "calculator")    # step 101
EDITOR = os.path.join(ROOT, "build", "user", "editor")      # step 102
PROCESSES = os.path.join(ROOT, "build", "user", "processes")
TERMINAL = os.path.join(ROOT, "build", "user", "terminal")  # step 105, with
FILES = os.path.join(ROOT, "build", "user", "files")        # step 107
LS, GREP, MKDIR, RM = (os.path.join(ROOT, "build", "user", p)    # step 111
                       for p in ("ls", "grep", "mkdir", "rm"))
SH, ECHO, PS, CLEAR = (os.path.join(ROOT, "build", "user", p) for p in ("sh", "echo", "ps", "clear"))
CAT = os.path.join(ROOT, "build", "user", "cat")     # a program since step 38
TALK, CHAT = (os.path.join(ROOT, "build", "user", p) for p in ("talk", "chat"))     # step 116
VIEW, SERVE = (os.path.join(ROOT, "build", "user", p) for p in ("view", "serve"))  # step 117
PICTURES = os.path.join(ROOT, "build", "user", "pictures")     # step 128
NOTIFY = os.path.join(ROOT, "build", "user", "notify")         # step 159
CLOCK_PROGRAM = os.path.join(ROOT, "build", "user", "clock")   # step 160
ZONE = os.path.join(ROOT, "build", "user", "zone")              # step 167
AGENDA = os.path.join(ROOT, "build", "user", "agenda")          # step 178
DRIFT = os.path.join(ROOT, "build", "user", "drift")            # step 194
TUNES = os.path.join(ROOT, "build", "user", "tunes")            # step 195
INDEX_HTML = os.path.join(ROOT, "disk", "index.html")
GFX = os.path.join(ROOT, "disk", "gfx.hob")
WINDOW = os.path.join(ROOT, "disk", "window.hob")      # step 100
SANS = os.path.join(ROOT, "disk", "sans.font")          # step 92
SANS_BOLD = os.path.join(ROOT, "disk", "sans_bold.font")
SANS_BIG = os.path.join(ROOT, "disk", "sans_big.font")     # step 131
SANS_BOLD_BIG = os.path.join(ROOT, "disk", "sans_bold_big.font")

# sketch's colours, and where things are (user/sketch.hob).
BAR, PAPER, BLUE, RED = (0x1d, 0x35, 0x57), (0xf4, 0xf0, 0xe6), (0x1d, 0x35, 0x57), (0xe6, 0x39, 0x46)
PEN_X, PEN_Y = (1024 - 6) // 2, (768 + 40 - 6) // 2     # where the pen starts
SWATCH = (1024 - 28, 20)                                # the colour, top right
GREEN = (0x2a, 0x9d, 0x8f)                              # the third colour
WHITE, BLACK = (0xff, 0xff, 0xff), (0, 0, 0)            # the pointer's

# desk's colours (user/desk.hob, step 93).
D_DESKTOP, D_FACE, D_WHITE, D_LIGHT, D_BLACK = (0, 0x80, 0x80), (0xc0, 0xc0, 0xc0), \
    (0xff, 0xff, 0xff), (0xdf, 0xdf, 0xdf), (0, 0, 0)
D_ACTIVE, D_INACTIVE = (0, 0, 0x80), (0x80, 0x80, 0x80)       # a title's left end

# rally's colours, and where things are (user/rally.hob).
R_BAND, R_LEFT, R_RIGHT, R_BALL = (0x0b, 0x18, 0x26), (0xff, 0x6b, 0x6b), (0x4e, 0xcd, 0xc4), \
    (0xff, 0xe6, 0x6d)
R_TITLE_STOP = (750, 288)       # the title's full stop: a ball
R_LEFT_X, R_RIGHT_X = 48, 976   # the middle of each paddle
R_TOP, R_MIDDLE = 92, 380       # the court's top, a paddle in the middle

# Escape sequences, as the editor sends them.
ESCAPES_HOB = """import "std";

fn main() -> i64 {
    print("\\x1b[2J\\x1b[H");               // clear, cursor at the top
    print("first line\\n");
    print("\\x1b[5;10Hat row 5, column 10");
    print("\\x1b[7;1H\\x1b[7m reversed \\x1b[m and not");
    print("\\x1b[9;1Hgone gone gone\\x1b[9;5H\\x1b[K");
    print("\\x1b[11;1H");
    return 0;
}
"""

# Two programs that go wrong in their windows (step 103): one crashes
# when its window is clicked, one stops reading its events.
CRASH_HOB = """import "std";
import "gfx";
import "window";

fn main() -> i64 {
    if !window_start() {
        return 1;
    }
    w: ?*Win = window_open("Crash", 60, 440, 200, 100, false);
    if w == null {
        return 1;
    }
    win: *Win = w;
    while true {
        m: Message = window_next();
        if m.kind == EVENT_SIZE {
            for i: i64 in 0..win.w * win.h {
                win.pixels[i] = 0xffd0d0;
            }
            window_show(win, 0, 0, win.w, win.h);
        } else if m.kind == EVENT_PRESS {
            nowhere: *i64 = 8 as *i64;
            *nowhere = 1;                   // a store page fault
        } else if m.kind == EVENT_END {
            return 0;
        }
    }
    return 0;
}
"""

# A program that reads its events again after 8 seconds (step 109).
SLOW_HOB = """import "std";
import "gfx";
import "window";

fn main() -> i64 {
    if !window_start() {
        return 1;
    }
    w: ?*Win = window_open("Slow", 620, 440, 200, 100, true);
    if w == null {
        return 1;
    }
    win: *Win = w;
    while true {
        m: Message = window_next();
        if m.kind == EVENT_SIZE {
            for i: i64 in 0..win.w * win.h {
                win.pixels[i] = 0xd0ffd0;
            }
            window_show(win, 0, 0, win.w, win.h);
        } else if m.kind == EVENT_PRESS {
            sleep(8000);                    // busy: its events wait
        } else if m.kind == EVENT_END {
            return 0;
        }
    }
    return 0;
}
"""

HANG_HOB = """import "std";
import "gfx";
import "window";

spins: i64;

fn main() -> i64 {
    if !window_start() {
        return 1;
    }
    w: ?*Win = window_open("Hang", 340, 440, 200, 100, false);
    if w == null {
        return 1;
    }
    win: *Win = w;
    while true {
        m: Message = window_next();
        if m.kind == EVENT_SIZE {
            for i: i64 in 0..win.w * win.h {
                win.pixels[i] = 0xd0d0ff;
            }
            window_show(win, 0, 0, win.w, win.h);
        } else if m.kind == EVENT_PRESS {
            while true {                    // it never reads again
                spins += 1;
            }
        } else if m.kind == EVENT_END {
            return 0;
        }
    }
    return 0;
}
"""

failed = 0



def quote(text):
    """text, quoted for the shell (step 36): '<>|&' are ordinary characters
    between quotes. A ' goes between double quotes: 'it'"'"'s'."""
    return "'" + text.replace("'", "'\"'\"'") + "'"

def check(name, ok, output=""):
    global failed
    if ok:
        print(f"ok   {name}")
    else:
        failed += 1
        print(f"FAIL {name}")
        if output:
            print("     the screen shows:\n" + "".join("     | " + l + "\n"
                                                      for l in output.splitlines()))


def mkfs(image, files):
    subprocess.check_call([sys.executable, MKFS, "--new", image] + files,
                          stdout=subprocess.DEVNULL)


def pixel(m, x, y):
    width, _, rgb = m.screenshot()
    i = (y * width + x) * 3
    return tuple(rgb[i:i + 3])


def wait_pixel(m, x, y, color):
    """Wait (2 seconds at most) until the screen shows this colour there."""
    for _ in range(40):
        if pixel(m, x, y) == color:
            return True
        time.sleep(0.05)
    return False


def bar_text(m):
    """sketch's bar, written with the fonts of step 92: exactly the pixels
    the .font files say, and none more."""
    pixels, _ = font_pixels(read_hob_font(SANS_BOLD), 12, 14, "sketch")
    help_pixels, _ = font_pixels(read_hob_font(SANS), 80, 14, "p l b o f: pen line box oval "
                                 "fill     space: colour     c: clear     s: save     esc: quit")
    pixels |= help_pixels
    width, _, rgb = m.screenshot()
    wrong = [(x, y) for y in range(0, 40) for x in range(0, 900)
             if (tuple(rgb[(y * width + x) * 3:(y * width + x) * 3 + 3]) == PAPER) != ((x, y) in pixels)]
    check("fonts: sketch's bar, pixel for pixel", not wrong, f"{len(wrong)} pixels differ: {wrong[:5]}")


def text_shown(m, font, x, y, text, color):
    """Wait (2 seconds at most) until text shows at (x, y), written with
    this font (step 92) in this colour: each of its pixels."""
    pixels, _ = font_pixels(font, x, y, text)
    for _ in range(40):
        width, _, rgb = m.screenshot()
        if all(tuple(rgb[(py * width + px) * 3:(py * width + px) * 3 + 3]) == color
               for px, py in pixels):
            return True
        time.sleep(0.05)
    return False


def test_desk(m):
    """The desktop (step 93): its windows, dragged, raised and closed, the
    taskbar's start button and clock. And date, the clock's other user."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    out = m.command("date") or ""
    now = time.time()
    try:                                # (QEMU's clock can lag a second or
        shown = calendar.timegm(time.strptime(out, "%a %Y-%m-%d %H:%M:%S UTC\n"))  # two.)
    except ValueError:
        shown = 0
    check("date: the board's clock, in UTC", abs(shown - now) < 10, out)

    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    check("desk: the desktop, and the taskbar",
          wait_pixel(m, 5, 5, D_DESKTOP) and pixel(m, 500, 760) == D_FACE)
    check("desk: two windows, Processes in front",
          text_shown(m, bold, 47, 46, "Welcome", D_LIGHT)
          and text_shown(m, bold, 507, 126, "Processes", D_WHITE)
          and pixel(m, 43, 50) == D_INACTIVE and pixel(m, 503, 130) == D_ACTIVE)
    check("desk: what's in a window: its own drawing",
          text_shown(m, sans, 54, 71, "Welcome to hobby_os's desktop.", D_BLACK)
          and text_shown(m, bold, 512, 149, "PID", D_BLACK))
    check("desk: the processes, desk among them",
          text_shown(m, sans, 554, 187, "desk", D_BLACK))
    check("desk: Processes, a program of its own (step 102)",
          text_shown(m, sans, 554, 203, "processes", D_BLACK))
    ok = False
    for t in (now, now + 60):           # (The minute may change.)
        ok = ok or clock_shown(m, sans, t)
    check("desk: the clock", ok)
    m.click(100, 150)                   # A click in Welcome: to the front.
    check("desk: a click brings a window to the front",
          wait_pixel(m, 43, 50, D_ACTIVE) and pixel(m, 503, 130) == D_INACTIVE
          and text_shown(m, bold, 47, 46, "Welcome", D_WHITE))
    m.drag([(200, 50), (240, 150), (300, 350)])     # By its title: 100
    check("desk: a window dragged by its title",    # right, 300 down.
          text_shown(m, bold, 147, 346, "Welcome", D_WHITE) and pixel(m, 43, 50) == D_DESKTOP
          and text_shown(m, sans, 154, 371, "Welcome to hobby_os's desktop.", D_BLACK))
    m.click(845, 132)                   # Processes' X: to the front, closed.
    check("desk: the X closes a window",
          wait_pixel(m, 503, 130, D_DESKTOP) and pixel(m, 143, 350) == D_ACTIVE)
    m.drag([(150, 400), (400, 100)])    # Not by its title: it stays.
    check("desk: a window doesn't move when dragged by its inside",
          wait_pixel(m, 143, 350, D_ACTIVE))
    m.click(30, 752)
    check("desk: the start button, pressed", wait_pixel(m, 2, 742, D_BLACK))
    m.press("esc")                      # (Its menu, step 95: closed.)

    # Step 94: Welcome is at (140, 340), 420 x 230, alone now. Its buttons:
    # close at x 538, maximize 520, minimize 504; y 346.
    check("desk: a taskbar button for each window, pressed for the active one",
          text_shown(m, bold, 74, 747, "Welcome", D_BLACK))
    m.click(511, 352)
    check("desk: minimize: the window goes, its taskbar button stays",
          wait_pixel(m, 143, 350, D_DESKTOP) and text_shown(m, sans, 74, 747, "Welcome", D_BLACK))
    m.click(100, 752)
    m.move(300, 600)                    # (The pointer, off the button's text.)
    check("desk: its taskbar button brings it back",
          wait_pixel(m, 143, 350, D_ACTIVE) and text_shown(m, bold, 74, 747, "Welcome", D_BLACK))
    m.click(527, 352)
    check("desk: maximize: the whole screen above the taskbar",
          wait_pixel(m, 3, 5, D_ACTIVE) and text_shown(m, sans, 14, 31, "Welcome to hobby_os's desktop.", D_BLACK)
          and pixel(m, 1023, 737) == D_BLACK)
    m.click(300, 10)                    # A double click on its title: back.
    m.click(300, 10)
    check("desk: a double click on the title: where it was",
          wait_pixel(m, 143, 350, D_ACTIVE) and pixel(m, 3, 5) == D_DESKTOP)
    m.move(141, 450)                    # On its left edge: a double arrow,
    check("desk: on an edge, the pointer's shape changes",  # its middle there.
          wait_pixel(m, 133, 450, D_BLACK) and pixel(m, 136, 450) == D_WHITE)
    m.drag([(141, 450), (110, 450), (91, 450)])     # The left edge: 50 left.
    m.drag([(558, 568), (600, 600), (608, 618)])    # The corner: 50, 50.
    check("desk: resized by its edge and its corner",
          wait_pixel(m, 90, 450, D_LIGHT) and pixel(m, 607, 619) == D_BLACK
          and pixel(m, 557, 567) == D_WHITE and pixel(m, 140, 450) == D_WHITE)
    m.drag([(607, 619), (250, 400)])    # Not smaller than 200 x 100.
    check("desk: not too small", wait_pixel(m, 289, 439, D_BLACK) and pixel(m, 295, 400) == D_DESKTOP)
    m.press("ctrl", "c")                # Caught since step 105: a key.
    check("desk: Ctrl-C doesn't end it", not m.wait_prompt_for(start, 1)
          and pixel(m, 5, 5) == D_DESKTOP)
    out = leave_desk(m, start)
    check("desk: Shut Down, back to the shell", "exited" not in out, out)


def test_calculator(m):
    """The Calculator (step 96): from the Programs menu; its buttons,
    pressed in while held, acting when released on them; the keyboard;
    an error; its buttons laid out again in a maximized window."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    m.click(30, 752)
    slide(m, (170, 620), (330, 620), (330, program_y("Calculator")))    # Programs, Calculator.
    m.click(330, program_y("Calculator"))
    check("calculator: from Programs, a window",
          text_shown(m, bold, 607, 306, "Calculator", D_WHITE) and calc_shows(m, sans, "0"))
    m.click(30, 752)                    # Again: the same one (step 101).
    slide(m, (170, 620), (330, 620), (330, program_y("Calculator")))
    m.click(330, program_y("Calculator"))
    time.sleep(1.2)                     # (Processes: once a second.)
    check("calculator: a program of its own (step 101), in Processes, started once",
          text_shown(m, sans, 554, 219, "calculator", D_BLACK)    # (After processes,
          and not text_shown(m, sans, 554, 235, "calculator", D_BLACK))  # step 102.)
    for label in ["7", "*", "6", "="]:
        m.click(*calc_button(label))
    check("calculator: its buttons, 7 * 6 =", calc_shows(m, sans, "42"))
    x, y = calc_button("5")
    slide(m, (x, y))
    m.button(True)
    corner = calc_place("5")[:2]        # Its top left corner: black when in.
    held = wait_pixel(m, *corner, D_BLACK)
    slide(m, (x, y - 40))               # Off it: out again...
    out = wait_pixel(m, *corner, D_WHITE)
    m.button(False)                     # ...and let go there: nothing.
    time.sleep(0.2)
    check("calculator: a button held is in, out when the pointer leaves it, "
          "and does nothing let go off it",
          held and out and calc_shows(m, sans, "42"), (held, out))
    m.type_text("1+2*3=")
    check("calculator: typed, left to right", calc_shows(m, sans, "9"))
    m.type_text("1/0=")
    check("calculator: dividing by zero", calc_shows(m, sans, "Cannot divide by zero"))
    m.press("esc")
    check("calculator: Esc clears it", calc_shows(m, sans, "0"))
    m.click(828, 313)                   # Maximized: bigger buttons.
    wait_pixel(m, 5, 5, D_ACTIVE)
    inside = (4, 23, 1016, 711)
    for label in ["8", "sqrt"]:
        m.click(*calc_button(label, inside))
    check("calculator: maximized, its buttons are bigger, where they should be",
          calc_shows(m, sans, "2.828427125", inside)
          and text_shown(m, sans, *label_at("=", sans, inside), "=", (0xc0, 0, 0)))
    out = leave_desk(m, start)
    check("calculator: back to the shell", "exited" not in out, out)
    out = m.command("calculator") or ""
    check("calculator: from the shell, no window", "start it from desk" in out, out)


CALC_LABELS = ["Back", "CE", "C", "7", "8", "9", "/", "sqrt", "4", "5", "6", "*", "%",
               "1", "2", "3", "-", "1/x", "0", "+/-", ".", "+", "="]
CALC_INSIDE = (604, 323, 252, 223)      # the Calculator's, where it opens


def calc_place(label, inside=CALC_INSIDE):
    """Where a button of the Calculator is: as desk's calc_layout."""
    ix, iy, iw, ih = inside
    i = CALC_LABELS.index(label)
    column, columns, row = (i, 3, 0) if i < 3 else ((i - 3) % 5, 5, (i - 3) // 5 + 1)

    def share(i, n, a, b):              # the i-th of n parts, gaps of 6
        return a + i * (b - a + 6) // n, a + (i + 1) * (b - a + 6) // n - 6
    x, x_end = share(column, columns, 8, iw - 8)
    y, y_end = share(row, 5, 42, ih - 8)
    return ix + x, iy + y, x_end - x, y_end - y


def calc_button(label, inside=CALC_INSIDE):
    """The middle of a button of the Calculator."""
    x, y, w, h = calc_place(label, inside)
    return x + w // 2, y + h // 2


def label_at(label, sans, inside):
    """Where a button's label is written: in its middle."""
    x, y, w, h = calc_place(label, inside)
    _, end = font_pixels(sans, 0, 0, label)
    return x + (w - end) // 2, y + (h - 13) // 2 + 1


def calc_shows(m, sans, text, inside=CALC_INSIDE):
    """The Calculator's display shows text, on its right."""
    ix, iy, iw, _ = inside
    _, end = font_pixels(sans, 0, 0, text)
    return text_shown(m, sans, ix + iw - 16 - end, iy + 16, text, D_BLACK)


def test_editor(m):
    """The Editor (step 97): typing, the cursor's keys, the title's *, the
    status bar; Save As with a dialog, then the file in the shell; File:
    New and Open; a file that isn't there; scrolling with Page Down, the
    scroll bar's arrow, the wheel and its thumb; Exit."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    m.click(30, 752)
    slide(m, (170, 620), (330, 620), (330, program_y("Editor")))    # Programs, Editor.
    m.click(330, program_y("Editor"))
    check("editor: from Programs, a window, its status bar",
          text_shown(m, bold, 127, 86, "Untitled - Editor", D_WHITE)
          and editor_status(m, sans, "", "Ln 1, Col 1"))
    m.type_text("Hello, desk")
    m.press("ret")
    m.type_text("line two")
    check("editor: typed, the title's * says it changed",
          editor_line(m, sans, 0, "Hello, desk") and editor_line(m, sans, 1, "line two")
          and text_shown(m, bold, 127, 86, "*Untitled - Editor", D_WHITE)
          and editor_status(m, sans, "", "Ln 2, Col 9"))
    m.press("home")
    m.type_text("my ")
    m.press("up")
    m.press("end")
    m.press("backspace")
    check("editor: Home, Up, End, Backspace",
          editor_line(m, sans, 0, "Hello, des") and editor_line(m, sans, 1, "my line two")
          and editor_status(m, sans, "", "Ln 1, Col 11"))
    m.press("ctrl", "s")                # No name yet: Save As.
    check("editor: Ctrl-S, a dialog for the name (step 157: the folder's files)",
          text_shown(m, bold, *FD_TITLE, "Save As", D_WHITE)
          and text_shown(m, sans, 222, 176, "Look in: /", D_BLACK)
          and text_shown(m, sans, 222, 428, "File name:", D_BLACK))
    m.type_text("notes.txt")
    m.click(449, 455)                   # OK
    check("editor: saved, under its name",
          text_shown(m, bold, 127, 86, "notes.txt - Editor", D_WHITE)
          and editor_status(m, sans, "Saved notes.txt", "Ln 1, Col 11"))
    m.click(140, 113)                   # File, New.
    m.click(180, 136)
    check("editor: File, New",
          text_shown(m, bold, 127, 86, "Untitled - Editor", D_WHITE)
          and editor_status(m, sans, "A new text", "Ln 1, Col 1")
          and pixel(m, 135, 136) == D_WHITE)
    m.type_text("one two three")        # (Step 113: Undo, a word at a time.)
    m.press("ctrl", "z")
    check("editor: Ctrl-Z, the last word undone",
          soon(lambda: editor_line(m, sans, 0, "one two") and not editor_line(m, sans, 0, "one two three")
               and editor_status(m, sans, None, "Ln 1, Col 9")))
    m.press("ctrl", "z")
    check("editor: Ctrl-Z again, the word before",
          soon(lambda: editor_line(m, sans, 0, "one") and not editor_line(m, sans, 0, "one two")
               and editor_status(m, sans, None, "Ln 1, Col 5")))
    m.press("ctrl", "z")
    m.click(178, 113)                   # Edit, Undo: nothing left.
    m.click(220, 136)
    check("editor: Edit, Undo: nothing left to undo",
          editor_status(m, sans, "Nothing to undo", "Ln 1, Col 1")
          and not editor_line(m, sans, 0, "one"))
    m.click(140, 113)                   # File, Open...
    m.click(180, 158)
    m.type_text("notes.txt")
    m.press("ret")
    check("editor: File, Open: the file saved",
          editor_line(m, sans, 0, "Hello, des") and editor_line(m, sans, 1, "my line two")
          and text_shown(m, bold, 127, 86, "notes.txt - Editor", D_WHITE)
          and editor_status(m, sans, "Opened notes.txt", "Ln 1, Col 1"))
    _, end = font_pixels(sans, 0, 0, "my ")
    m.click(130 + end, 150)             # Between "my " and "line".
    check("editor: a click puts the cursor there", editor_status(m, sans, None, "Ln 2, Col 4"))
    m.press("ctrl", "o")
    for _ in range(9):
        m.press("backspace")
    m.type_text("nothing.txt")
    m.press("ret")
    check("editor: a file that isn't there: the dialog says so (step 157)",
          text_shown(m, sans, *FD_NOTE, "No such file", FD_RED))
    m.press("esc")
    check("editor: Esc, the dialog gone, the text kept",
          soon(lambda: editor_line(m, sans, 0, "Hello, des")
               and not shown_now(m, sans, *FD_NOTE, "No such file", FD_RED)))
    m.press("ctrl", "o")
    for _ in range(9):
        m.press("backspace")
    m.type_text("/numbers.txt")         # line 1 to line 100: 21 shown.
    m.press("ret")                      # (Opening it, on one hart, can
    until(lambda: editor_line(m, sans, 1, "line 2"), 10)    # take a moment.)
    m.press("pgdn")
    check("editor: Page Down", editor_line(m, sans, 0, "line 22")
          and editor_status(m, sans, None, "Ln 22, Col 1"))
    m.click(666, 133)                   # The scroll bar's up arrow.
    check("editor: the scroll bar's arrow", editor_line(m, sans, 0, "line 21"))
    m.button(True, "wheel-down")
    m.button(False, "wheel-down")
    check("editor: the wheel", editor_line(m, sans, 0, "line 24"))
    h = max(12, 315 * 21 // 101)        # The thumb, at line 23 of 80.
    y = 141 + (315 - h) * 23 // 80 + h // 2
    m.drag([(666, y), (666, y + 100), (666, 700)])
    check("editor: its thumb, dragged to the end",
          editor_line(m, sans, 0, "line 81") and editor_line(m, sans, 19, "line 100"))
    m.press("ctrl", "f")                # (Step 113: Find, from the cursor.)
    check("editor: Ctrl-F, a dialog for what to find",
          text_shown(m, bold, 237, 146, "Find", D_WHITE)
          and text_shown(m, sans, 246, 175, "Find:", D_BLACK))
    m.type_text("line 5")
    m.press("ret")
    check("editor: found after the cursor, selected",
          editor_status(m, sans, None, "Ln 50, Col 7"))
    m.press("f3")
    check("editor: F3, the next one", editor_status(m, sans, None, "Ln 51, Col 7"))
    m.type_text("five")                 # In place of what's selected...
    m.press("ctrl", "z")                # ...and back.
    check("editor: typed over the selection, undone",
          editor_status(m, sans, None, "Ln 51, Col 7"))
    m.click(140, 113)                   # File, Exit.
    m.click(180, 232)
    check("editor: File, Exit", wait_pixel(m, 400, 300, D_DESKTOP))
    time.sleep(1.2)                     # (Processes: once a second.)
    check("editor: File, Exit: a program of its own (step 102), it ended",
          text_shown(m, sans, 554, 203, "processes", D_BLACK)
          and not text_shown(m, sans, 554, 219, "editor", D_BLACK))
    leave_desk(m, start)
    out = m.command("cat notes.txt") or ""
    check("editor: what it saved, in the shell",
          re.search(r"Hello, des\r?\nmy line two", out) is not None, out)
    out = (m.command("editor") or "") + (m.command("processes") or "")
    check("editor, processes: from the shell, no window",
          "editor: start it from desk" in out and "processes: start it from desk" in out, out)


def test_greeter(m):
    """A program of its own, in a window (step 100): greeter draws its
    window's inside in memory it shares with desk. Clicks and keys go to
    it; it changes its title; it draws again at each size; the close
    button ends it, and its window goes."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    m.click(30, 752)
    slide(m, (170, 620), (330, 620), (330, program_y("Greeter")))    # Programs, Greeter.
    m.click(330, program_y("Greeter"))
    check("greeter: from Programs, a window, its inside drawn by another process",
          text_shown(m, bold, 187, 126, "Greeter", D_WHITE)
          and text_shown(m, bold, 194, 151, "Hello from another process!", D_WHITE)
          and text_shown(m, sans, 194, 183, "My window is 320 x 180", D_BLACK))
    check("greeter: a process of its own, in Processes",
          text_shown(m, sans, 554, 219, "greeter", D_BLACK))   # (After processes.)
    m.click(260, 260)
    check("greeter: a click, sent to it: its mark, and its new title",
          wait_pixel(m, 258, 258, (0xe6, 0x39, 0x46))      # (Not under the pointer.)
          and text_shown(m, bold, 187, 126, "Greeter - 1 click", D_WHITE)
          and text_shown(m, sans, 194, 201, "Clicks: 1", D_BLACK))
    m.type_text("hi")
    check("greeter: keys, sent to it", text_shown(m, sans, 194, 219, "Typed: hi", D_BLACK))
    m.click(300, 131)                   # Its title, twice: maximized.
    m.click(300, 131)
    check("greeter: maximized, it draws its new size",
          text_shown(m, sans, 14, 63, "My window is 1016 x 711", D_BLACK))
    m.click(300, 10)                    # And back.
    m.click(300, 10)
    m.drag([(505, 322), (600, 400), (700, 450)])    # Its corner.
    check("greeter: resized by its corner, it draws its new size",
          text_shown(m, sans, 194, 183, "My window is 515 x 308", D_BLACK))
    m.click(691, 133)                   # Its close button: it ends.
    check("greeter: closed, its window goes", wait_pixel(m, 600, 440, D_DESKTOP))
    time.sleep(1.2)                     # (Processes: once a second.)
    check("greeter: closed, its process ended",
          not text_shown(m, sans, 554, 219, "greeter", D_BLACK)
          and text_shown(m, sans, 554, 187, "desk", D_BLACK))
    leave_desk(m, start)
    out = m.command("greeter") or ""
    check("greeter: from the shell, no window", "start it from desk" in out, out)


def test_crashes(m):
    """Programs that go wrong (step 103): one crashes, and its window goes,
    desk carries on; one stops reading its events, and its title says it's
    not responding, its close button ends it; desk's end ends its
    programs, Back to the shell or Ctrl-C."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    out = ((m.command("hobc crash.hob") or "") + (m.command("hobc hang.hob") or "")
           + (m.command("hobc slow.hob") or ""))
    check("crash, hang and slow compiled", "rror" not in out, out)
    start = len(m.out)
    m.type_text("desk crash hang slow")     # (desk starts the programs named.)
    m.press("ret")
    check("desk crash hang slow: their windows",
          wait_pixel(m, 160, 520, (0xff, 0xd0, 0xd0))
          and wait_pixel(m, 440, 520, (0xd0, 0xd0, 0xff))
          and wait_pixel(m, 720, 520, (0xd0, 0xff, 0xd0)))
    m.click(160, 520)
    check("a program that crashes: its window goes",
          wait_pixel(m, 100, 500, D_DESKTOP))  # (Not under the pointer.)
    out = m.expect(rb"killed: store page fault") or ""
    check("a program that crashes: the kernel says so", "*** crash (pid" in out, out)
    check("a program that crashes: desk says so (step 109)",
          text_shown(m, bold, 400, 319, "crash ended unexpectedly.", D_BLACK)
          and text_shown(m, sans, 400, 339, "Its exit code: 255", D_BLACK))
    m.click(636, 383)                   # OK.
    check("...OK: the notice goes", wait_pixel(m, 400, 330, D_DESKTOP))
    m.click(30, 752)
    check("a program that crashes: desk carries on, its start menu",
          text_shown(m, sans, 57, 715, "Shut Down", D_BLACK))
    m.press("esc")
    time.sleep(1.2)                     # (Processes: once a second.)
    check("a program that crashes: its process gone",
          text_shown(m, sans, 554, 219, "hang", D_BLACK)    # (Up a row.)
          and not text_shown(m, sans, 554, 235, "hang", D_BLACK))

    m.click(440, 520)                   # It loops, and reads no more.
    check("a program that reads its events: responding",
          not text_shown(m, bold, 347, 446, "Hang (Not", D_WHITE))
    m.type_text("x" * 140)              # Its pipe: 128 events, full.
    for _ in range(80):                 # Not at once: 5 seconds without
        if text_shown(m, bold, 347, 446, "Hang (Not", D_WHITE):    # an
            break                       # answer to desk's pings (109).
    check("a program that doesn't read its events: not responding",
          text_shown(m, bold, 347, 446, "Hang (Not", D_WHITE))
    m.click(30, 752)
    check("a program that doesn't read its events: desk carries on",
          text_shown(m, sans, 57, 715, "Shut Down", D_BLACK))
    m.press("esc")
    m.click(533, 452)                   # Its close button: end it?
    check("not responding: its close button asks (step 109)",
          text_shown(m, bold, 380, 319, "Hang is not responding.", D_BLACK))
    m.click(660, 383)                   # Wait: it stays.
    check("...Wait: the dialog goes, the program stays",
          wait_pixel(m, 380, 330, D_DESKTOP) and pixel(m, 440, 520) == (0xd0, 0xd0, 0xff))
    m.click(533, 452)
    m.click(568, 383)                   # End It.
    check("not responding: End It ends it, its window goes",
          wait_pixel(m, 440, 520, D_DESKTOP)
          and not text_shown(m, bold, 400, 319, "hang ended", D_BLACK))
    time.sleep(1.2)
    check("not responding: its process gone",
          not text_shown(m, sans, 554, 219, "hang", D_BLACK))

    m.click(720, 520)                   # slow: 8 seconds without reading.
    m.type_text("x" * 140)              # Its pipe: full. And then a new
    m.click(720, 451)                   # size, maximized: missed.
    m.click(720, 451)
    m.move(600, 760)
    check("a size that was missed, sent again (step 109)",
          any(wait_pixel(m, 900, 600, (0xd0, 0xff, 0xd0)) for _ in range(10)))
    leave_desk(m, start)

    start = len(m.out)
    m.type_text("desk greeter")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    time.sleep(1)
    m.press("ctrl", "c")                # (Step 105: a key for greeter.)
    check("Ctrl-C on desk: a key, nothing ends",
          not m.wait_prompt_for(start, 1)
          and soon(lambda: text_shown(m, bold, 187, 126, "Greeter", D_WHITE)))
    leave_desk(m, start)
    for _ in range(20):
        out = m.command("ps") or ""
        if "greeter" not in out:
            break
        time.sleep(0.1)
    check("desk's end ends its programs too",
          "desk" not in out and "greeter" not in out and "processes" not in out, out)


TERM_GRID = (24, 78, 80, 24)            # the Terminal's grid, where it opens


def term_text(m, area=TERM_GRID):
    """The Terminal's lines (step 105), read back with the font."""
    return ["".join(c for c, _ in line).rstrip() for line in m.screen_cells(area)]


def term_shows(m, lines, area=TERM_GRID):
    """Its first lines are these, within 3 seconds."""
    return soon(lambda: term_text(m, area)[:len(lines)] == lines)


def test_terminal(m):
    """The shell in a window (step 105): terminal runs sh with pipes for
    its input and output, shows what it writes in a grid, as the console
    does, and sends what's typed a line at a time. Ctrl-C, a key for
    desk's windows now, stops what sh runs."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    m.click(30, 752)
    slide(m, (170, 620), (330, 620), (330, program_y("Terminal")))    # Programs, Terminal.
    m.click(330, program_y("Terminal"))
    check("terminal: from Programs, a window, sh's prompt",
          term_shows(m, ["sh>"]) and text_shown(m, bold, 23, 56, "Terminal", D_WHITE),
          "\n".join(term_text(m)))
    m.type_text("echo hello")
    m.press("ret")
    term_shows(m, ["sh> echo hello", "hello", "sh>"])  # (Its answer, then
    m.type_text("echo tyop")            # the next: not in between.)            # A line, changed before it's sent.
    for _ in range(3):
        m.press("backspace")
    m.type_text("ypo")
    m.press("ret")
    check("terminal: what sh writes; a line typed, Backspace",
          term_shows(m, ["sh> echo hello", "hello", "sh> echo typo", "typo", "sh>"]),
          "\n".join(term_text(m)))
    m.press("up")                       # Step 181: sh keeps the lines
    m.press("up")                       # typed. Up, Up: the one before the
    m.press("ret")                      # last, run again.
    check("terminal: Up, Up: an earlier line, again",
          term_shows(m, ["sh> echo hello", "hello", "sh> echo typo", "typo",
                         "sh> echo hello", "hello", "sh>"]), "\n".join(term_text(m)))
    m.type_text("ech")                  # Step 182: Tab, the rest of a
    m.press("tab")                      # program's name.
    m.type_text("tab")
    m.press("ret")
    check("terminal: Tab completes a name",
          term_shows(m, ["sh> echo hello", "hello", "sh> echo typo", "typo",
                         "sh> echo hello", "hello", "sh> echo tab", "tab", "sh>"]),
          "\n".join(term_text(m)))
    m.type_text("clear")
    m.press("ret")
    term_shows(m, ["sh>", ""])          # (Cleared first: then typed.)
    m.type_text("spin")
    m.press("ret")
    time.sleep(0.5)
    m.press("ctrl", "c")                # What sh runs: it stops.
    m.type_text("half a line")
    m.press("ctrl", "c")                # At the prompt: dropped.
    lines = []
    if soon(lambda: "sh> half a line^C" in term_text(m)):
        lines = term_text(m)
    check("terminal: Ctrl-C stops what sh runs, and drops a line",
          len(lines) > 4 and lines[0] == "sh> spin" and lines[1].endswith("^C")
          and lines[2] == "[exited with code 255]" and lines[3] == "sh> half a line^C"
          and lines[4] == "sh>", "\n".join(lines))
    m.type_text("escapes")              # (Compiled by the console's test.)
    m.press("ret")
    check("terminal: the escape sequences, as the console's",
          soon(lambda: term_text(m)[:9] == ["first line", "", "", "", " " * 9 + "at row 5, column 10",
                                           "", " reversed  and not", "", "gone"]),
          "\n".join(term_text(m)))
    cells = m.screen_cells(TERM_GRID)
    check("terminal: reverse video", "".join(c for c, r in cells[6] if r) == " reversed ")
    m.type_text("ps")
    m.press("ret")
    check("terminal: sh and its programs, processes of their own",
          soon(lambda: any(l.endswith(" terminal") for l in term_text(m))
               and any(l.endswith(" sh") for l in term_text(m))), "\n".join(term_text(m)))
    m.click(400, 56)                    # Its title, twice: maximized.
    m.click(400, 56)
    m.move(600, 760)                    # (The pointer: out of the way.)
    big = (8, 28, 84, 39)               # (1016 x 711: 84 columns, 39 rows.)
    m.type_text("clear")
    m.press("ret")
    term_shows(m, ["sh>", ""], big)
    m.type_text("echo " + "x" * 79)     # 84 columns: on one line.
    m.press("ret")
    check("terminal: maximized, a bigger grid",
          term_shows(m, ["sh> echo " + "x" * 75, "xxxx", "x" * 79, "sh>"], big),
          "\n".join(term_text(m, big)))
    m.type_text("exit")                 # sh ends: so does the terminal.
    m.press("ret")
    check("terminal: exit, its window goes", wait_pixel(m, 300, 400, D_DESKTOP))

    m.click(30, 752)                    # Another, and its close button
    slide(m, (170, 620), (330, 620), (330, program_y("Terminal")))    # while spin runs.
    m.click(330, program_y("Terminal"))
    term_shows(m, ["sh>"])
    m.type_text("spin")
    m.press("ret")
    time.sleep(0.5)
    m.click(975, 61)
    check("terminal: closed while a program runs, its window goes",
          wait_pixel(m, 300, 400, D_DESKTOP))
    leave_desk(m, start)
    out = m.command("ps") or ""
    check("terminal: closed, sh and spin end too",
          "terminal" not in out and not re.search(r" sh$", out, re.M) and "spin" not in out, out)


# The Programs menu's items, in order (step 107): it sits on the taskbar,
# so each one more moves the others up.
PROGRAMS = ["Welcome", "Processes", "Calculator", "Editor", "Greeter", "Terminal", "Files",
            "Sketch", "Rally", "Chat", "Page Viewer", "Pictures", "Clock", "Calendar", "Drift",
            "Tunes", "Screensaver"]


def program_y(name):
    """The middle of Start, Programs, name: where to click it."""
    return 723 - 22 * (len(PROGRAMS) - 1 - PROGRAMS.index(name))


def open_program(m, name, park=True):
    """Start, Programs, and this item: its window, once it has drawn. park:
    the pointer moved out of the way after."""
    y = program_y(name)
    m.click(30, 752)
    slide(m, (170, 620), (330, 620), (330, y))
    m.click(330, y)
    time.sleep(1.5)
    if not park:
        return
    m.move(330, 735)                    # Out of the way, above the taskbar
    time.sleep(0.1)                     # (where it clicked moves with the
                                        # menu), once the click is taken.


def test_clipboard(m):
    """Copy and paste between programs (step 106): desk keeps the
    clipboard in memory it shares; a program sends it a text in pieces
    (window_copy), and reads it there (window_paste)."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Calculator")                # The Calculator: a result, copied.
    m.type_text("12*12=")
    m.press("ctrl", "c")
    open_program(m, "Editor")                # The Editor: pasted.
    m.type_text("x = ")
    m.press("ctrl", "v")
    check("clipboard: the Calculator's result, pasted in the Editor",
          soon(lambda: editor_line(m, sans, 0, "x = 144")))
    m.press("ret")
    m.type_text("echo from the editor")
    m.key("shift")                      # Shift-Home: the line, selected.
    m.press("home")
    m.key("shift", down=False)
    m.press("ctrl", "c")
    check("clipboard: the Editor's selection, copied",
          soon(lambda: editor_status(m, sans, "Copied 20 bytes", "Ln 2, Col 1"))
          and pixel(m, 132, 146) == (0xb4, 0xd0, 0xf4))
    open_program(m, "Terminal")                # The Terminal: pasted, as typed.
    m.press("ctrl", "v")
    m.press("ret")
    check("clipboard: pasted in the Terminal, a command",
          term_shows(m, ["sh> echo from the editor", "from the editor", "sh>"]),
          "\n".join(term_text(m)))
    m.drag([(30, 105), (120, 105), (198, 105)])     # Its output: selected,
    m.key("ctrl")                       # Ctrl-Shift-C: copied.
    m.key("shift")
    m.press("c")
    m.key("shift", down=False)
    m.key("ctrl", down=False)
    m.move(600, 760)                    # (The pointer: off the cells.)
    cells = m.screen_cells(TERM_GRID)
    check("clipboard: the Terminal's selection, reversed",
          "".join(c for c, r in cells[1] if r) == "from the editor")
    m.click(620, 752)                   # The Editor's taskbar button.
    m.press("ctrl", "a")
    m.press("ctrl", "v")                # All of it, replaced.
    check("clipboard: the Terminal's text, pasted in the Editor",
          soon(lambda: editor_line(m, sans, 0, "from the editor")
               and editor_status(m, sans, None, "Ln 1, Col 16")))
    m.press("ctrl", "a")
    m.click(178, 113)                   # Edit, Cut.
    m.click(220, 166)
    check("clipboard: Edit, Cut", soon(lambda: editor_status(m, sans, "Copied 15 bytes", "Ln 1, Col 1"))
          and pixel(m, 135, 136) == D_WHITE)
    m.type_text("7*6=")
    m.press("ctrl", "a")
    m.press("ctrl", "c")
    m.click(460, 752)                   # The Calculator's: a paste, as
    m.press("esc")                      # if typed.
    m.press("ctrl", "v")
    check("clipboard: pasted in the Calculator, worked out",
          soon(lambda: calc_shows(m, sans, "42")))
    leave_desk(m, start)


FILES_ROW = (212, 170)                  # its first row's name (step 107)
FILES_CHANGED = (376, 170)              # and when it was changed (step 138)
FILES_STATUS = (190, 457)               # its status bar's text


def files_row(m, sans, k, text, color=D_BLACK):
    """Files' row k (from the top shown) is this name."""
    return text_shown(m, sans, FILES_ROW[0], FILES_ROW[1] + 20 * k, text, color)


def files_status(m, sans, text):
    return text_shown(m, sans, FILES_STATUS[0], FILES_STATUS[1], text, D_BLACK)


def test_files(m):
    """A file browser (step 107): files lists a folder, and asks desk to
    start what it opens (REQUEST_START): a text in an Editor, a program
    in a Terminal, or in its own window if it's made for one."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Files")
    check("files: from Programs, a window: the top folder",
          text_shown(m, bold, 187, 76, "Files - /", D_WHITE)
          and text_shown(m, sans, 224, 123, "/", D_BLACK)
          and text_shown(m, sans, 192, 150, "Name", D_BLACK))
    m.press("end")
    check("files: End, the last file chosen, the list scrolled",
          soon(lambda: files_status(m, sans, "zone: a program"))  # (step 167)
          and pixel(m, 595, 425) == (0xc0, 0xc0, 0xc0))     # (The thumb.)
    m.click(200, 103)                   # File, New Folder.
    m.click(240, 148)
    check("files: New Folder: made, first, chosen",
          files_status(m, sans, "Made new-folder")
          and files_row(m, sans, 0, "new-folder", D_WHITE))
    check("files: a Changed column (step 138): the folder made now",  # (UTC:
          text_shown(m, sans, FILES_CHANGED[0], 150, "Changed", D_BLACK)  # this
          and any(text_shown(m, sans, *FILES_CHANGED, time.strftime(  # minute
              "%Y-%m-%d %H:%M", time.gmtime(time.time() - back)), D_WHITE)  # or the
              for back in (0, 60)))                                   # last.)
    m.press("ret")                      # Into it.
    check("files: Enter, into the folder",
          text_shown(m, bold, 187, 76, "Files - /new-folder", D_WHITE)
          and files_status(m, sans, ""))
    m.click(200, 103)                   # File, Terminal Here.
    m.click(240, 222)
    check("files: a Terminal, its sh in the folder",    # (Its cd may come
          soon(lambda: any(l.endswith("sh:/new-folder>")    # before sh's first
                           for l in term_text(m)[:2])),     # prompt, or after.)
          "\n".join(term_text(m)))
    m.type_text("echo hi > note.txt")
    m.press("ret")
    m.type_text("exit")
    m.press("ret")
    wait_pixel(m, 100, 500, D_DESKTOP)
    m.click(400, 76)                    # Files, in front: within a
    check("files: what changed elsewhere, shown",   # second, the file.
          files_row(m, sans, 0, "note.txt") and files_status(m, sans, ""))
    m.click(250, 177)                   # A double click: opened, in an
    m.click(250, 177)                   # Editor.
    check("files: a text, opened in the Editor",
          soon(lambda: editor_line(m, sans, 0, "hi")
               and editor_status(m, sans, "Opened /new-folder/note.txt", None)))
    m.click(400, 76)
    m.press("delete")                   # Delete: to the Trash (step 140).
    check("files: Delete, to the Trash",
          soon(lambda: files_status(m, sans, "Moved note.txt to the Trash")))
    m.press("backspace")                # Up: the folder we were in, chosen.
    check("files: Backspace, the folder above, ours chosen",
          text_shown(m, bold, 187, 76, "Files - /", D_WHITE)
          and files_row(m, sans, 0, "new-folder", D_WHITE))
    m.press("shift", "delete")          # Shift: for good, a dialog asks.
    time.sleep(1)
    m.press("ret")
    check("files: Shift-Delete, asked: a folder, deleted for good",
          soon(lambda: files_status(m, sans, "Deleted new-folder")))
    m.press("home")
    m.type_text("d")                    # date: not for windows, so in a
    m.press("ret")                      # Terminal.
    check("files: a program, run in a Terminal",
          soon(lambda: term_shows(m, ["sh> /date"])) and soon(lambda: re.match(
              r"\w{3} \d{4}-\d\d-\d\d ", (term_text(m) + ["", ""])[1]) is not None),
          "\n".join(term_text(m)))
    m.click(460, 752)                   # (Its taskbar button: the
    m.press("home")                     # Terminal covers it.)
    m.type_text("gg")                   # gfx.hob, then greeter: in a
    m.press("ret")                      # window of its own.
    check("files: a program for windows, in its own, in front",
          files_status(m, sans, "Opened greeter")
          and soon(lambda: pixel(m, 183, 80) != D_ACTIVE))
    leave_desk(m, start)
    m.command("rm /trash/note.txt")
    m.command("rm /trash")


def test_rename_and_paste(m):
    """Files, since step 110: Rename (F2), the name edited in its row, the
    kernel's rename doing the rest; Copy and Paste (a copy, under a free
    name); Cut and Paste (moved, with rename)."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m.command("write zz.txt copied by Files")   # (The last file.)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Files")
    text_shown(m, bold, 187, 76, "Files - /", D_WHITE)
    m.click(200, 103)                   # File, New Folder.
    m.click(240, 148)
    files_status(m, sans, "Made new-folder")
    m.press("f2")
    check("rename: F2, the name in a box to type in",
          files_status(m, sans, "Type a new name, then Enter")
          and files_row(m, sans, 0, "new-folder", D_BLACK))
    for _ in range(10):
        m.press("backspace")
    m.type_text("work")
    check("rename: typed", files_row(m, sans, 0, "work", D_BLACK))
    m.press("ret")
    check("rename: Enter, renamed by the kernel",
          files_status(m, sans, "Renamed new-folder to work")
          and files_row(m, sans, 0, "work", D_WHITE))
    m.press("f2")
    for _ in range(4):
        m.press("backspace")
    m.type_text("hello.txt")
    m.press("ret")
    check("rename: a name that's taken, refused",
          files_status(m, sans, "Can't rename work: that name is taken")
          and files_row(m, sans, 0, "work", D_WHITE))
    m.press("end")                      # zz.txt
    m.press("ctrl", "c")
    check("files: Ctrl-C, the file's path copied",
          files_status(m, sans, "Copied zz.txt"))
    m.press("ctrl", "v")
    check("files: Ctrl-V, a copy, under a free name",
          files_status(m, sans, "Pasted zz-2.txt"))
    m.press("ctrl", "x")
    check("files: Ctrl-X, cut", files_status(m, sans, "Cut zz-2.txt (Paste moves it)"))
    m.press("home")
    m.press("ret")                      # Into work, and Paste: moved.
    text_shown(m, bold, 187, 76, "Files - /work", D_WHITE)
    m.press("ctrl", "v")
    check("files: Paste after a Cut, moved",
          files_status(m, sans, "Moved zz-2.txt here")
          and files_row(m, sans, 0, "zz-2.txt", D_WHITE))
    m.press("ctrl", "v")
    check("files: Paste again: gone from where it was",
          files_status(m, sans, "Can't copy zz-2.txt: no such file or folder"))
    m.press("backspace")
    m.press("end")
    m.click(240, 103)                   # Edit, Copy: the same, from the
    m.click(260, 148)                   # menu.
    check("files: Edit, Copy", files_status(m, sans, "Copied zz.txt"))
    m.click(200, 103)                   # A Terminal: the path pasted as
    m.click(240, 222)                   # text.
    term_shows(m, ["sh> cd /", "sh>"])
    m.press("ctrl", "v")
    check("files: the path, pasted in a Terminal",
          term_shows(m, ["sh> cd /", "sh> /zz.txt"]), "\n".join(term_text(m)))
    m.press("ret")
    leave_desk(m, start)
    out = m.command("cat work/zz-2.txt")
    check("files: the copy, moved, holds what the file did",
          out == m.command("cat zz.txt") and "copied by Files" in (out or ""), out)


def test_files_search(m):
    """Files, since step 192: Edit, Find (Ctrl-F) looks in the folder and
    in all those below it; what it finds is shown as the rows, by their
    paths from the folder, until Esc."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m.command("mkdir /fs1")             # (The kernel's shell: a folder
    m.command("mkdir /fs1/deep")        # at a time.)
    m.command("write /fs1/deep/needle.txt in a haystack")
    m.command("write /fs1/hay.txt hay")
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Files")
    text_shown(m, bold, 187, 76, "Files - /", D_WHITE)
    m.press("ctrl", "f")
    check("search: Ctrl-F, what to find typed on the status bar",
          files_status(m, sans, "Find: _"))
    m.type_text("Needle")
    m.press("ret")
    check("search: Enter, found below, by its path, chosen",
          soon(lambda: text_shown(m, bold, 187, 76, 'Files - "Needle" in /', D_WHITE))
          and files_row(m, sans, 0, "fs1/deep/needle.txt", D_WHITE)
          and files_status(m, sans, "fs1/deep/needle.txt: a text"))
    m.press("ret")
    check("search: what was found, opened in the Editor",
          soon(lambda: editor_status(m, sans, "Opened /fs1/deep/needle.txt", None)))
    m.click(400, 76)                    # Files, in front.
    m.press("esc")
    check("search: Esc, the folder again",
          text_shown(m, bold, 187, 76, "Files - /", D_WHITE)
          and files_status(m, sans, ""))
    m.press("ctrl", "f")
    m.type_text("deep")
    m.press("ret")
    files_row(m, sans, 0, "fs1/deep", D_WHITE)
    m.press("ret")
    check("search: a folder found, gone into",
          text_shown(m, bold, 187, 76, "Files - /fs1/deep", D_WHITE)
          and files_row(m, sans, 0, "needle.txt"))
    m.press("backspace")
    m.click(240, 103)                   # Edit, Find: the same, from the
    m.click(260, 230)                   # menu; a wildcard.
    m.type_text("*.TXT")
    m.press("ret")
    check("search: a wildcard, capitals or not, from the folder shown",
          text_shown(m, bold, 187, 76, 'Files - "*.TXT" in /fs1', D_WHITE)
          and files_row(m, sans, 0, "deep/needle.txt", D_WHITE)
          and files_row(m, sans, 1, "hay.txt"))
    m.press("backspace")
    m.press("ctrl", "f")
    m.type_text("zebra")
    m.press("ret")
    check("search: nothing found, said",
          files_status(m, sans, "Nothing named like zebra here, or below"))
    m.press("esc")
    leave_desk(m, start)
    for gone in ("/fs1/deep/needle.txt", "/fs1/hay.txt", "/fs1/deep", "/fs1"):
        m.command("rm " + gone)


def term_colours(m, row, rgb, area=TERM_GRID):
    """The columns of the Terminal's row k (from the top) that have a pixel
    of this colour (step 111)."""
    width, _, data = m.screenshot()
    left, top, cols, _ = area
    found = []
    for col in range(cols):
        x0, y0 = left + col * 12, top + row * 18
        if any(tuple(data[((y0 + y) * width + x0 + x) * 3:((y0 + y) * width + x0 + x) * 3 + 3])
               == rgb for y in range(18) for x in range(12)):
            found.append(col)
    return found


def test_scrollback(m):
    """The Terminal, since step 111: colours (ESC [ 34 m...), which ls and
    grep use when their output is a Terminal's (is_terminal); and 500
    lines kept above the grid: the wheel, Shift-Page Up, a selection up
    there."""
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Terminal")
    term_shows(m, ["sh>"])
    m.type_text("mkdir box box/blue")
    m.press("ret")
    term_shows(m, ["sh> mkdir box box/blue", "sh>"])
    m.type_text("ls box")
    m.press("ret")
    check("terminal: ls, a folder in blue",
          term_shows(m, ["sh> mkdir box box/blue", "sh> ls box",
                         "                          folder", "0 files, 1 folder", "sh>"])
          and term_colours(m, 2, (0x88, 0xac, 0xff)) == [2, 3, 4, 5, 6],
          "\n".join(term_text(m)))
    m.type_text("echo hello there | grep ell")
    m.press("ret")
    check("terminal: grep, what it found in red",
          term_shows(m, ["sh> mkdir box box/blue", "sh> ls box",
                         "                          folder", "0 files, 1 folder",
                         "sh> echo hello there | grep ell", "h   o there", "sh>"])
          and term_colours(m, 5, (0xff, 0x74, 0x68)) == [1, 2, 3],
          "\n".join(term_text(m)))
    m.type_text("ls box | cat")
    m.press("ret")
    check("terminal: ls into a pipe: no colours",
          soon(lambda: term_text(m)[7] == "  " + "blue/".ljust(24) + "folder"),
          "\n".join(term_text(m)))
    m.type_text("cat numbers.txt")
    m.press("ret")
    check("terminal: 100 lines, the last ones shown",
          term_shows(m, ["line 78"]) and term_text(m)[22:24] == ["line 100", "sh>"],
          "\n".join(term_text(m)))
    m.click(300, 300, "wheel-up")
    check("terminal: the wheel, 3 lines back",
          soon(lambda: term_text(m)[0] == "line 75" and term_text(m)[23] == "line 98"),
          "\n".join(term_text(m)))
    m.press("shift", "pgup")
    check("terminal: Shift-Page Up, a page back",
          soon(lambda: term_text(m)[0] == "line 52" and term_text(m)[23] == "line 75"),
          "\n".join(term_text(m)))
    m.drag([(26, 87), (60, 87), (100, 87)])     # "line 52", selected.
    m.press("ctrl", "shift", "c")
    m.type_text("echo ")                # Typing: down, at the prompt.
    check("terminal: typing, back down to the grid",
          soon(lambda: term_text(m)[23] == "sh> echo"), "\n".join(term_text(m)))
    m.press("ctrl", "v")
    m.press("ret")
    check("terminal: a selection in the history, copied",
          soon(lambda: term_text(m)[22:24] == ["line 52", "sh>"]), "\n".join(term_text(m)))
    m.type_text("rm box/blue box")
    m.press("ret")
    m.type_text("exit")
    m.press("ret")
    wait_pixel(m, 300, 300, D_DESKTOP)
    leave_desk(m, start)


def test_full_screen(m):
    """The Terminal, since step 112: edit, a full-screen program, runs in
    it. getc reads the Terminal's pipe; edit asks for each key as it's
    typed (ESC [ ? 60 h), the arrows come as ESC [ D...; sh's prompt puts
    the Terminal back to lines."""
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Terminal")
    term_shows(m, ["sh>"])
    m.type_text("edit t.txt")
    m.press("ret")
    check("terminal: edit, full screen, its size asked and answered",
          soon(lambda: "t.txt" in term_text(m)[22] and "Ctrl-S: save" in term_text(m)[23]),
          "\n".join(term_text(m)))
    m.type_text("ab")
    m.press("left")
    m.type_text("X")
    m.press("end")
    m.press("ret")
    m.type_text("second")
    m.press("up")
    m.press("end")
    m.type_text("!")
    check("terminal: keys at once, the arrows as escapes, nothing shown twice",
          soon(lambda: term_text(m)[:3] == ["aXb!", "second", "~"]), "\n".join(term_text(m)))
    m.press("ctrl", "s")
    m.press("ctrl", "q")
    check("terminal: Ctrl-S, Ctrl-Q, back at sh's prompt",
          term_shows(m, ["sh>"]), "\n".join(term_text(m)))
    m.type_text("cat t.txt")
    m.press("ret")
    check("terminal: what edit saved; lines again",
          term_shows(m, ["sh> cat t.txt", "aXb!", "secondsh>"]),   # (No newline
          "\n".join(term_text(m)))                                  # at its end.)
    m.type_text("rm t.txt")
    m.press("ret")
    m.type_text("exit")
    m.press("ret")
    wait_pixel(m, 300, 300, D_DESKTOP)
    leave_desk(m, start)


LIST_Y = 456                            # the Editor's list of errors, one long: its row
FD_TITLE = (213, 146)                   # the file dialog over the Editor (step 157):
FD_NOTE = (222, 449)                      # its title, its note ("No such file")
FD_RED = (0xc0, 0, 0)
FD_FOLDER = (0x60, 0x40, 0)             # a folder's name in it
FD_ROW = (248, 207)                     # its first row's name
FD_UP, FD_OK = (548, 183), (449, 455)   # its buttons
PIC_FD_TITLE = (117, 116)               # Pictures' dialog: its title, its
PIC_FD_FIELD = (202, 399)               # file name
TOAST_BACK = (0xff, 0xff, 0xf0)          # a notification (step 159)
SHOT_CALC = (260, 250)                  # the Calculator's frame (step 158)


def until(test, seconds):
    """test() is true within this many seconds."""
    end = time.time() + seconds
    while time.time() < end:
        if test():
            return True
        time.sleep(0.1)
    return test()


def test_build(m):
    """Build from the Editor (step 114): Ctrl-B runs hobc on the file,
    its output read through a pipe while the Editor goes on; the errors
    listed under the text (one in each function: step 120), the first gone
    to; F8 and a click go to one.
    Ctrl-R builds, then runs the program in a Terminal."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Editor")
    for line in ['import "std";', "fn main(args: []u8) -> i64 {",
                 "    print(greeting);", "    return two();", "}",
                 "fn two() -> i64 {", "    return nothing;", "}"]:
        m.type_text(line)
        m.press("ret")
    m.press("ctrl", "b")                # No name yet: Save As first.
    check("build: not saved yet, Save As",
          text_shown(m, bold, *FD_TITLE, "Save As", D_WHITE)
          # The dialog covers the end of the status bar's message.
          and editor_status(m, sans, "Save it first", None))
    m.type_text("hi.hob")
    m.press("ret")
    m.press("ctrl", "b")
    check("build: hobc's errors, the first gone to",
          until(lambda: editor_status(m, sans, "Error 1 of 2: error: unknown name", "Ln 3, Col 11"), 40))
    check("build: both listed under the text: one in main, one in two (step 120)",
          text_shown(m, sans, 130, LIST_Y - 16, "hi.hob:3:11: error: unknown name", D_BLACK)
          and text_shown(m, sans, 130, LIST_Y, "hi.hob:7:12: error: unknown name", D_BLACK))
    m.press("f8")
    check("build: F8 goes to the next",
          soon(lambda: editor_status(m, sans, "Error 2 of 2", "Ln 7, Col 12")))
    m.press("end")                      # "nothing;", replaced.
    for _ in range(len("nothing;")):
        m.press("backspace")
    m.type_text("0;")
    m.click(300, LIST_Y - 12)           # The first error, clicked (the
                                        # list grows up, a row an error).
    check("build: a click on an error goes there",
          soon(lambda: editor_status(m, sans, None, "Ln 3, Col 11")))
    m.press("shift", "end")             # "greeting);", replaced.
    m.type_text('"built here\\n");')
    m.press("ctrl", "r")                # Built again, then run.
    check("build: no errors, run in a Terminal",
          until(lambda: term_text(m)[:3] in (["sh> ./hi", "built here", "sh>"],
                                             ["./hi", "sh> built here", "sh>"]), 40),
          "\\n".join(term_text(m)))
    m.type_text("exit")
    m.press("ret")
    time.sleep(1)
    check("build: hobc's last line on the status bar",
          editor_status(m, sans, "hobc: wrote hi (", None))
    m.click(140, 113)                   # File, Exit.
    m.click(180, 232)
    wait_pixel(m, 400, 300, D_DESKTOP)
    leave_desk(m, start)
    out = m.command("hi") or ""
    check("build: the program, in the shell", "built here" in out, out)


HERE_BACK, BREAK_BACK = (0xff, 0xf0, 0xa0), (0xf4, 0xc4, 0xc4)     # (step 156)


def backed(m, color):
    """The Editor's text, a line's background in this colour, on its
    right (x 600): its y, or None."""
    width, _, rgb = m.screenshot()
    for y in range(140, LIST_Y - 40):
        i = (y * width + 600) * 3
        if tuple(rgb[i:i + 3]) == color:
            return y
    return None


def test_editor_debug(m):
    """Debug from the Editor (step 156): F9 puts a breakpoint on the
    cursor's line; F5 builds with hobc -g and runs to it; the line it
    stopped at lit, the panel under the text says where and the locals'
    values; F6 the next line; its output in the panel; F5 to the end."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Editor")
    for line in ['import "std";', "fn main(args: []u8) -> i64 {",
                 "    n: i64 = 5;", "    n = n * 2;", '    print("ten\\n");',
                 "    return n;", "}"]:
        m.type_text(line)
        m.press("ret")
    m.press("ctrl", "s")                # Save As: its name.
    text_shown(m, bold, *FD_TITLE, "Save As", D_WHITE)
    m.type_text("dbg1.hob")
    m.press("ret")
    until(lambda: editor_status(m, sans, None, "Ln 8, Col 1"), 5)
    for _ in range(4):
        m.press("up")
    m.press("f9")
    check("debug: F9, a breakpoint on line 4",
          until(lambda: editor_status(m, sans, "A breakpoint on this line", "Ln 4, Col 1"), 5)
          and backed(m, BREAK_BACK) is not None)
    m.press("ctrl", "home")
    m.press("f5")
    check("debug: F5 builds it (-g), runs it, stops at the breakpoint",
          until(lambda: editor_status(m, sans, "Stopped: main, dbg1.hob:4 (a breakpoint)",
                                      "Ln 4, Col 1"), 40))
    lit = backed(m, HERE_BACK)
    check("debug: the line it stopped at, lit", lit is not None, str(lit))
    check("debug: the panel: where, the locals, its output (nothing yet)",
          text_shown(m, sans, 130, LIST_Y - 32, "Stopped: main, dbg1.hob:4 (a breakpoint)", D_BLACK)
          and text_shown(m, sans, 130, LIST_Y - 16, 'args = ""   n = 5', D_BLACK)
          and text_shown(m, sans, 130, LIST_Y, "Output:", D_BLACK))
    m.press("f6")
    check("debug: F6, the next line, n changed",
          until(lambda: editor_status(m, sans, "Stopped: main, dbg1.hob:5", "Ln 5, Col 1"), 10)
          and text_shown(m, sans, 130, LIST_Y - 16, 'args = ""   n = 10', D_BLACK)
          and lit is not None and (backed(m, HERE_BACK) or 0) > lit)     # (lower)
    m.press("f6")
    check("debug: F6 again: what it printed, in the panel",
          until(lambda: editor_status(m, sans, "Stopped: main, dbg1.hob:6", "Ln 6, Col 1"), 10)
          and text_shown(m, sans, 130, LIST_Y, "Output: ten", D_BLACK))
    m.press("f5")
    check("debug: F5, on to the end: its exit code",
          until(lambda: editor_status(m, sans, "The program ended, exit code 10", None), 10)
          and backed(m, HERE_BACK) is None and backed(m, BREAK_BACK) is not None)
    m.click(140, 113)                   # File, Exit.
    m.click(180, 232)
    wait_pixel(m, 400, 300, D_DESKTOP)
    leave_desk(m, start)


def test_file_dialogs(m):
    """The Open and Save dialog programs share (step 157): Save As in the
    Editor, a double click on a folder goes in, Up comes back; Open shows
    the file's folder, a click on a file and OK opens it; a name that isn't
    there: "No such file"; Pictures' Ctrl-O, a name, Enter: that picture."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m.command("mkdir /a")               # "a/": the first folder in /.
    m.command("mkdir /a/inner")
    m.command("write /a/one.txt the first one")
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Editor")
    m.type_text("the second one")
    def row(r, name, ink=D_BLACK):
        return text_shown(m, sans, FD_ROW[0], FD_ROW[1] + r * 17, name, ink)
    def look_in(folder):
        return text_shown(m, sans, 222, 176, "Look in: " + folder, D_BLACK)
    m.press("ctrl", "s")
    check("dialogs: Save As, in /, folders first",
          text_shown(m, bold, *FD_TITLE, "Save As", D_WHITE)
          and look_in("/") and row(0, "a/", FD_FOLDER))
    for _ in range(2):                  # A double click: into it.
        m.click(FD_ROW[0] + 200, FD_ROW[1] + 6)
    check("dialogs: a double click on a folder: in it",
          look_in("/a") and row(0, "inner/", FD_FOLDER) and row(1, "one.txt"))
    m.click(*FD_UP)
    check("dialogs: Up: back in /", look_in("/") and row(0, "a/", FD_FOLDER))
    for _ in range(2):
        m.click(FD_ROW[0] + 200, FD_ROW[1] + 6)
    look_in("/a")
    m.type_text("two.txt")
    m.press("ret")
    check("dialogs: saved in the folder",
          editor_status(m, sans, "Saved /a/two.txt", None))
    m.press("ctrl", "o")                # Open: the file's folder.
    check("dialogs: Open, in the file's folder",
          text_shown(m, bold, *FD_TITLE, "Open", D_WHITE)
          and look_in("/a") and row(2, "two.txt", D_WHITE))
    m.click(FD_ROW[0] + 200, FD_ROW[1] + 17 + 6)
    m.click(*FD_OK)
    check("dialogs: a click on a file, OK: opened",
          editor_status(m, sans, "Opened /a/one.txt", None)
          and editor_line(m, sans, 0, "the first one"))
    m.press("ctrl", "o")
    for _ in range(len("one.txt")):
        m.press("backspace")
    m.type_text("three.txt")
    m.press("ret")
    check("dialogs: a name that isn't there: said",
          text_shown(m, sans, *FD_NOTE, "No such file", FD_RED))
    m.press("esc")
    leave_desk(m, start)
    check("dialogs: what was saved", "the second one" in (m.command("cat /a/two.txt") or ""))
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Pictures")
    until(lambda: pic_status(m, sans, "a1.bmp"), 5)
    m.press("ctrl", "o")
    check("dialogs: Pictures' Open, the picture's name in it",
          text_shown(m, bold, *PIC_FD_TITLE, "Open", D_WHITE)
          and text_shown(m, sans, *PIC_FD_FIELD, "a1.bmp", D_BLACK))
    for _ in range(len("a1.bmp")):
        m.press("backspace")
    m.type_text("a3.bmp")
    m.press("ret")
    check("dialogs: Pictures: the one chosen",
          soon(lambda: pic_status(m, sans, "a3.bmp   40 x 30, 8 bits")))
    leave_desk(m, start)
    for path in ["/a/one.txt", "/a/two.txt", "/a/inner", "/a"]:
        m.command("rm " + path)         # (/drop: the first folder, later.)


def test_print_screen(m):
    """Print Screen (step 158): the whole screen in
    /screenshots/screen1.bmp; Alt-Print Screen, the window in front only
    (its frame too), screen2.bmp; Pictures shows it."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Calculator")
    until(lambda: calc_shows(m, sans, "0"), 5)
    m.press("sysrq")
    time.sleep(2)                       # (2.3 MB to write.)
    m.press("alt", "sysrq")
    time.sleep(1)
    leave_desk(m, start)
    out = m.command("ls screenshots") or ""
    sizes = dict(re.findall(r"  (\S+) +(\d+) bytes", out))
    check("print screen: the screen, 1024 x 768, 24 bits",
          sizes.get("screen1.bmp") == str(54 + 1024 * 3 * 768), out)
    w, h = SHOT_CALC
    check("print screen: Alt: the window in front, its frame",
          sizes.get("screen2.bmp") == str(54 + (w * 3 + 3) // 4 * 4 * h), out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Pictures")
    until(lambda: pic_status(m, sans, "a1.bmp"), 5)
    m.press("ctrl", "o")
    text_shown(m, bold, *PIC_FD_TITLE, "Open", D_WHITE)
    for _ in range(len("a1.bmp")):
        m.press("backspace")
    m.type_text("/screenshots/screen2.bmp")
    m.press("ret")
    check("print screen: Pictures shows it",
          soon(lambda: pic_status(m, sans, f"screen2.bmp   {w} x {h}, 24 bits")))
    leave_desk(m, start)
    m.command("rm /screenshots/screen1.bmp")    # (2.3 MB: the disk's room,
    m.command("rm /screenshots/screen2.bmp")    # for the tests after.)


def toast_shows(m, sans, bold, k, who, what, more=None):
    """desk's notification k (step 159), the first at the bottom right:
    from whom, in bold, its text, its second line."""
    x, y = 1024 - 300 - 8 + 14, 768 - 30 - (k + 1) * (58 + 6)
    return (text_shown(m, bold, x, y + 8, who, D_BLACK)
            and text_shown(m, sans, x, y + 26, what, D_BLACK)
            and (more is None or text_shown(m, sans, x, y + 41, more, D_BLACK)))


def toast_gone(m, k):
    return pixel(m, 1024 - 300 - 8 + 100, 768 - 30 - (k + 1) * (58 + 6) + 4) != TOAST_BACK


def test_notifications(m):
    """Notifications (step 159): notify, from the Terminal: a box at the
    bottom right, from whom, two lines; a click puts it away. Three at
    once; a fourth takes the oldest's place; Print Screen says where its
    picture went; after 5 seconds they're gone."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Terminal")
    term_shows(m, ["sh>"])
    m.type_text("notify -from backup Copied 12 files\\nnothing left out")
    m.press("ret")
    check("notify: its box, from whom, two lines",
          toast_shows(m, sans, bold, 0, "backup", "Copied 12 files", "nothing left out"))
    m.click(1024 - 150, 768 - 30 - 64 + 30)
    check("notify: a click puts it away", soon(lambda: toast_gone(m, 0)))
    for word in ["one", "two", "three", "four"]:
        m.type_text("notify " + word)
        m.press("ret")
        time.sleep(0.5)
    check("notify: three at once, the fourth in the oldest's place",
          toast_shows(m, sans, bold, 0, "notify", "four")
          and toast_shows(m, sans, bold, 1, "notify", "two")
          and toast_shows(m, sans, bold, 2, "notify", "three"))
    m.press("sysrq")                    # (2.3 MB to write first: in the
    check("notify: Print Screen says where its picture went",    # oldest's
          until(lambda: any(toast_shows(m, sans, bold, k, "Print Screen",   # place,
                                        "/screenshots/screen1.bmp")         # or a
                            for k in range(3)), 20))                        # free one.)
    time.sleep(5.5)
    check("notify: after 5 seconds, gone",
          soon(lambda: all(toast_gone(m, k) for k in range(3))))
    badge = 1024 - 70 - 28              # Kept (step 177): 6 not seen yet,
    check("notify: by the clock, how many weren't seen (step 177)",    # a
          text_shown(m, bold, badge + (24 - font_pixels(bold, 0, 0, "6")[1]) // 2,     # badge.
                     768 - 30 + 9, "6", D_WHITE))
    m.click(1024 - 35, 768 - 15)        # The clock: the list.
    hx, hy = 1024 - 388 + 4, 768 - 30 - 430 + 23
    check("notify: a click on the clock, the list, newest first",
          text_shown(m, bold, hx + 64, hy + 16, "Print Screen", D_BLACK)
          and text_shown(m, bold, hx + 64, hy + 56, "notify", D_BLACK)
          and text_shown(m, sans, hx + 64, hy + 73, "four", D_BLACK)
          and text_shown(m, sans, hx + 64, hy + 14 + 5 * 40 + 19, "Copied 12 files nothing left out", D_BLACK))
    check("...and the badge gone", soon(lambda: pixel(m, badge + 2, 768 - 30 + 8) == D_FACE))
    m.click(hx + 372 - 184 + 40, hy + 397 - 38 + 14)
    check("notify: Clear", text_shown(m, sans, hx + 18, hy + 18, "No notifications yet.", (0x80, 0x80, 0x80)))
    m.click(hx + 372 - 92 + 40, hy + 397 - 38 + 14)
    check("notify: Close", soon(lambda: pixel(m, hx + 18, hy + 18) != (0x80, 0x80, 0x80)
                                and pixel(m, hx + 20, hy + 30) != D_WHITE))
    leave_desk(m, start)
    m.command("rm /screenshots/screen1.bmp")


CLOCK = (644, 83)                       # the Clock's inside (step 160)
CLOCK_LIT = (0x30, 0xe0, 0x60)          # a segment, lit
SEGMENT_AT = [(16, 2), (29, 16), (29, 43), (16, 56), (2, 43), (2, 16), (16, 29)]
DIGITS = [0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f]


def clock_time(m):
    """The Clock's time, read back from its segments: seconds after
    midnight, or None if a digit isn't one."""
    width, _, rgb = m.screenshot()
    def digit(x):
        lit = 0
        for bit, (sx, sy) in enumerate(SEGMENT_AT):
            at = ((CLOCK[1] + 20 + sy) * width + CLOCK[0] + x + sx) * 3
            if tuple(rgb[at:at + 3]) == CLOCK_LIT:
                lit |= 1 << bit
        return DIGITS.index(lit) if lit in DIGITS else None
    d = [digit(x) for x in (30, 64, 120, 154, 210, 244)]
    if None in d:
        return None
    return (d[0] * 10 + d[1]) * 3600 + (d[2] * 10 + d[3]) * 60 + d[4] * 10 + d[5]


def test_clock(m):
    """The Clock (step 160): its digits show the time (UTC); an alarm
    typed, Enter: in the list and in /alarms.txt; its x takes it away; the
    timer: +10 s, counting down, then at 0 a notification. And since step
    167, the time here: in Mumbai (UTC+05:30), the Clock and the taskbar
    say so."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m.command("zone +05:30")
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Clock")
    def near_now():
        t = clock_time(m)
        now = (int(time.time()) + 19800) % 86400
        return t is not None and min((t - now) % 86400, (now - t) % 86400) <= 3
    check("clock: its digits, the time here (UTC+05:30, step 167)", soon(near_now))
    day = time.strftime("%a %Y-%m-%d", time.gmtime(time.time() + 19800))
    _, day_w = font_pixels(sans, 0, 0, day)
    check("...its zone after the date", text_shown(m, sans, CLOCK[0] + 16 + day_w + 6,
                                                   CLOCK[1] + 104, "UTC+05:30", (0x80, 0x80, 0x80)))
    check("...and the taskbar's clock", any(clock_shown(m, sans, time.time() + 19800 - back)
                                            for back in (0, 60)))
    cx, cy = CLOCK
    def alarm_row(i, text):
        return text_shown(m, sans, cx + 24, cy + 150 + 26 + i * 20 + 3, text, D_BLACK)
    check("clock: no alarms yet", text_shown(m, sans, cx + 24, cy + 179, "(none)", (0x80, 0x80, 0x80)))
    m.type_text("0730")                 # (07, then the ":" comes itself.)
    m.press("ret")
    m.type_text("2105")
    m.press("ret")
    check("clock: two alarms typed, in the list",
          alarm_row(0, "07:30") and alarm_row(1, "21:05"))
    m.click(cx + 320 - 32, cy + 150 + 26 + 10)
    check("clock: an alarm's x takes it away", alarm_row(0, "21:05"))
    m.click(cx + 164 + 32, cy + 300 - 34 + 12)
    check("clock: the timer, +10 s", text_shown(m, bold, cx + 16, cy + 300 - 28, "Timer 0:1", D_BLACK))
    check("clock: counting down",
          until(lambda: text_shown(m, bold, cx + 16, cy + 300 - 28, "Timer 0:0", D_BLACK), 10))
    check("clock: at 0, a notification",
          until(lambda: toast_shows(m, sans, bold, 0, "Clock", "Time's up: the timer is done"), 15))
    leave_desk(m, start)
    check("clock: the alarms kept in /alarms.txt",
          (m.command("cat /alarms.txt") or "").strip() == "21:05")
    m.command("rm /alarms.txt")
    m.command("zone utc")


AGENDA_AT = (604, 63)                   # the Calendar's inside (step 178)


def test_calendar(m):
    """The Calendar (step 178): an event in /events.txt at this minute,
    and desk says so, from "Calendar". The window: this month, today
    framed, its dot, its event; > and <; the 1st picked, two events
    typed, in order; one's x; /events.txt, sorted."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    if time.gmtime().tm_sec > 40:       # (Not a minute about to end.)
        time.sleep(62 - time.gmtime().tm_sec)
    now = time.gmtime()
    stamp = time.strftime("%Y-%m-%d %H:%M", now)
    m.command(f"echo {stamp} Tea > /events.txt")
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    check("calendar: an event at this minute: desk's notification",
          until(lambda: toast_shows(m, sans, bold, 0, "Calendar", stamp[11:] + " Tea"), 10))
    open_program(m, "Calendar")
    x0, y0 = AGENDA_AT

    def title(year, month):
        text = f"{calendar.month_name[month]} {year}"
        w = font_pixels(bold, 0, 0, text)[1]
        return text_shown(m, bold, x0 + (332 - w) // 2, y0 + 15, text, D_BLACK)

    def cell(day):
        k = datetime.date(now.tm_year, now.tm_mon, 1).weekday() + day - 1
        return x0 + 12 + k % 7 * 44, y0 + 66 + k // 7 * 30

    def row(i, text, font=None):
        return text_shown(m, font or bold, x0 + 24, y0 + 314 + i * 20 + 3, text, D_BLACK)

    check("calendar: this month", soon(lambda: title(now.tm_year, now.tm_mon)))
    cx, cy = cell(now.tm_mday)
    check("...today framed", pixel(m, cx + 1, cy + 10) == (0x20, 0x60, 0xc0))
    check("...with a dot: an event", pixel(m, cx + 21, cy + 24) == (0xc0, 0, 0))
    check("...and under the grid, today's", row(0, stamp[11:]))
    after = (now.tm_year + now.tm_mon // 12, now.tm_mon % 12 + 1)
    before = (now.tm_year - (now.tm_mon == 1), (now.tm_mon - 2) % 12 + 1)
    m.click(x0 + 332 - 12 - 16, y0 + 22)
    check("calendar: >, the month after", title(*after))
    m.click(x0 + 12 + 16, y0 + 22)
    m.click(x0 + 12 + 16, y0 + 22)
    check("calendar: <, <, the month before", title(*before))
    m.click(x0 + 332 - 12 - 16, y0 + 22)
    day = 1 if now.tm_mday != 1 else 2
    px, py = cell(day)
    m.click(px + 22, py + 15)
    picked = datetime.date(now.tm_year, now.tm_mon, day).strftime("%a %Y-%m-%d")
    check("calendar: a day picked: its date, nothing on it",
          text_shown(m, bold, x0 + 16, y0 + 258 + 3, picked, D_BLACK)
          and text_shown(m, sans, x0 + 24, y0 + 317, "(nothing)", (0x80, 0x80, 0x80)))
    m.type_text("1800Late")             # (The ":" and the space come
    m.press("ret")                      # themselves.)
    m.type_text("0930Dentist")
    m.press("ret")
    check("calendar: two events typed, in order",
          row(0, "09:30") and row(1, "18:00")
          and text_shown(m, sans, x0 + 24 + font_pixels(bold, 0, 0, "09:30")[1] + 8, y0 + 317, "Dentist", D_BLACK))
    check("...and the day's dot", pixel(m, px + 21, py + 24) == (0xc0, 0, 0))
    m.click(x0 + 332 - 30, y0 + 314 + 20 + 10)
    check("calendar: an event's x takes it away", soon(lambda: not row(1, "18:00")))
    leave_desk(m, start)
    first = f"{now.tm_year}-{now.tm_mon:02}-{day:02} 09:30 Dentist"
    check("calendar: kept in /events.txt, sorted",
          (m.command("cat /events.txt") or "").splitlines()[:2] == sorted([first, f"{stamp} Tea"]))
    m.command("rm /events.txt")


def test_themes(m):
    """Themes (step 180): Settings, Theme: Forest, the front window's
    title green, the start button's mark gold, kept in /desk.txt; three
    more times, back to Classic, which /desk.txt doesn't need to say."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m.command("rm /desk.txt")
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Clock")
    title = (CLOCK[0] - 1, CLOCK[1] - 19)   # (Its title's left end.)
    check("themes: Classic, the title dark blue", soon(lambda: pixel(m, *title) == (0, 0, 0x80)))
    m.click(30, 752)
    slide(m, (100, 650), (250, 650), (250, THEME_Y), (330, THEME_Y))
    check("themes: Settings' first item, Theme: Classic",
          text_shown(m, sans, 222, THEME_Y - 6, "Theme: Classic", D_WHITE))
    m.click(330, THEME_Y)
    check("themes: Forest, the title dark green",
          soon(lambda: pixel(m, *title) == (0x0c, 0x4a, 0x1c)))
    check("...and the start button's mark gold", pixel(m, 9, 768 - 30 + 10) == (0xd8, 0xa0, 0x20))
    leave_desk(m, start)
    out = m.command("cat /desk.txt") or ""
    check("themes: kept in /desk.txt", "theme forest\n" in out, out)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Clock")
    check("themes: read again", soon(lambda: pixel(m, *title) == (0x0c, 0x4a, 0x1c)))
    settings_item(m, THEME_Y)
    check("themes: Plum", soon(lambda: pixel(m, *title) == (0x4a, 0x10, 0x50)))
    settings_item(m, THEME_Y)
    check("themes: Slate", soon(lambda: pixel(m, *title) == (0x30, 0x38, 0x40)))
    settings_item(m, THEME_Y)
    check("themes: Classic again", soon(lambda: pixel(m, *title) == (0, 0, 0x80)))
    leave_desk(m, start)
    out = m.command("cat /desk.txt") or ""
    check("themes: Classic isn't written down", "theme" not in out, out)
    m.command("rm /desk.txt")


def pager_lit(m, k):
    """The taskbar's pager (step 179): desktop k's number, white: shown."""
    return soon(lambda: pixel(m, 1024 - 104 - (4 - k) * 20 + 3, 768 - 30 + 8) == D_WHITE)


def test_desktops(m):
    """Several desktops (step 179): the Clock on the first; Ctrl-Alt-Right,
    the second, without it or its taskbar button; the Calendar there;
    Ctrl-Alt-Left, back; Ctrl-Alt-Shift-Right, the Clock taken along; the
    pager's 4th, empty; Alt-Tab to a window on the second: there."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Clock")

    def clock_title():
        return shown_now(m, bold, CLOCK[0] + 3, CLOCK[1] - 17, "Clock", D_WHITE)

    def calendar_title():
        return shown_now(m, bold, AGENDA_AT[0] + 3, AGENDA_AT[1] - 17, "Calendar", D_WHITE)

    check("desktops: the Clock, on the first", soon(clock_title) and pager_lit(m, 0))
    m.press("ctrl", "alt", "right")
    check("desktops: Ctrl-Alt-Right, the second: no Clock, nor its taskbar button",
          pager_lit(m, 1) and soon(lambda: not clock_title()
                                   and not shown_now(m, bold, 74, 768 - 30 + 9, "Clock", D_BLACK)))
    open_program(m, "Calendar")
    check("desktops: the Calendar, on the second", soon(calendar_title))
    m.press("ctrl", "alt", "left")
    check("desktops: Ctrl-Alt-Left, the first again: the Clock, not the Calendar",
          pager_lit(m, 0) and soon(lambda: clock_title() and not calendar_title()))
    m.press("ctrl", "alt", "shift", "right")
    check("desktops: Ctrl-Alt-Shift-Right, the Clock taken along, in front",
          pager_lit(m, 1) and soon(clock_title))
    m.press("ctrl", "alt", "left")
    check("...the first: empty now", pager_lit(m, 0) and soon(lambda: not clock_title()))
    m.click(1024 - 104 - 20 + 9, 768 - 15)  # The pager's 4.
    check("desktops: the pager's 4: empty too", pager_lit(m, 3))
    m.key("alt")
    m.press("tab")
    m.key("alt", down=False)
    check("desktops: Alt-Tab, to a window on the second: there",
          pager_lit(m, 1) and soon(lambda: calendar_title() or clock_title()))
    leave_desk(m, start)


def settings_item(m, y):
    """Start, Settings, and the item whose middle is at y."""
    m.click(30, 752)
    slide(m, (100, 650), (250, 650), (250, y))
    m.click(250, y)


NIGHT_Y, KEEP_Y, START_THESE_Y, EDIT_SETTINGS_Y = 554, 628, 650, 672    # (Settings' items)
NO_PICTURE_Y = 598                      # (step 147: Night, 22 higher)
BIG_TEXT_Y = 702                                                        # (step 131)
SOUNDS_Y = 724                          # (step 144: the menu, 22 higher)
THEME_Y = NIGHT_Y - 44                  # (step 180: first, the menu grows up)
D_NIGHT = (0x20, 0x28, 0x48)


def test_settings(m):
    """desk's settings, kept (step 115): in /desk.txt, written when one
    changes, read when desk starts: the desktop's colour, where programs'
    windows were, the programs it starts with."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    settings_item(m, NIGHT_Y)
    check("settings: a night desktop", wait_pixel(m, 5, 5, D_NIGHT))
    settings_item(m, KEEP_Y)            # Keep window places.
    open_program(m, "Calculator")
    m.drag([(700, 310), (550, 260), (400, 210)])    # Its title: up, left.
    check("settings: the Calculator, moved",
          soon(lambda: text_shown(m, bold, 307, 206, "Calculator", D_WHITE)))
    settings_item(m, START_THESE_Y)     # Processes and the Calculator.
    settings_item(m, EDIT_SETTINGS_Y)   # The file, in the Editor.
    check("settings: Edit settings, the file in the Editor",
          soon(lambda: text_shown(m, bold, 127, 86, "/desk.txt - Editor", D_WHITE)
               and editor_line(m, sans, 1, "desktop night")))
    leave_desk(m, start)
    out = m.command("cat /desk.txt") or ""
    check("settings: in /desk.txt",
          "desktop night\n" in out and "places on\n" in out
          and "place calculator 300 200 252 223\n" in out
          and "start processes\nstart calculator\n" in out, out)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    check("settings: read again: the desktop's colour",
          until(lambda: pixel(m, 5, 5) == D_NIGHT, 10))
    check("settings: the programs it starts with, the Calculator where it was",
          soon(lambda: text_shown(m, bold, 307, 206, "Calculator", D_WHITE)))
    settings_item(m, KEEP_Y)            # Forget window places.
    leave_desk(m, start)
    out = m.command("cat /desk.txt") or ""
    check("settings: forgotten", "places off\n" in out and "place " not in out, out)
    m.command("rm /desk.txt")
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    shown = until(lambda: pixel(m, 5, 5) == D_DESKTOP, 10)
    time.sleep(1.5)
    check("settings: no file: as before, no Calculator",
          shown and pixel(m, 305, 205) != D_ACTIVE)    # (No title bar there.)
    leave_desk(m, start)


D_MINE = (0, 0, 0x80)                   # talk's: your own lines



ICONS_X = 1024 - 76 - 8                 # the desktop's icons: a column on its
D_ICON_FOLDER = (0xf0, 0xd0, 0x50)      # right (step 129), 76 x 64 each


def icon_place(k):
    return ICONS_X, 8 + 64 * k


def icon_label(m, sans, x, y, label, color=D_WHITE):
    """An icon's name, under its picture, in its place at (x, y)."""
    _, w = font_pixels(sans, 0, 0, label)
    return text_shown(m, sans, x + (76 - w) // 2, y + 40, label, color)


def test_desktop_icons(m):
    """Icons on the desktop (step 129): programs' pictures and names; a
    click chooses one, a double click starts its program; one dragged
    elsewhere stays there, in /desk.txt."""
    sans = read_hob_font(SANS)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    x, y0 = icon_place(0)
    check("desktop icons: Files, Terminal... Calculator, on the right, twice the menus' size",
          soon(lambda: icon_label(m, sans, x, y0, "Files")
               and icon_label(m, sans, *icon_place(1), "Terminal")
               and icon_label(m, sans, *icon_place(6), "Calculator")
               and pixel(m, x + 22 + 10, y0 + 4 + 16) == D_ICON_FOLDER
               and pixel(m, x + 22 + 4, y0 + 4 + 10) == D_ICON_FOLDER
               and pixel(m, x + 22 + 3, y0 + 4 + 10) != D_ICON_FOLDER))
    _, y1 = icon_place(1)
    _, w = font_pixels(sans, 0, 0, "Terminal")
    m.click(x + 38, y1 + 16)
    check("desktop icons: a click: chosen, its name lit",
          soon(lambda: icon_label(m, sans, x, y1, "Terminal")
               and pixel(m, x + (76 - w) // 2 - 1, y1 + 40) == D_ACTIVE))
    m.click(x + 38, y1 + 16)
    m.click(x + 38, y1 + 16)
    check("desktop icons: a double click: its program, the Terminal",
          term_shows(m, ["sh>"]))
    m.type_text("exit")
    m.press("ret")
    wait_pixel(m, 300, 400, D_DESKTOP)
    _, y4 = icon_place(4)
    m.drag([(x + 38, y4 + 16), (800, 400), (600, 450), (500, 496)])
    check("desktop icons: Pictures, dragged elsewhere",
          soon(lambda: icon_label(m, sans, 462, 480, "Pictures")
               and pixel(m, x + 38, y4 + 16) == D_DESKTOP))
    leave_desk(m, start)
    out = m.command("cat /desk.txt") or ""
    check("desktop icons: its place, in /desk.txt", "icon pictures 462 480\n" in out, out)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    check("desktop icons: desk again: Pictures where it was put",
          until(lambda: icon_label(m, sans, 462, 480, "Pictures"), 10))
    leave_desk(m, start)
    m.command("rm /desk.txt")


DROP_FILES = (180, 510)                 # Files, moved under the Editor
DROP_ROW = (212, 610)                   # there: its first row's name


def carry(m, points, pause=0.2):
    """A drag a program sees (step 130): desk reads the pointer once a
    frame, and the program must ask desk to carry before the button is let
    go: a pause at each point."""
    m.move(*points[0])
    time.sleep(pause)
    m.button(True)
    for x, y in points[1:]:
        time.sleep(pause)
        m.move(x, y)
    time.sleep(pause)
    m.button(False)
    time.sleep(pause)


def drop_row(k):
    """Where to take Files' row k from, moved to DROP_FILES."""
    return DROP_ROW[0] + 40, DROP_ROW[1] + 7 + 20 * k


def test_drag_and_drop(m):
    """Files dragged out of Files (step 130): desk carries the path, the
    pointer with a page; dropped on the Editor, the file opens (a changed
    text isn't lost: a new Editor opens it); on the Editor's desktop icon,
    an Editor starts with it; on a Terminal, the path is typed; on Files in
    another folder, it's copied there."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m.command("mkdir /drop")
    m.command("write /drop/a.txt dropped text")
    m.command("write /drop/b.txt second")
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Files")
    text_shown(m, bold, 187, 76, "Files - /", D_WHITE)
    m.drag([(400, 76), (400, 300), (400, 76 + DROP_FILES[1] - 70)])
    m.press("home")                     # /drop: the first folder (they
    m.press("ret")                      # come first; "work" is after it).
    check("drag: Files, in /drop, under where the Editor opens",
          soon(lambda: text_shown(m, sans, *DROP_ROW, "a.txt", D_BLACK)
               and text_shown(m, sans, DROP_ROW[0], DROP_ROW[1] + 20, "b.txt", D_BLACK)))
    open_program(m, "Editor")
    until(lambda: text_shown(m, bold, 127, 86, "Untitled - Editor", D_WHITE), 10)

    x, y = drop_row(0)                  # a.txt, carried: the pointer
    m.move(x, y)                        # with a page...
    time.sleep(0.2)
    m.button(True)
    for p in [(x + 20, y), (800, 650)]:
        time.sleep(0.2)
        m.move(*p)
    time.sleep(0.3)
    check("drag: a row dragged out: the pointer carries a page",
          soon(lambda: pixel(m, 800 + 15, 650 + 16) == D_WHITE
               and pixel(m, 800 + 12, 650 + 16) == D_BLACK))
    for p in [(500, 400), (300, 200)]:
        m.move(*p)
        time.sleep(0.2)
    m.button(False)                     # ...let go on the Editor: opened.
    check("drag: dropped on the Editor, the file opens",
          soon(lambda: editor_line(m, sans, 0, "dropped text")
               and editor_status(m, sans, "Opened /drop/a.txt", None)
               and pixel(m, 815, 666) == D_DESKTOP))

    m.type_text("more ")                # Changed: not lost.
    carry(m, [drop_row(1), (drop_row(1)[0] + 30, 600), (600, 400), (300, 200)])
    check("drag: on a changed text: a new Editor opens it",
          until(lambda: text_shown(m, bold, 127, 86, "/drop/b.txt - Editor", D_WHITE)
                and editor_line(m, sans, 0, "second"), 10))

    _, iy = icon_place(2)               # The Editor's desktop icon.
    carry(m, [drop_row(0), (drop_row(0)[0] + 30, 600), (800, 300), (ICONS_X + 38, iy + 16)])
    check("drag: on the Editor's desktop icon: an Editor starts with it",
          until(lambda: text_shown(m, bold, 127, 86, "/drop/a.txt - Editor", D_WHITE)
                and editor_line(m, sans, 0, "dropped text"), 10))

    open_program(m, "Terminal")
    term_shows(m, ["sh>"])
    m.type_text("cat ")
    carry(m, [drop_row(0), (drop_row(0)[0] + 30, 600), (500, 400), (300, 200)])
    check("drag: on a Terminal: its path typed, then a space",
          soon(lambda: term_text(m)[:1] == ["sh> cat /drop/a.txt"]),
          "\n".join(term_text(m)))
    m.press("ret")
    check("drag: and run", term_shows(m, ["sh> cat /drop/a.txt", "dropped text", "sh>"]))

    open_program(m, "Files")            # Another, in /: a.txt copied
    text_shown(m, bold, 187, 76, "Files - /", D_WHITE)      # here.
    carry(m, [drop_row(0), (drop_row(0)[0] + 30, 450), (400, 300)])
    check("drag: on Files, in another folder: copied there",
          soon(lambda: files_status(m, sans, "Copied a.txt here")))
    leave_desk(m, start)
    out = m.command("cat /a.txt") or ""
    check("drag: the copy, the same text", "dropped text" in out, out)
    m.command("rm /a.txt /drop/a.txt /drop/b.txt")
    m.command("rm /drop")


SEVERAL_DX, SEVERAL_DY = 380, 260       # Files, moved right and down


def several_row(m, sans, k, text, color=D_BLACK):
    """Files' row k, moved: this name."""
    return text_shown(m, sans, FILES_ROW[0] + SEVERAL_DX, FILES_ROW[1] + SEVERAL_DY + 20 * k,
                      text, color)


def several_status(m, sans, text):
    return text_shown(m, sans, FILES_STATUS[0] + SEVERAL_DX, FILES_STATUS[1] + SEVERAL_DY,
                      text, D_BLACK)


def several_click(m, k, key=None):
    """A click on Files' row k, moved; with Ctrl or Shift held."""
    if key:
        m.key(key)
        time.sleep(0.1)
    m.click(FILES_ROW[0] + SEVERAL_DX + 40, FILES_ROW[1] + SEVERAL_DY + 7 + 20 * k)
    if key:
        time.sleep(0.1)
        m.key(key, False)
    time.sleep(0.2)


def test_several_files(m):
    """Several files chosen (step 139): Shift and a click, all those in
    between; Ctrl and a click, one more or one less; Copy and Paste do all
    of them, and Delete, after Ctrl-A; a drag carries their paths, a line
    each: on a Terminal, each typed."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m.command("mkdir /many")
    m.command("mkdir /many/out")
    m.command("write /many/a.txt one")
    m.command("write /many/b.txt two")
    m.command("write /many/c.txt three")
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Files")
    text_shown(m, bold, 187, 76, "Files - /", D_WHITE)
    m.drag([(400, 76), (400, 300), (400 + SEVERAL_DX, 76 + SEVERAL_DY)])
    m.type_text("m")                    # /many: the first row with an m
    m.press("ret")                      # (folders come first).
    check("several: Files, in /many",
          soon(lambda: text_shown(m, bold, 187 + SEVERAL_DX, 76 + SEVERAL_DY,
                                  "Files - /many", D_WHITE)
               and several_row(m, sans, 0, "out") and several_row(m, sans, 3, "c.txt")))
    several_click(m, 1)                 # a.txt, then Shift: to c.txt.
    several_click(m, 3, "shift")
    check("several: Shift and a click: the three, and their bytes",
          soon(lambda: several_status(m, sans, "3 chosen, 14 bytes")
               and all(several_row(m, sans, k, n, D_WHITE)
                       for k, n in ((1, "a.txt"), (2, "b.txt"), (3, "c.txt")))))
    several_click(m, 2, "ctrl")         # Ctrl: b.txt, not any more.
    check("several: Ctrl and a click: one less",
          soon(lambda: several_status(m, sans, "2 chosen, 10 bytes")
               and several_row(m, sans, 2, "b.txt", D_BLACK)
               and several_row(m, sans, 3, "c.txt", D_WHITE)))
    m.press("ctrl", "c")
    check("several: Copy, both", soon(lambda: several_status(m, sans, "Copied 2 items")))
    several_click(m, 0)                 # Into out: a double click.
    m.click(FILES_ROW[0] + SEVERAL_DX + 40, FILES_ROW[1] + SEVERAL_DY + 7)
    soon(lambda: text_shown(m, bold, 187 + SEVERAL_DX, 76 + SEVERAL_DY,
                            "Files - /many/out", D_WHITE))
    m.press("ctrl", "v")
    check("several: Paste, in another folder: both copied, both chosen",
          soon(lambda: several_status(m, sans, "Pasted 2 items")
               and several_row(m, sans, 0, "a.txt", D_WHITE)
               and several_row(m, sans, 1, "c.txt", D_WHITE)))
    m.press("ctrl", "a")
    m.press("shift", "delete")          # (For good: step 140.)
    time.sleep(1)
    m.press("ret")
    check("several: Ctrl-A, Shift-Delete: both deleted",
          soon(lambda: several_status(m, sans, "Deleted 2 items")))
    m.press("backspace")                # Back to /many: out chosen.
    soon(lambda: several_row(m, sans, 0, "out", D_WHITE))
    several_click(m, 1)                 # a.txt and b.txt, dragged to a
    several_click(m, 2, "shift")        # Terminal.
    open_program(m, "Terminal")
    term_shows(m, ["sh>"])
    m.click(465, 752)                   # (Files in front again: its
    time.sleep(0.3)                     # taskbar button, the third.)
    x, y = FILES_ROW[0] + SEVERAL_DX + 40, FILES_ROW[1] + SEVERAL_DY + 7 + 20
    carry(m, [(x, y), (x - 30, y), (300, 300), (300, 200)])
    check("several: dragged to a Terminal: both paths typed",
          soon(lambda: term_text(m)[:1] == ["sh> /many/a.txt /many/b.txt"]),
          "\n".join(term_text(m)))
    leave_desk(m, start)
    out = m.command("ls /many/out") or ""
    m.command("rm /many/a.txt /many/b.txt /many/c.txt /many/out")
    m.command("rm /many")
    check("several: and none left in out", "0 files, 0 folders" in out, out)


TRASH_ICON = (ICONS_X, 768 - 30 - 64 - 8)   # the Trash's icon (step 140)
D_TRASH_GREY = (0xc8, 0xc8, 0xc8)       # its bin
TRASH_DX, TRASH_DY = 380, 140           # Files, moved: not over it


def trash_shows(m, full):
    """The Trash's icon: its bin; papers in it, or its lid on."""
    x, y = TRASH_ICON
    paper = pixel(m, x + 22 + 12, y + 4 + 4)
    return (pixel(m, x + 22 + 10, y + 4 + 20) == D_TRASH_GREY
            and paper == (D_WHITE if full else D_BLACK))


def trash_row(m, sans, k, text, color=D_BLACK):
    return text_shown(m, sans, FILES_ROW[0] + TRASH_DX, FILES_ROW[1] + TRASH_DY + 20 * k,
                      text, color)


def test_trash(m):
    """The Trash (step 140): an icon on the desktop, at the bottom; Delete
    in Files moves what's chosen into /trash, and a file dragged onto the
    icon goes there too; the icon shows papers then. A double click: Files,
    in /trash; Empty Trash deletes all of it, for good."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m.command("mkdir /junk")
    m.command("write /junk/a.txt one")
    m.command("write /junk/b.txt two")
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    x, y = TRASH_ICON
    check("trash: its icon, at the bottom on the right, empty",
          soon(lambda: icon_label(m, sans, x, y, "Trash") and trash_shows(m, False)))
    open_program(m, "Files")
    text_shown(m, bold, 187, 76, "Files - /", D_WHITE)
    m.drag([(400, 76), (400, 300), (400 + TRASH_DX, 76 + TRASH_DY)])
    m.type_text("j")                    # /junk
    m.press("ret")
    check("trash: Files, in /junk",
          soon(lambda: text_shown(m, bold, 187 + TRASH_DX, 76 + TRASH_DY,
                                  "Files - /junk", D_WHITE)
               and trash_row(m, sans, 1, "b.txt")))
    rx, ry = FILES_ROW[0] + TRASH_DX + 40, FILES_ROW[1] + TRASH_DY + 7
    m.click(rx, ry)
    m.press("delete")
    check("trash: Delete: to the Trash, no dialog",
          soon(lambda: text_shown(m, sans, FILES_STATUS[0] + TRASH_DX,
                                  FILES_STATUS[1] + TRASH_DY,
                                  "Moved a.txt to the Trash", D_BLACK)
               and trash_row(m, sans, 0, "b.txt", D_WHITE)))
    check("trash: its icon, full", soon(lambda: trash_shows(m, True)))
    carry(m, [(rx, ry), (rx - 30, ry), (800, 600), (x + 38, y + 16)])
    check("trash: b.txt, dragged onto it: gone from /junk",
          soon(lambda: pixel(m, rx - 30, ry) == D_WHITE    # (No row chosen,
               and not trash_row(m, sans, 0, "b.txt")))         # none there.)
    m.click(x + 38, y + 16)             # A double click: Files, in it.
    m.click(x + 38, y + 16)
    check("trash: a double click: Files, in /trash, both there",
          until(lambda: text_shown(m, bold, 187, 76, "Files - /trash", D_WHITE)
                and files_row(m, sans, 0, "a.txt") and files_row(m, sans, 1, "b.txt"), 8))
    m.click(200, 103)                   # File, Empty Trash.
    m.click(240, 252)
    time.sleep(1)
    m.press("ret")
    check("trash: Empty Trash: asked, done",
          soon(lambda: files_status(m, sans, "Emptied the Trash: 2 deleted")))
    check("trash: its icon, empty again", soon(lambda: trash_shows(m, False)))
    leave_desk(m, start)
    out = m.command("ls /junk") or ""
    m.command("rm /junk")
    m.command("rm /trash")
    check("trash: nothing left in /junk", "0 files, 0 folders" in out, out)


def shown_now(m, font, x, y, text, color):
    """text_shown, but only now: one screenshot."""
    pixels, _ = font_pixels(font, x, y, text)
    width, _, rgb = m.screenshot()
    return all(tuple(rgb[(py * width + px) * 3:(py * width + px) * 3 + 3]) == color
               for px, py in pixels)


def test_right_click(m):
    """Right-click menus (step 145): the desktop's (Files from it), a
    window's on its title (Minimize) and on its taskbar button (Restore),
    Files' own on a row (Delete), the Trash icon's (Empty Trash: Files
    asks)."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m.command("rm /desk.txt")           # (Welcome, Processes, then Files:
    m.command("mkdir /junk")            # its taskbar button the third.)
    m.command("write /junk/a.txt one")
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    time.sleep(1.5)
    m.click(200, 560, "right")          # The desktop: Terminal, Files...
    check("right click: the desktop's menu", wait_pixel(m, 350, 650, D_FACE))
    m.click(250, 596)                   # Files.
    check("right click: Files, from the desktop's menu",
          until(lambda: text_shown(m, bold, 187, 76, "Files - /", D_WHITE), 8))
    m.click(400, 78, "right")           # Its title: Minimize, Maximize...
    time.sleep(0.3)
    m.click(440, 92)                    # Minimize.
    check("right click: the title's menu, Minimize",
          soon(lambda: not shown_now(m, bold, 187, 76, "Files - /", D_WHITE)))
    m.click(466, 752, "right")          # Its taskbar button: Restore...
    time.sleep(0.3)
    m.click(510, 686)                   # Restore.
    check("right click: the taskbar button's menu, Restore",
          text_shown(m, bold, 187, 76, "Files - /", D_WHITE))
    m.drag([(400, 76), (400, 300), (400 + TRASH_DX, 76 + TRASH_DY)])
    m.type_text("j")                    # /junk
    m.press("ret")
    until(lambda: trash_row(m, sans, 0, "a.txt"), 5)
    rx, ry = FILES_ROW[0] + TRASH_DX + 40, FILES_ROW[1] + TRASH_DY + 7
    m.click(rx, ry, "right")            # A row: chosen; Files' own menu.
    check("right click: a row, chosen", trash_row(m, sans, 0, "a.txt", D_WHITE))
    m.click(rx + 40, ry + 140)          # Delete.
    check("right click: Files' menu, Delete",
          soon(lambda: text_shown(m, sans, FILES_STATUS[0] + TRASH_DX,
                                  FILES_STATUS[1] + TRASH_DY,
                                  "Moved a.txt to the Trash", D_BLACK)))
    x, y = TRASH_ICON
    m.click(x + 38, y + 16, "right")    # The Trash: Open, Empty Trash.
    time.sleep(0.3)
    m.click(900, 668)                   # Empty Trash: Files, asking.
    check("right click: the Trash's menu, Empty Trash: Files in it",
          until(lambda: text_shown(m, bold, 237, 136, "Empty Trash", D_WHITE), 8))
    time.sleep(1)
    m.press("ret")
    check("right click: ... and it asked first",
          soon(lambda: files_status(m, sans, "Emptied the Trash: 1 deleted")))
    leave_desk(m, start)
    m.command("rm /junk")
    m.command("rm /trash")


def test_keys(m):
    """desk by the keyboard (step 146): Alt-Tab, its list, the window
    chosen in front when Alt is let go; Alt-F4 closes the front one; the
    logo key opens the start menu, the arrows and Enter choose in it; F10
    opens the front window's menu bar, Right its next menu. And since
    step 168, every key: the keypad, at the shell and in the Calculator;
    the Calculator key, and Home, past 127."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m.command("rm /desk.txt")
    start = len(m.out)
    m.type_text("echo ")                # The keypad at the shell: its digits,
    for k in ["kp_4", "kp_2", "kp_subtract", "kp_1", "kp_decimal", "kp_5",
              "kp_divide", "kp_add", "kp_multiply", "kp_enter"]:   # . - / + *,
        m.press(k)                                                  # Enter.
    out = m.wait_prompt(start) or b""
    check("keys: the keypad at the shell (step 168), Enter too",
          out.count(b"42-1.5/+*") >= 2, out)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Calculator")
    open_program(m, "Editor")           # (In front: it hides the Calculator's
    check("keys: the Editor, in front",  # title.)
          until(lambda: text_shown(m, bold, 127, 86, "Untitled - Editor", D_WHITE), 10)
          and not shown_now(m, bold, 607, 306, "Calculator", D_WHITE))
    top = (768 - 30 - (12 + 4 * 24)) // 2   # (The list's box: 4 windows.)
    m.key("alt")
    m.press("tab")                      # The list: the Editor, the
    time.sleep(0.3)                     # Calculator (chosen), ...
    check("keys: Alt-Tab, a list, the Calculator chosen",
          wait_pixel(m, 512 - 180 + 4, top + 3, D_FACE)
          and text_shown(m, sans, 512 - 180 + 36, top + 6 + 24 + 6, "Calculator", D_WHITE))
    m.key("alt", False)
    check("keys: Alt let go: the Calculator in front",
          text_shown(m, bold, 607, 306, "Calculator", D_WHITE))
    m.press("alt", "f4")
    check("keys: Alt-F4: the Calculator closed, the Editor in front",
          soon(lambda: not shown_now(m, bold, 607, 306, "Calculator", D_WHITE))
          and text_shown(m, bold, 127, 86, "Untitled - Editor", D_WHITE))
    m.press("meta_l")                   # Start: Programs lit; Settings,
    time.sleep(0.3)                     # About, Enter.
    m.press("down")
    m.press("down")
    m.press("ret")
    check("keys: the logo key, the arrows, Enter: About",
          text_shown(m, bold, 307, 226, "About hobby_os", D_WHITE))
    m.press("alt", "f4")                # (desk's own window.)
    text_shown(m, bold, 127, 86, "Untitled - Editor", D_WHITE)
    m.type_text("abc")
    m.press("f10")                      # File; Right: Edit, Undo lit;
    time.sleep(0.3)                     # Cut, Copy, Paste, Select All.
    m.press("right")
    for _ in range(4):
        m.press("down")
    m.press("ret")
    m.type_text("x")
    check("keys: F10, Edit, Select All: what's typed replaces it",
          soon(lambda: editor_line(m, sans, 0, "x") and not editor_line(m, sans, 0, "xbc")))
    m.press("calculator")               # Keys past 127 (step 168).
    check("keys: the Calculator key (140): the Calculator",
          until(lambda: text_shown(m, bold, 607, 306, "Calculator", D_WHITE), 10))
    for k in ["kp_7", "kp_multiply", "kp_6", "kp_enter"]:
        m.press(k)
    check("keys: the keypad in the Calculator: 7 * 6, Enter", soon(lambda: calc_shows(m, sans, "42")))
    m.press("alt", "f4")
    m.press("ac_home")
    check("keys: Home (172): the Page Viewer",
          until(lambda: any(text_shown(m, bold, 147, 66, t + " - Page Viewer", D_WHITE)
                            for t in ["http://127.0.0.1/", "hobby_os"]), 10))   # (served, or not)
    m.press("alt", "f4")
    leave_desk(m, start)


def test_wallpaper(m):
    """A picture as the desktop's (step 147): read from /desk.txt's
    wallpaper line; Settings, No picture; Pictures' right-click menu, Set
    as Wallpaper, and it's kept."""
    m.command("rm /desk.txt")
    m.command("write /desk.txt wallpaper /a1.bmp")     # (Its 4 quadrants:
    start = len(m.out)                  # red at the top left, white at the
    m.type_text("desk")                 # bottom right.)
    m.press("ret")
    red, white = QUADRANTS[0], QUADRANTS[3]
    check("wallpaper: /desk.txt's, all over the desktop",
          until(lambda: pixel(m, 5, 5) == red and pixel(m, 700, 700) == white, 10))
    settings_item(m, NO_PICTURE_Y)
    check("wallpaper: No picture: the colour again", wait_pixel(m, 5, 5, D_DESKTOP))
    open_program(m, "Pictures")         # The first one in / : a1.bmp.
    time.sleep(2)
    m.click(300, 150, "right")          # Its menu: Set as Wallpaper.
    time.sleep(0.3)
    m.click(340, 164)
    check("wallpaper: Pictures, Set as Wallpaper", wait_pixel(m, 5, 5, red))
    leave_desk(m, start)
    out = m.command("cat /desk.txt") or ""
    check("wallpaper: kept in /desk.txt", "wallpaper /a1.bmp\n" in out, out)
    m.command("rm /desk.txt")


PROC_INSIDE = (504, 143, 352, 273)      # Processes' inside, where it opens


def test_task_manager(m):
    """Processes as a task manager (step 148): hang, clicked, spins: its
    CPU, most of a hart; its row chosen, End Process: desk ends it."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    x, y, w, h = PROC_INSIDE
    m.command("rm /desk.txt")
    start = len(m.out)
    m.type_text("desk hang")            # (Rows: sh, desk, processes, hang.)
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    check("task manager: hang, a row", until(lambda: text_shown(m, sans, x + 50, y + 28 + 48,
                                                              "hang", D_BLACK), 8))
    m.click(440, 500)                   # hang: it spins.
    busy = lambda: any(shown_now(m, sans, x + 228, y + 28 + 48, f"{v}%", D_BLACK)
                       for v in range(50, 101))
    check("task manager: its CPU, most of a hart", until(busy, 8))
    m.click(x + 60, y + 28 + 48 + 6)    # Its row, chosen; End Process.
    check("task manager: its row, chosen",  # (Its state: "hang", under the
          text_shown(m, sans, x + 150, y + 28 + 48, "running", D_WHITE))    # pointer.)
    m.click(x + w - 60, y + h - 34 + 17)
    check("task manager: End Process: desk ended it",       # (Its row:
          until(lambda: text_shown(m, sans, x + 8, y + h - 34 + 10, "Ended hang", D_BLACK), 8)
          and not shown_now(m, sans, x + 50, y + 28 + 48, "hang", D_BLACK)
          and pixel(m, x + 300, y + 28 + 48 + 4) == D_WHITE)    # empty.)
    out = leave_desk(m, start)
    check("task manager: no notice, desk left as usual", "exited" not in out, out)


def test_processes_further(m):
    """Processes, further (step 151): its right-click menu, Lowest
    Priority: hang's NI, 9; a click on NI's title: hang first; End Process
    Tree on the Terminal: it and its sh, gone."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    x, y, w, h = PROC_INSIDE
    row = lambda r: y + 28 + 16 * r     # (Rows: shell, desk, processes,
    m.command("rm /desk.txt")           # hang, then terminal and sh.)
    start = len(m.out)
    m.type_text("desk hang")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    until(lambda: text_shown(m, sans, x + 50, row(3), "hang", D_BLACK), 8)
    m.click(x + 60, row(3) + 6, "right")    # Its menu: Lowest Priority.
    time.sleep(0.3)
    m.click(x + 100, row(3) + 6 + 111)
    check("processes: Lowest Priority: hang's NI is 9",
          until(lambda: text_shown(m, sans, x + 206, row(3), "9", D_WHITE), 5))
    m.click(x + 210, y + 10)            # NI's title: the nicest first.
    check("processes: sorted by NI: hang first",
          until(lambda: text_shown(m, sans, x + 50, row(0), "hang", D_WHITE), 3))
    m.click(x + 210, y + 10)            # Again: as the kernel lists them.
    check("processes: NI again: the kernel's order",
          until(lambda: text_shown(m, sans, x + 50, row(0), "shell (kernel)", D_BLACK), 3))
    open_program(m, "Terminal")         # (Then Processes in front again:
    term_shows(m, ["sh>"])              # its taskbar button. The Terminal
    time.sleep(0.5)                     # first, or it may come after.)
    for k in range(5):                  # (Its button: the 3rd, unless
        if shown_now(m, sans, 74 + 160 * k, 747, "Processes", D_BLACK):  # hang's
            m.click(145 + 160 * k, 752)     # window came before it: on one
            break                           # hart, it can.)
    def row_of(name):                   # (Usually 4 and 5, after hang; but
        for r in range(3, 8):           # a process takes the first free
            if shown_now(m, sans, x + 50, row(r), name, D_BLACK):   # place
                return r                # in the kernel's table, and the
        return None                     # tests before may leave others.)
    check("processes: the Terminal, and its sh",
          until(lambda: row_of("terminal") is not None and row_of("sh") is not None, 8))
    t = row_of("terminal") or 4
    m.click(x + 60, row(t) + 6, "right")    # End Process Tree.
    time.sleep(0.3)
    m.click(x + 100, row(t) + 6 + 37)
    check("processes: End Process Tree: the Terminal and its sh",
          until(lambda: text_shown(m, sans, x + 8, y + h - 34 + 10, "Ended terminal and 1 more",
                                   D_BLACK), 8)
          and row_of("terminal") is None and row_of("sh") is None
          and row_of("hang") is not None)
    out = leave_desk(m, start)
    check("processes: no notice, desk left as usual", "exited" not in out, out)


GRAPH_FILL = (0, 192, 0)                # Processes' graphs (step 152)


def test_cpu_graphs(m):
    """Processes' graphs (step 152): Graphs, a graph for each hart, its
    number on it; hang, spinning: a hart's worth of bars, on the right
    (the last second); List, the table again."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    x, y, w, h = PROC_INSIDE
    harts = int(os.environ.get("HOBBY_SMP") or 1)     # (machine.py: QEMU -smp)
    box_h = (h - 34 - 6 - harts * 6) // harts
    box_top = lambda k: y + 6 + k * (box_h + 6)
    m.command("rm /desk.txt")
    start = len(m.out)
    m.type_text("desk hang")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    until(lambda: text_shown(m, sans, x + 50, y + 28 + 48, "hang", D_BLACK), 8)
    m.click(440, 500)                   # hang: it spins.
    m.click(x + w - 164 + 30, y + h - 34 + 17)     # Graphs.
    check("graphs: one for each hart, its number on it",
          until(lambda: all(text_shown(m, bold, x + 12, box_top(k) + 3, f"Hart {k}:", D_WHITE)
                            for k in range(harts)), 5))
    def bar(k):                         # The last second's bar, its height.
        n = 0
        while n < box_h and pixel(m, x + w - 10, box_top(k) + box_h - 1 - n) == GRAPH_FILL:
            n += 1
        return n / box_h
    full = lambda: sum(bar(k) for k in range(harts)) >= 0.8     # (It can go
    check("graphs: hang spinning: a hart's worth, on the right",   # from hart to
          until(full, 8))                                           # hart.)
    m.click(x + w - 164 + 30, y + h - 34 + 17)     # List.
    check("graphs: List, the table again",
          until(lambda: text_shown(m, sans, x + 50, y + 28 + 48, "hang", D_BLACK), 3))
    m.click(x + 60, y + 28 + 48 + 6)    # hang, ended: it spins, it
    m.click(x + w - 60, y + h - 34 + 17)    # wouldn't see desk leave.
    until(lambda: not shown_now(m, sans, x + 50, y + 28 + 48, "hang", D_BLACK), 5)
    leave_desk(m, start)


def big_line(m, big, row, text):
    """The Editor, with Bigger text: row's text, its lines 19 pixels apart."""
    return text_shown(m, big, 130, 128 + row * 19, text, D_BLACK)


def test_bigger_text(m):
    """Bigger text (step 131): a setting of desk's; programs show their
    text in a 15-pixel font. One that's running changes at once
    (EVENT_TEXT_SIZE); one started later is told when it starts
    (EVENT_HELLO); /desk.txt keeps it."""
    sans, bold, big = read_hob_font(SANS), read_hob_font(SANS_BOLD), read_hob_font(SANS_BIG)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    settings_item(m, BIG_TEXT_Y)        # Bigger text.
    open_program(m, "Editor")
    until(lambda: text_shown(m, bold, 127, 86, "Untitled - Editor", D_WHITE), 10)
    m.type_text("Big words")
    m.press("ret")
    m.type_text("line two")
    check("bigger text: the Editor's text, 15 pixels, its lines further apart",
          soon(lambda: big_line(m, big, 0, "Big words") and big_line(m, big, 1, "line two")
               and editor_status(m, sans, None, "Ln 2, Col 9")))
    settings_item(m, BIG_TEXT_Y)        # Normal text: at once.
    check("bigger text: back to normal, in the Editor that's open",
          soon(lambda: editor_line(m, sans, 0, "Big words") and editor_line(m, sans, 1, "line two")))
    settings_item(m, BIG_TEXT_Y)        # Bigger again, and kept.
    leave_desk(m, start)
    out = m.command("cat /desk.txt") or ""
    check("bigger text: in /desk.txt", "text big\n" in out, out)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Editor")
    until(lambda: text_shown(m, bold, 127, 86, "Untitled - Editor", D_WHITE), 10)
    m.type_text("Again")
    check("bigger text: desk again, a new Editor: bigger from the start",
          soon(lambda: big_line(m, big, 0, "Again")))
    leave_desk(m, start)
    m.command("rm /desk.txt")


ABOUT_IN = (304, 243)                   # About's inside, where it opens
ABOUT_ROWS = ["Processors", "Memory", "Disk", "Programs", "Network", "Up for"]


def about_row(m, bold, k, label):
    """About's row k (step 132) has this name."""
    return text_shown(m, bold, ABOUT_IN[0] + 16, ABOUT_IN[1] + 110 + 22 * k, label, D_BLACK)


def about_value(m, sans, k, text):
    """...and says this."""
    return text_shown(m, sans, ABOUT_IN[0] + 104, ABOUT_IN[1] + 110 + 22 * k, text, D_BLACK)


def about_bar(m, k):
    """How much of row k's bar is filled: its blue pixels, of 96."""
    x0 = ABOUT_IN[0] + 412 - 16 - 100 + 2
    y = ABOUT_IN[1] + 110 + 22 * k + 6
    return sum(1 for x in range(x0, x0 + 96) if pixel(m, x, y) == D_ACTIVE)


def about_uptime(m):
    """The pixels of what Up for says."""
    w, _, data = m.screenshot()
    y0 = ABOUT_IN[1] + 110 + 22 * 5
    return [data[3 * (y * w + ABOUT_IN[0] + 104):3 * (y * w + ABOUT_IN[0] + 240)]
            for y in range(y0, y0 + 14)]


def test_about(m):
    """About hobby_os, the system as it is (step 132): its harts, the
    memory and the disk used (system call 42, with a bar each), the
    processes, the network's address, how long it's been up; measured again
    each second."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    harts = int(os.environ.get("HOBBY_SMP") or 1)     # (machine.py: QEMU -smp)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    m.click(30, 752)
    m.click(100, 683)                   # Start, About hobby_os.
    check("about: a row for each thing",
          soon(lambda: text_shown(m, bold, 307, 226, "About hobby_os", D_WHITE)
               and all(about_row(m, bold, k, label) for k, label in enumerate(ABOUT_ROWS))))
    check("about: the harts, the network's address",
          about_value(m, sans, 0, f"{harts} hart{'s' if harts > 1 else ''},") and about_value(m, sans, 4, "10.0.2.15"))
    memory, disk = about_bar(m, 1), about_bar(m, 2)
    check("about: memory and disk, some used, not all",
          0 < memory < 96 and 0 < disk < 96, f"memory {memory}, disk {disk} of 96")
    before = about_uptime(m)
    check("about: measured again each second (Up for changes)",
          until(lambda: about_uptime(m) != before, 3))
    check("about: the processes: the shell's, desk, processes",
          about_value(m, sans, 3, "3 processes"))
    open_program(m, "Calculator")       # A program more.
    m.click(30, 752)
    m.click(100, 683)
    check("about: a program more, counted",
          soon(lambda: about_value(m, sans, 3, "4 processes")))
    leave_desk(m, start)

BIG_LINE = "the quick brown fox jumps over the lazy dog, again"
BIG_LINES = 3000                        # (About 180 KiB: more than 64.)


def test_big_file(m):
    """A file bigger than 64 KiB in the Editor (step 134): text.hob's bytes
    are on the heap since then, as many as there's memory for. Opened,
    its last line found, a word typed at its end, saved."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Editor")
    m.press("ctrl", "o")
    m.type_text("/big.txt")
    m.press("ret")
    check("big file: opened (it's more than 64 KiB)",
          until(lambda: editor_status(m, sans, "Opened /big.txt", "Ln 1, Col 1"), 10)
          and editor_line(m, sans, 0, "line 1: " + BIG_LINE[:20]))
    m.press("ctrl", "f")
    m.type_text(f"line {BIG_LINES}:")
    m.press("ret")
    check("big file: its last line, found",
          until(lambda: editor_status(m, sans, None, f"Ln {BIG_LINES}, Col {len(str(BIG_LINES)) + 7}"), 10))
    m.press("end")
    m.type_text(" end")
    m.press("ctrl", "s")
    check("big file: saved", until(lambda: editor_status(m, sans, "Saved /big.txt", None), 10))
    leave_desk(m, start)
    out = m.command(f"grep {BIG_LINES}: /big.txt") or ""
    check("big file: its last line, with what was typed",
          out.strip() == f"line {BIG_LINES}: {BIG_LINE} end", out)


TASK_EDITOR, TASK_TERMINAL = 465, 625  # Their taskbar buttons: the 3rd and
                                        # 4th (Welcome, Processes, then them)


def term_memory(m, name, seen=0):
    """ps in the Terminal (in front): this program's memory, in KiB, from
    the last of its lines, and how many there are, once there are more
    than seen (None, 0 if none come)."""
    m.type_text("ps")
    m.press("ret")
    found = [None, 0]

    def look():
        found[:] = [None, 0]
        for line in term_text(m):
            hit = re.match(r"^\s*\d+\s+\d+\s+\w+\s+(\d+)K\s+" + name + r"\b", line)
            if hit:
                found[:] = [int(hit.group(1)), found[1] + 1]
        return found[1] > seen
    until(look, 10)                     # (4 harts, busy: it can be slow.)
    return found[0], found[1]


def test_heap_shrinks(m):
    """The heap shrinks (step 135): the Editor opens a big file, then a
    small one in its place; the big text's room, given back with free, at
    the end of the heap, goes back to the kernel (sbrk, negative): ps says
    the Editor has fewer pages."""
    sans = read_hob_font(SANS)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Editor")
    m.press("ctrl", "o")
    m.type_text("/big.txt")
    m.press("ret")
    until(lambda: editor_status(m, sans, "Opened /big.txt", None), 10)
    open_program(m, "Terminal")
    term_shows(m, ["sh>"])
    big, lines = term_memory(m, "editor")
    check("heap shrinks: the Editor, a big file open",
          big is not None and big >= 200, "\n".join(term_text(m)))
    m.click(TASK_EDITOR, 752)           # The Editor, in front again.
    m.press("ctrl", "o")
    for _ in range(len("/big.txt")):
        m.press("backspace")
    m.type_text("/hello.txt")
    m.press("ret")
    check("heap shrinks: a small file in its place",
          until(lambda: editor_status(m, sans, "Opened /hello.txt", None), 10))
    m.click(TASK_TERMINAL, 752)
    small, _ = term_memory(m, "editor", lines)
    check("heap shrinks: the Editor's pages given back (ps)",
          small is not None and big is not None and small <= big - 120,
          f"{big} KiB, then {small} KiB\n" + "\n".join(term_text(m)))
    leave_desk(m, start)


def chat_line(m, sans, row, text, color=D_BLACK):
    """The Chat window (talk), where it opens, shows text on this row."""
    return text_shown(m, sans, 570, 428 + 16 * row, text, color)


def test_chat_window(m):
    """A chat window (step 116): chat, the server of step 89, runs in a
    Terminal; talk connects to it on this computer (127.0.0.1: the
    kernel's loopback), shows what's said, and says what's typed."""
    sans = read_hob_font(SANS)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Terminal")
    term_shows(m, ["sh>"])
    m.type_text("chat")
    m.press("ret")
    check("chat window: chat, the server, in a Terminal",
          term_shows(m, ["sh> chat", "Chat on port 7000. What you type goes to everyone; Ctrl-D stops."]),
          "\n".join(term_text(m)))
    open_program(m, "Chat")
    check("chat window: connected to this computer, the server's welcome",
          soon(lambda: chat_line(m, sans, 1, "* Connected", (0x80, 0x80, 0x80))
               and chat_line(m, sans, 2, "Welcome, guest1. Nobody else is here.")
               and chat_line(m, sans, 3, "Commands: /nick name, /who, /quit")))
    check("chat window: the server sees it join",
          term_shows(m, ["sh> chat", "Chat on port 7000. What you type goes to everyone; Ctrl-D stops.",
                         "* guest1 joined"]), "\n".join(term_text(m)))
    m.type_text("hello there")
    m.press("ret")
    m.type_text("/nick alice")
    m.press("ret")
    check("chat window: your lines, shown, and sent",
          soon(lambda: chat_line(m, sans, 4, "you: hello there", D_MINE)
               and term_text(m)[3:5] == ["guest1: hello there", "* guest1 is now alice"]),
          "\n".join(term_text(m)))
    m.click(100, 300)                   # The Terminal: chat's console.
    m.type_text("hi from the console")
    m.press("ret")
    m.click(700, 680)                   # The Chat window, to the front.
    check("chat window: what others say",
          soon(lambda: chat_line(m, sans, 6, "* guest1 is now alice")      # (Everyone
               and chat_line(m, sans, 7, "server: hi from the console")))  # is told.)
    m.click(100, 300)
    m.press("ctrl", "c")                # The server stopped.
    m.click(700, 680)
    check("chat window: the server gone, said",
          soon(lambda: chat_line(m, sans, 8, "* The server closed the connection", (0x80, 0x80, 0x80))))
    m.type_text("anyone?")
    m.press("ret")
    check("chat window: nobody to send to, said",
          soon(lambda: chat_line(m, sans, 9, "* Not connected: nobody hears it", (0x80, 0x80, 0x80))))
    leave_desk(m, start)


ACCENTS_HTML = """<html><head><title>Caf&eacute; &mdash; menu</title></head>
<body><h1>Caf\u00e9 \u2014 d\u00e9j\u00e0 vu</h1>
<p>&laquo;Un caf&#233;&raquo; &amp; 2 &lt; 3, &#x2026; <a href="../hello.txt">Hello</a></p>
</body></html>
"""                                     # A page in UTF-8, with entities (step 127).

D_HEADING, D_LINK = (0x90, 0x20, 0x20), (0, 0, 0xc0)      # view's colours
VIEW_PAGE = (146, 115, 632, 376)        # its page, on the screen, where it opens


def view_line(m, font, row_y, text, color=D_BLACK):
    """The Page Viewer shows text at the start of its page's line, row_y
    pixels from its top."""
    return text_shown(m, font, 158, 128 + row_y, text, color)


def view_status(m, sans, text):
    return text_shown(m, sans, 150, 527, text, D_BLACK)


def first_link(m):
    """Where the page's first link is: the first pixel of its colour."""
    x0, y0, w, h = VIEW_PAGE
    width, _, rgb = m.screenshot()
    for y in range(y0, y0 + h):
        for x in range(x0, x0 + w):
            i = (y * width + x) * 3
            if tuple(rgb[i:i + 3]) == D_LINK:
                return x, y
    return None


def test_page_viewer(m):
    """A page viewer (step 117): view fetches a page with HTTP from serve,
    on this computer, lays out its HTML, follows a link; Back; a file from
    the disk; a page that isn't there."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Terminal")
    term_shows(m, ["sh>"])
    m.type_text("serve &")
    m.press("ret")
    check("page viewer: serve, in the background",
          soon(lambda: any("Serving the files here on port 80" in l for l in term_text(m))),
          "\n".join(term_text(m)))
    open_program(m, "Page Viewer")
    check("page viewer: index.html, from serve, its heading, its title",
          soon(lambda: view_line(m, bold, 0, "Hello from hobby_os!", D_HEADING)
               and text_shown(m, bold, 147, 66, "hobby_os - Page Viewer", D_WHITE)
               and view_status(m, sans, "Done: ")))
    check("page viewer: its paragraph, after a gap",
          view_line(m, sans, 27, "This page comes from"))
    place = first_link(m)
    check("page viewer: links, in blue", place is not None)
    m.click(place[0] + 4, place[1] + 3)     # (In its first letter.)
    check("page viewer: a link followed: hello.txt, as it is",
          soon(lambda: view_line(m, sans, 0, "Hello! This file was copied")
               and text_shown(m, bold, 147, 66, "http://127.0.0.1/hello.txt - Page Viewer", D_WHITE)))
    m.click(174, 98)                    # Back.
    check("page viewer: Back", soon(lambda: view_line(m, bold, 0, "Hello from hobby_os!", D_HEADING)))
    m.type_text("nothing.html")         # After http://127.0.0.1/.
    m.press("ret")
    check("page viewer: a page that isn't there: the server says so",
          soon(lambda: view_status(m, sans, "127.0.0.1 says: 404")))
    for _ in range(len("http://127.0.0.1/nothing.html")):
        m.press("backspace")
    m.type_text("/index.html")
    m.press("ret")
    check("page viewer: a file, from the disk",
          soon(lambda: view_line(m, bold, 0, "Hello from hobby_os!", D_HEADING)
               and view_status(m, sans, "Done: ")))
    for _ in range(len("/index.html")):
        m.press("backspace")
    m.type_text("/accents.html")
    m.press("ret")
    check("page viewer: UTF-8 and entities, the accents taken off (step 127)",
          soon(lambda: view_line(m, bold, 0, "Cafe - deja vu", D_HEADING)
               and text_shown(m, bold, 147, 66, "Cafe - menu - Page Viewer", D_WHITE)))
    check("page viewer: &laquo; &amp; &lt; &#233; &#x2026;",
          view_line(m, sans, 27, "<<Un cafe>> & 2 < 3, ..."))
    place = first_link(m)
    if place:
        m.click(place[0] + 4, place[1] + 3)
    check("page viewer: a link, ../hello.txt, from /accents.html: /hello.txt",
          soon(lambda: view_line(m, sans, 0, "Hello! This file was copied")))
    for _ in range(len("/hello.txt")):
        m.press("backspace")
    m.type_text("/pics.html")
    m.press("ret")
    x0, y0 = 158, 154                   # Under the heading, after its gap.
    space = font_pixels(sans, 0, 0, " ")[1]
    x1 = x0 + 40 + space                # The second: a link.
    check("page viewer: pictures in a page, from the disk and from serve (step 128)",
          until(lambda: view_status(m, sans, f"Done: {len(PICS_HTML)} bytes, 2 pictures "
                                            "(1 not shown: no such file or folder)")
               and all(pixel(m, x0 + x, y0 + y) == quadrant(x, y)
                       for x, y in [(5, 5), (35, 5), (5, 25), (35, 25)])
               and pixel(m, x1 + 5, y0 + 5) == QUADRANTS[0]
               and pixel(m, x1 + 35, y0 + 5) == QUADRANTS[2]
               and pixel(m, x1 - 2, y0 + 10) == D_LINK, 15))
    check("page viewer: one that isn't there: a box, its alt text",
          pixel(m, x0, y0 + 43) == (0x80, 0x80, 0x80)
          and text_shown(m, sans, x0 + 6, y0 + 46, "No such picture", (0x80, 0x80, 0x80)))
    m.click(x1 + 10, y0 + 10)
    check("page viewer: a picture in a link: followed",
          soon(lambda: view_line(m, sans, 0, "Hello! This file was copied")))
    leave_desk(m, start)
    pid = re.search(r"^\s*(\d+)\s.*\bserve\b", m.command("ps") or "", re.M)
    if pid:                             # serve, still in the background:
        m.command("kill " + pid.group(1))   # stopped (when its turn
    out = ""                            # comes: it may take a moment).
    t0 = time.time()
    while time.time() - t0 < 10:
        out = m.command("ps") or ""
        if "serve" not in out:
            break
        time.sleep(0.3)                 # (ps after ps, without a pause,
                                        # keeps the harts busy: step 125.)
    check("page viewer: serve stopped", "serve" not in out, out)


QUADRANTS = [(255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)]   # TL, TR, BL, BR


def quadrant(x, y, w=40, h=30):
    """The test pictures' colour at (x, y): 4 quadrants."""
    return QUADRANTS[(y >= h // 2) * 2 + (x >= w // 2)]


def rle_row(w, bits, index):
    """A row of pixels compressed (RLE, step 166): its first 4 as they are,
    then runs of a colour."""
    out = bytearray((0, 4))
    first = [index(x) for x in range(4)]
    out += bytes(first) if bits == 8 else bytes((first[0] << 4 | first[1],
                                                 first[2] << 4 | first[3]))
    x = 4
    while x < w:
        n = 1
        while x + n < w and index(x + n) == index(x) and n < 255:
            n += 1
        out += bytes((n, index(x) if bits == 8 else index(x) * 17))
        x += n
    return bytes(out + b"\0\0")


def bmp_file(w, h, bits, pixel, top_down=False, compression=None, palette=None):
    """A BMP file, w x h, as programs write them: bits 1, 4, 8 (pixel
    gives an index in palette), 16 (5-6-5, with bitfields), 24 or 32
    (bitfields too); 8 or 4 compressed (compression 1 or 2)."""
    row_size = (w * bits + 31) // 32 * 4
    rows = []
    for y in (range(h) if top_down else reversed(range(h))):
        if compression in (1, 2):
            row = rle_row(w, bits, lambda x: pixel(x, y))
        elif bits <= 8:
            bit_row = 0
            for x in range(w):
                bit_row = bit_row << bits | pixel(x, y)
            bit_row <<= row_size * 8 - w * bits
            row = bit_row.to_bytes(row_size, "big")
        else:
            row = b""
            for x in range(w):
                r, g, b = pixel(x, y)
                if bits == 16:
                    row += struct.pack("<H", (r >> 3) << 11 | (g >> 2) << 5 | b >> 3)
                elif bits == 24:
                    row += bytes((b, g, r))
                else:
                    row += struct.pack("<I", r << 16 | g << 8 | b)
            row += b"\0" * (row_size - len(row))
        rows.append(row)
    data = b"".join(rows)
    if compression in (1, 2):
        data = data[:-2] + b"\0\1"     # The last row's end: the end.
    fields = b""
    if compression is None:
        compression = 3 if bits in (16, 32) else 0
    if compression == 3:                # Bitfields: where red, green, blue are.
        masks = (0xf800, 0x7e0, 0x1f) if bits == 16 else (0xff0000, 0xff00, 0xff)
        fields = struct.pack("<III", *masks)
    colors = b"".join(bytes((b, g, r, 0)) for r, g, b in (palette or []))
    start = 54 + len(fields) + len(colors)
    head = struct.pack("<2sIHHI", b"BM", start + len(data), 0, 0, start)
    info = struct.pack("<IiiHHIIiiII", 40, w, -h if top_down else h, 1, bits, compression,
                       len(data), 2835, 2835, len(palette or []), 0)
    return head + info + fields + colors + data


def test_pictures_files(tmp):
    """The pictures Pictures and the Page Viewer show (step 128): the
    same 4 quadrants in each of BMP's usual kinds, one compressed (RLE,
    step 166; it couldn't be read before), one too big for the window."""
    q = QUADRANTS
    files = {
        "a1.bmp": bmp_file(40, 30, 24, quadrant),
        "a2.bmp": bmp_file(40, 30, 32, quadrant, top_down=True),
        "a3.bmp": bmp_file(40, 30, 8, lambda x, y: q.index(quadrant(x, y)) + 10,
                           palette=[(9, 9, 9)] * 10 + q),
        "a4.bmp": bmp_file(40, 30, 4, lambda x, y: q.index(quadrant(x, y)), palette=q),
        "a5.bmp": bmp_file(40, 30, 1, lambda x, y: int(x >= 20), palette=[q[0], q[2]]),
        "a6.bmp": bmp_file(40, 30, 16, quadrant),
        "a7.bmp": bmp_file(40, 30, 8, lambda x, y: q.index(quadrant(x, y)) + 1,
                           compression=1, palette=[(9, 9, 9)] + q),
        "big.bmp": bmp_file(1100, 800, 24, lambda x, y: q[0] if x < 550 else q[2]),
    }
    paths = []
    for name, data in files.items():
        path = os.path.join(tmp, name)
        open(path, "wb").write(data)
        paths.append(path)
    return paths


PICS_HTML = """<html><head><title>Pictures</title></head><body>
<h1>Pictures</h1>
<p><img src="a1.bmp" alt="quadrants"> <a href="hello.txt"><img src="http://127.0.0.1/a5.bmp" alt="a link"></a></p>
<p><img src="nothere.png" alt="No such picture"></p>
</body></html>
"""                                     # Pictures in a page (step 128).

PIC = (104, 73)                         # Pictures: its inside, on the screen
PIC_W, PIC_H = 400, 200                 # its picture's part (a1: too small)


def pic_status(m, sans, text):
    return text_shown(m, sans, PIC[0] + 6, PIC[1] + PIC_H + 5, text, D_BLACK)


def test_pictures(m):
    """Pictures (step 128): BMP files of every kind, whole, then at their
    real size; the next one, the last; one it can't read; and Sketch's,
    saved with S."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Pictures")         # The first one in / : a1.bmp.
    x0, y0 = PIC[0] + (PIC_W - 40) // 2, PIC[1] + (PIC_H - 30) // 2
    def quadrants_shown():
        return all(pixel(m, x0 + x, y0 + y) == quadrant(x, y) for x, y in
                   [(5, 5), (35, 5), (5, 25), (35, 25), (19, 14), (20, 15)])
    check("pictures: a1.bmp, 24 bits, its title, its status",
          soon(lambda: quadrants_shown()
               and text_shown(m, bold, 107, 56, "a1.bmp - Pictures", D_WHITE)
               and pic_status(m, sans, "a1.bmp   40 x 30, 24 bits   100%   1 of 9")))
    for name, bits in [("a2.bmp", "32 bits"), ("a3.bmp", "8 bits"), ("a4.bmp", "4 bits")]:
        m.press("pgdn")
        check(f"pictures: Page Down: {name}, {bits}",
              soon(lambda: pic_status(m, sans, f"{name}   40 x 30, {bits}") and quadrants_shown()))
    m.press("pgdn")
    check("pictures: a5.bmp, 1 bit, 2 colours",
          soon(lambda: pic_status(m, sans, "a5.bmp   40 x 30, 1 bit")
               and pixel(m, x0 + 19, y0 + 25) == QUADRANTS[0]
               and pixel(m, x0 + 20, y0 + 5) == QUADRANTS[2]))
    m.press("pgdn")
    check("pictures: a6.bmp, 16 bits (5, 6 and 5 bits a colour)",
          soon(lambda: pic_status(m, sans, "a6.bmp   40 x 30, 16 bits") and quadrants_shown()))
    m.press("pgdn")
    check("pictures: a7.bmp, 8 bits compressed (RLE, step 166)",
          soon(lambda: pic_status(m, sans, "a7.bmp   40 x 30, 8 bits") and quadrants_shown()))
    m.press("pgdn")                     # 1100 x 800 in 400 x 200: 275 x 200.
    bx, by = PIC[0] + (PIC_W - 275) // 2, PIC[1]
    check("pictures: big.bmp, made to fit the window",
          soon(lambda: pic_status(m, sans, "big.bmp   1100 x 800, 24 bits   25%   8 of 9")
               and pixel(m, bx + 5, by + 70) == QUADRANTS[0]
               and pixel(m, bx + 270, by + 70) == QUADRANTS[2]
               and pixel(m, bx - 2, by + 70) == (0x40, 0x40, 0x40)))
    m.press("spc")                      # Real size: its middle, from x 350.
    check("pictures: Space, its real size, around its middle",
          soon(lambda: pic_status(m, sans, "big.bmp   1100 x 800, 24 bits   100%")
               and pixel(m, PIC[0] + 199, PIC[1] + 70) == QUADRANTS[0]
               and pixel(m, PIC[0] + 200, PIC[1] + 70) == QUADRANTS[2]))
    m.press("left")                     # 48 pixels: the stripes' edge moves.
    check("pictures: an arrow moves it",
          soon(lambda: pixel(m, PIC[0] + 247, PIC[1] + 70) == QUADRANTS[0]
               and pixel(m, PIC[0] + 248, PIC[1] + 70) == QUADRANTS[2]))
    m.press("end")                      # 760 x 440 in 400 x 200: 345 x 200,
    sx = PIC[0] + (PIC_W - 345) // 2    # its red line at y 134.
    check("pictures: End: the last, Sketch's (saved with S), its red line",
          soon(lambda: pic_status(m, sans, "sketch1.bmp   760 x 440, 24 bits   45%   9 of 9")
               and text_shown(m, bold, 107, 56, "sketch1.bmp - Pictures", D_WHITE)
               and pixel(m, sx + 84, PIC[1] + 134) == RED
               and pixel(m, sx + 84, PIC[1] + 60) == PAPER))
    leave_desk(m, start)


def free_pages(m):
    """The kernel shell's mem: how many pages of memory are free."""
    out = m.command("mem") or ""
    found = re.search(r"Pages\s+(\d+) free of", out)
    return int(found.group(1)) if found else None


def memory_round(m, sans, measure):
    """One session of desk: Pictures through its pictures, the big one
    included, then a small one; the Editor and a big file, then a small
    one; Files, the Calculator, a Terminal; then desk ends, and with it all
    of them. measure: ps in the Terminal, with what Pictures has at the big
    picture and at the small one."""
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Pictures")
    until(lambda: pic_status(m, sans, "a1.bmp"), 5)
    m.press("end")                      # Sketch's, 760 x 440,
    until(lambda: pic_status(m, sans, "sketch1.bmp"), 5)
    m.press("pgup")                     # then big.bmp, 1100 x 800.
    big_shown = until(lambda: pic_status(m, sans, "big.bmp   1100 x 800"), 10)
    open_program(m, "Terminal")
    term_shows(m, ["sh>"])
    big = small = None
    lines = 0
    if measure:
        big, lines = term_memory(m, "pictures")
    m.click(TASK_EDITOR, 752)           # (The 3rd button: Pictures.)
    m.press("home")                     # a1.bmp, 40 x 30.
    small_shown = until(lambda: pic_status(m, sans, "a1.bmp"), 5)
    m.click(TASK_TERMINAL, 752)
    if measure:
        small, _ = term_memory(m, "pictures", lines)
    open_program(m, "Editor")
    m.press("ctrl", "o")
    m.type_text("/big.txt")
    m.press("ret")
    until(lambda: editor_status(m, sans, "Opened /big.txt", None), 10)
    m.press("ctrl", "o")
    for _ in range(len("/big.txt")):
        m.press("backspace")
    m.type_text("/hello.txt")
    m.press("ret")
    until(lambda: editor_status(m, sans, "Opened /hello.txt", None), 10)
    open_program(m, "Files")
    open_program(m, "Calculator")
    leave_desk(m, start)
    return big_shown and small_shown, big, small


def test_memory_comes_back(m):
    """A long test (step 136): desk's programs, the same ones three times,
    with big pictures and a big file each time. Within a session, Pictures
    gives back the room of a big picture once it shows a small one (ps).
    After each session, the kernel has as many free pages as after the one
    before: nothing was lost, desk's programs', the windows' shared
    memory, the kernel's own."""
    sans = read_hob_font(SANS)
    pages = []
    for k in range(3):
        shown, big, small = memory_round(m, sans, k == 0)
        if k == 0:
            check("memory: Pictures, big.bmp, then a1.bmp", shown)
            check("memory: big.bmp's room, then a1.bmp's: given back (ps)",
                  big is not None and small is not None and big >= 3500 and small <= big - 3000,
                  f"{big} KiB, then {small} KiB")
        pages.append(free_pages(m))
    check("memory: after each session, as many pages free",
          None not in pages and pages[1] == pages[2] and abs(pages[0] - pages[1]) <= 8,
          f"free pages after each: {pages}")


def held(m, key, seconds):
    """A key held down this long, then let go."""
    m.key(key)
    time.sleep(seconds)
    m.key(key, down=False)


# drift's colours, and where its board is in a window of desk's: at (200,
# 60), its inside at (204, 83), 460 x 560; squares of 54 from (14, 67).
DRIFT_GOLD, DRIFT_FLOOR, DRIFT_RING, DRIFT_PAGE = (0xe9, 0xc4, 0x6a), (0xf7, 0xf4, 0xea), \
    (0xe7, 0x6f, 0x51), (0xe9, 0xe4, 0xd8)


def drift_square(x, y):
    """The middle of drift's square (x, y), on the screen."""
    return 204 + 14 + 54 * x + 27, 83 + 67 + 54 * y + 27


# The Replace dialog (step 203): its inside, from (RP_X, RP_Y), 332 x RP_H.
RP_X, RP_Y, RP_H = 234, 163, 165
RP_TITLE = (237, 146)


def test_editor_replace(m):
    """The Editor's Replace (step 203): Ctrl-H, a dialog with what to find
    and what to put there (Tab between them); Replace, one at a time,
    each found first; All, the rest at once, and one Ctrl-Z undoes it."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Editor")
    m.type_text("a cat sat on a mat")
    m.press("home")
    m.press("ctrl", "h")
    check("replace: Ctrl-H, a dialog: what to find, what to put there",
          text_shown(m, bold, *RP_TITLE, "Replace", D_WHITE)
          and text_shown(m, sans, RP_X + 12, RP_Y + 12, "Find:", D_BLACK)
          and text_shown(m, sans, RP_X + 12, RP_Y + 64, "Replace with:", D_BLACK))
    m.type_text("at")
    m.press("tab")
    m.type_text("og")
    check("replace: Tab, the other field",
          text_shown(m, sans, RP_X + 18, RP_Y + 38, "at", D_BLACK)
          and text_shown(m, sans, RP_X + 18, RP_Y + 90, "og", D_BLACK))
    m.press("ret")
    check("replace: Enter, the first one found, selected, not replaced yet",
          soon(lambda: editor_status(m, sans, None, "Ln 1, Col 6"))
          and editor_line(m, sans, 0, "a cat sat on a mat"))
    m.press("ret")
    check("replace: Enter again, replaced, and the next one found",
          soon(lambda: editor_line(m, sans, 0, "a cog sat on a mat")
               and editor_status(m, sans, None, "Ln 1, Col 10")))
    m.click(RP_X + 332 - 180 + 40, RP_Y + RP_H - 36 + 13)     # All.
    check("replace: All, the rest, the dialog gone",
          soon(lambda: editor_line(m, sans, 0, "a cog sog on a mog")
               and editor_status(m, sans, "Replaced 2 times", None)))
    m.press("ctrl", "z")
    check("replace: one Ctrl-Z undoes All",
          soon(lambda: editor_line(m, sans, 0, "a cog sat on a mat")))
    m.press("ctrl", "z")
    check("replace: another, the one Replace",
          soon(lambda: editor_line(m, sans, 0, "a cat sat on a mat")))
    m.press("ctrl", "h")                # What was typed: kept.
    m.press("tab")
    for _ in range(2):
        m.press("backspace")
    m.click(RP_X + 332 - 180 + 40, RP_Y + RP_H - 36 + 13)     # All: with nothing.
    check("replace: All with nothing: they go",
          soon(lambda: editor_line(m, sans, 0, "a c s on a m")
               and editor_status(m, sans, "Replaced 3 times", None)))
    m.click(140, 113)                   # File, Exit.
    m.click(180, 232)
    check("replace: (the Editor gone)", wait_pixel(m, 400, 300, D_DESKTOP))
    leave_desk(m, start)


MARK_ADDED, MARK_CHANGED, MARK_REMOVED = (0x40, 0xa0, 0x50), (0x40, 0x80, 0xe0), (0xe0, 0x40, 0x40)


def margin(m, row):
    """The Editor's margin, left of a row of its text: the mark's colour."""
    return pixel(m, 127, 135 + row * 16)


def test_editor_marks(m):
    """The Editor's margin (step 204): the lines changed since the file
    was opened, marked: blue, a line changed; green, one added; red,
    between two lines, one removed. Undone, the marks go."""
    sans = read_hob_font(SANS)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Editor")
    m.press("ctrl", "o")
    m.type_text("/numbers.txt")
    m.press("ret")
    until(lambda: editor_line(m, sans, 1, "line 2"), 10)
    check("marks: a file just opened, none", margin(m, 0) == D_WHITE and margin(m, 2) == D_WHITE)
    m.press("end")
    m.type_text("!")
    check("marks: a line changed: blue",
          soon(lambda: margin(m, 0) == MARK_CHANGED) and margin(m, 1) == D_WHITE)
    m.press("down")
    m.press("down")
    m.press("home")
    m.type_text("new")
    m.press("ret")
    check("marks: a line added: green",
          soon(lambda: margin(m, 2) == MARK_ADDED) and margin(m, 3) == D_WHITE
          and editor_line(m, sans, 3, "line 3"))
    m.press("down")
    m.press("down")                     # "line 5", all of it, removed.
    m.press("shift", "down")
    m.press("backspace")
    check("marks: a line removed: red, between the two around it",
          soon(lambda: pixel(m, 129, 127 + 5 * 16 - 1) == MARK_REMOVED)
          and editor_line(m, sans, 5, "line 6") and margin(m, 5) == D_WHITE)
    for _ in range(4):
        m.press("ctrl", "z")
    check("marks: all undone, none left",
          soon(lambda: editor_line(m, sans, 0, "line 1") and margin(m, 0) == D_WHITE
               and margin(m, 2) == D_WHITE and pixel(m, 129, 127 + 5 * 16 - 1) == D_WHITE))
    m.click(140, 113)                   # File, Exit.
    m.click(180, 232)
    check("marks: (the Editor gone)", wait_pixel(m, 400, 300, D_DESKTOP))
    leave_desk(m, start)


def test_drift(m):
    """drift (step 194), a puzzle of our own: an arrow tilts the board, the
    stones slide until something stops them; the gold one has to stop on
    the ring. U undoes a tilt; N, the next level."""
    sans = read_hob_font(SANS)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Drift")
    m.move(600, 760)                    # (The pointer: off the board.)
    bar = lambda text: text_shown(m, sans, 204 + 70, 83 + 13, text, DRIFT_PAGE)
    gold, ring = drift_square(4, 4), drift_square(4, 5)
    check("drift: the first level, the gold stone, the ring",
          soon(lambda: bar("level 1 of 8     tilts 0     par 3"))
          and pixel(m, *gold) == DRIFT_GOLD and pixel(m, *ring) == DRIFT_FLOOR
          and pixel(m, ring[0] + 20, ring[1]) == DRIFT_RING)
    m.press("right")
    check("drift: Right, it slides to the wall",
          wait_pixel(m, *drift_square(6, 4), DRIFT_GOLD) and pixel(m, *gold) == DRIFT_FLOOR
          and soon(lambda: bar("level 1 of 8     tilts 1     par 3")))
    m.press("u")
    check("drift: U, the tilt undone",
          wait_pixel(m, *gold, DRIFT_GOLD) and soon(lambda: bar("level 1 of 8     tilts 0     par 3")))
    for key in ("right", "down", "left"):
        m.press(key)
        time.sleep(0.6)
    check("drift: on the ring, solved, in par",
          wait_pixel(m, *ring, DRIFT_GOLD)
          and soon(lambda: bar("solved in 3 tilts (par 3)     n: the next level")))
    m.press("n")
    check("drift: N, the next level", soon(lambda: bar("level 2 of 8     tilts 0     par 5")))
    m.press("esc")
    check("drift: Esc, it ends, its window goes", wait_pixel(m, 300, 400, D_DESKTOP))
    leave_desk(m, start)


# tunes' grid, in a window of desk's: at (120, 80), its inside at (124,
# 103), 700 x 440; squares of 20 x 23 from (46, 46), the high notes on top.
TUNES_COLOURS = [(0xe6, 0x39, 0x46), (0xf3, 0x72, 0x2c), (0xf8, 0x96, 0x1e), (0xf9, 0xc7, 0x4f),
                 (0x90, 0xbe, 0x6d), (0x43, 0xaa, 0x8b), (0x4d, 0x90, 0x8e)]
TUNES_TEXT, TUNES_C_ROW = (0xf2, 0xe9, 0xe4), (0x3a, 0x42, 0x62)


def tunes_square(step, note):
    """The middle of tunes' square for this step (0 to 31) and note (0,
    C4, to 14, C6), on the screen."""
    return 124 + 46 + 20 * step + 10, 103 + 46 + 23 * (14 - note) + 11


def test_tunes(m):
    """tunes (step 195), a tune editor: a note a step, on a grid; clicked,
    or typed with the arrows and Space; P plays it (the kernel's tones,
    step 142), S saves it as text."""
    sans = read_hob_font(SANS)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Tunes")
    bar = lambda text: text_shown(m, sans, 124 + 76, 103 + 13, text, TUNES_TEXT)
    check("tunes: its bar: the file, the tempo, the square outlined",
          soon(lambda: bar("tune.txt     200 ms a step     C5 1")))
    for step, note in ((0, 0), (1, 2), (2, 4)):     # C4, E4, G4
        m.click(*tunes_square(step, note))
    m.move(600, 760)
    check("tunes: a click, a note in its step, its colour",
          wait_pixel(m, *tunes_square(0, 0), TUNES_COLOURS[0])
          and wait_pixel(m, *tunes_square(1, 2), TUNES_COLOURS[2])
          and wait_pixel(m, *tunes_square(2, 4), TUNES_COLOURS[4]))   # (The
                                        # pointer, gone from it.)
    m.press("right")
    for _ in range(3):
        m.press("up")
    m.press("spc")                      # C5, in the fourth step.
    check("tunes: typed: the arrows, then Space",
          wait_pixel(m, *tunes_square(3, 7), TUNES_COLOURS[0])
          and soon(lambda: bar("tune.txt     200 ms a step     C5 5")))
    m.click(*tunes_square(0, 0))        # Again: taken out.
    m.move(600, 760)
    check("tunes: a note clicked again, taken out",
          wait_pixel(m, *tunes_square(0, 0), TUNES_C_ROW))
    m.press("equal")
    check("tunes: +, faster", soon(lambda: bar("tune.txt     180 ms a step     C4 1")))
    m.press("p")
    check("tunes: P, it plays", soon(lambda: bar("playing: step ")))
    m.press("p")
    check("tunes: P again, it stops", soon(lambda: bar("tune.txt     180 ms a step")))
    m.press("s")
    check("tunes: S, saved", soon(lambda: bar("saved tune.txt")))
    m.press("esc")
    wait_pixel(m, 400, 600, D_DESKTOP)
    leave_desk(m, start)
    out = m.command("cat tune.txt")
    check("tunes: the file: the tempo, then a word a step",
          out == "tempo 180\n. E4 G4 C5 . . . .  " + "  ".join([" ".join(["."] * 8)] * 3) + "\n",
          out)
    m.command("rm tune.txt")


SAVER_SKY = (0x0a, 0x0f, 0x1e)          # the screensaver's (step 196)


def test_screensaver(m):
    """desk's screensaver (step 196): after 5 minutes without a key or the
    mouse (or at once, from Programs), dots that follow a curve that
    turns, over everything; the mouse brings the desktop back."""
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Screensaver", park=False)   # (A move ends it.)
    check("screensaver: from Programs, over all of the screen, the taskbar too",
          wait_pixel(m, 5, 5, SAVER_SKY) and pixel(m, 30, 752) == SAVER_SKY)
    def dots():
        width, height, rgb = m.screenshot()
        return sum(1 for y in range(0, height, 4) for x in range(0, width, 4)
                   if tuple(rgb[(y * width + x) * 3:(y * width + x) * 3 + 3]) != SAVER_SKY)
    first = m.screenshot()[2]
    check("screensaver: dots drawn, moving", soon(lambda: dots() > 0 and m.screenshot()[2] != first))
    m.move(500, 400)
    check("screensaver: the mouse moves, the desktop again",
          wait_pixel(m, 5, 5, D_DESKTOP) and pixel(m, 30, 752) != SAVER_SKY)
    open_program(m, "Screensaver", park=False)   # (A move ends it.)
    wait_pixel(m, 5, 5, SAVER_SKY)
    m.press("a")
    check("screensaver: a key, the desktop again", wait_pixel(m, 5, 5, D_DESKTOP))
    leave_desk(m, start)


def test_games_in_windows(m):
    """sketch and rally in windows (step 108): window.hob's frames turn
    desk's events into keys, EVENT_KEY_UP included, and show what they
    draw; the same programs take the whole screen from the shell."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    open_program(m, "Sketch")           # At (60, 40): its inside at (64, 63).
    pen_x, pen_y = 64 + (760 - 6) // 2, 63 + (480 + 40 - 6) // 2
    check("sketch in a window: its bar, its pen",
          text_shown(m, bold, 76, 77, "sketch", PAPER)
          and text_shown(m, bold, 67, 46, "Sketch", D_WHITE)
          and wait_pixel(m, pen_x + 3, pen_y + 3, BLUE))
    held(m, "right", 0.5)               # Held, then let go: it stops.
    check("sketch in a window: a key held down draws",
          wait_pixel(m, pen_x + 30, pen_y + 3, BLUE))
    time.sleep(0.5)
    check("sketch in a window: let go (EVENT_KEY_UP), it stops",
          pixel(m, pen_x + 250, pen_y + 3) == PAPER)
    m.press("spc")
    check("sketch in a window: Space, the next colour",
          wait_pixel(m, 64 + 760 - 28, 63 + 20, RED))
    m.drag([(200, 400), (250, 400), (300, 400)])
    check("sketch in a window: the mouse draws",
          wait_pixel(m, 250, 400, RED))
    m.press("s")                        # Saved (step 128): the bar says so.
    check("sketch in a window: S saves the page: sketch1.bmp",
          text_shown(m, sans, 64 + 80, 63 + 14, "saved sketch1.bmp", PAPER))
    m.click(400, 46)                    # Its title, twice: maximized, a
    m.click(400, 46)                    # new page.
    m.move(600, 760)
    check("sketch in a window: a new size, a new page",
          wait_pixel(m, 900, 40, BAR) and pixel(m, 250, 400) == PAPER
          and pixel(m, 900, 600) == PAPER)
    m.press("esc")
    check("sketch in a window: Esc, it ends, its window goes",
          wait_pixel(m, 300, 600, D_DESKTOP))

    open_program(m, "Rally")            # At (58, 20): inside (62, 43),
    m.move(600, 760)                    # 900 x 620.
    check("rally in a window: its title",
          wait_pixel(m, 62 + 450 + 238, 43 + 354 - 140, R_BALL))
    m.press("2")
    left_x, right_x, middle = 62 + 48, 62 + 852, 43 + (92 + 616 - 96) // 2
    check("rally in a window: two players, the paddles in the middle",
          soon(lambda: paddle_top(m, left_x, R_LEFT) == middle
               and paddle_top(m, right_x, R_RIGHT) == middle))
    held(m, "s", 0.3)                   # Down, then let go: it stops
    moved, still = None, None           # (once rally has seen the key
    for _ in range(10):                 # go up: a busy machine is late),
        moved = paddle_top(m, left_x, R_LEFT)   # before the bottom.
        time.sleep(0.5)
        still = paddle_top(m, left_x, R_LEFT)
        if still == moved:
            break
    check("rally in a window: S held moves the paddle, let go it stops",
          moved is not None and still == moved and middle < moved < 43 + 616 - 96,
          f"{middle} -> {moved}, {still}")
    m.press("esc")
    check("rally in a window: Esc, its window goes",
          wait_pixel(m, 300, 500, D_DESKTOP))
    leave_desk(m, start)


def test_many(m):
    """Room for more (step 104): desk with Processes and 10 programs, 8 of
    them greeters, 12 processes in all (8 slots until then, 6 programs
    for desk); killed from the serial port, its programs end too."""
    out = m.command("desk " + " ".join(["greeter"] * 8) + " calculator editor &") or ""
    pid = re.search(r"pid (\d+)", out)
    for _ in range(50):                 # (desk starts them one by one.)
        out = m.command("ps") or ""
        if "editor" in out:
            break
        time.sleep(0.1)
    check("desk with 10 programs: 12 processes",
          out.count("greeter") == 8 and "calculator" in out
          and "editor" in out and "processes" in out, out)
    for _ in range(50):                 # (Each opens its window; and the
        out = m.command("mem") or ""    # clipboard, step 106; and what a
        if "Shared       14 regions" in out:    # drag carries, step 139; and
            break                       # the notifications, step 159.)
        time.sleep(0.1)
    check("their windows, the clipboard, a drag's, the notifications: 14 regions of memory shared",
          "Shared       14 regions" in out, out)
    m.command("kill " + (pid.group(1) if pid else "?"))
    for _ in range(50):                 # (Each ends when it reads its
        out = m.command("ps") or ""     # events' end.)
        table = out.split("NAME", 1)[-1]
        if "greeter" not in table and "editor" not in table:
            break
        time.sleep(0.1)
    table = out.split("NAME", 1)[-1]    # (Not the shell's "[desk (pid 41)
    check("desk killed: its 10 programs end", "greeter" not in table    # exited...]".)
          and "editor" not in table and "desk" not in table, out)


def editor_line(m, sans, row, text):
    """The Editor, where it opens, shows text on this row of its box."""
    return text_shown(m, sans, 130, 128 + row * 16, text, D_BLACK)


def editor_status(m, sans, left, right):
    """Its status bar: a message on the left, where the cursor is on the
    right (None: not looked at)."""
    shown = True
    if left:
        shown = text_shown(m, sans, 130, 480, left, D_BLACK)
    if right:
        _, end = font_pixels(sans, 0, 0, right)
        shown = shown and text_shown(m, sans, 668 - end, 480, right, D_BLACK)
    return shown


def test_start_menu(m):
    """The start menu (step 95): its band, items lit under the pointer,
    submenus, an item that raises a window, a setting, an About window,
    Esc and a click elsewhere closing it, back to the shell, power off."""
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    start = len(m.out)
    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    m.click(30, 752)                    # The start button: its menu, above.
    check("start menu: opens above the start button, its band on the left",
          text_shown(m, sans, 57, 617, "Programs", D_BLACK)
          and text_shown(m, sans, 57, 715, "Shut Down", D_BLACK)
          and pixel(m, 6, 735) == (0, 0, 0x80) and pixel(m, 2, 742) == D_BLACK)
    slide(m, (170, 620))                # On Programs: lit, its submenu.
    check("start menu: the item under the pointer is lit, its submenu opens",
          text_shown(m, sans, 57, 617, "Programs", D_WHITE)
          and text_shown(m, sans, 222, program_y("Welcome") - 5, "Welcome", D_BLACK)
          and text_shown(m, sans, 222, program_y("Rally") - 5, "Rally", D_BLACK))
    slide(m, (330, 620), (330, program_y("Welcome")))    # On Welcome, in the submenu.
    check("start menu: and the submenu's items",
          text_shown(m, sans, 222, program_y("Welcome") - 5, "Welcome", D_WHITE)
          and text_shown(m, sans, 57, 617, "Programs", D_WHITE))
    m.click(330, program_y("Welcome"))
    check("start menu: an item: the menus close, Welcome comes to the front",
          wait_pixel(m, 43, 50, D_ACTIVE) and pixel(m, 6, 700) == D_DESKTOP
          and pixel(m, 2, 742) == D_WHITE)
    m.click(30, 752)
    slide(m, (100, 650), (250, 650), (250, NIGHT_Y))    # Settings, Night desktop.
    m.click(250, NIGHT_Y)
    check("start menu: Settings, a desktop of another colour",
          wait_pixel(m, 5, 5, (0x20, 0x28, 0x48)))
    m.click(30, 752)
    m.press("esc")
    check("start menu: Esc closes it", wait_pixel(m, 6, 700, (0x20, 0x28, 0x48)))
    m.click(30, 752)
    m.click(600, 300)                   # Elsewhere: it closes, that's all.
    check("start menu: a click elsewhere closes it",
          wait_pixel(m, 6, 700, (0x20, 0x28, 0x48)) and pixel(m, 43, 50) == D_ACTIVE)
    m.click(30, 752)
    m.click(100, 683)
    check("start menu: About hobby_os, a window",
          text_shown(m, bold, 307, 226, "About hobby_os", D_WHITE))
    m.click(30, 752)
    slide(m, (100, 720), (250, 720), (250, 680))    # Shut Down, Back to the shell.
    m.click(250, 680)
    out = (m.wait_prompt(start) or b"").decode(errors="replace")
    check("start menu: Shut Down, back to the shell", "exited" not in out, out)
    for _ in range(20):                 # Its programs read the end, and
        out = m.command("ps") or ""     # end (step 103).
        if "processes" not in out:
            break
        time.sleep(0.1)
    check("back to the shell: desk's programs end too",
          "processes" not in out and "desk" not in out, out)

    m.type_text("desk")
    m.press("ret")
    wait_pixel(m, 5, 5, D_DESKTOP)
    m.click(30, 752)
    slide(m, (100, 720), (250, 720), (250, 724))    # Shut Down, Power off.
    m.button(True)                      # (It acts as the button goes down:
    try:                                # there's no QEMU left for the up.)
        code = m.p.wait(timeout=10)
    except subprocess.TimeoutExpired:
        code = None
    check("start menu: Power off: QEMU stops", code == 0)


def soon(test):
    """test() is true within 3 seconds."""
    for _ in range(30):
        if test():
            return True
        time.sleep(0.1)
    return False


def leave_desk(m, start):
    """Start, Shut Down, Back to the shell (Ctrl-C is a key for desk's
    windows since step 105) -> what was printed until the prompt."""
    m.press("esc")                      # (A menu open: closed.)
    m.click(30, 752)
    slide(m, (100, 720), (250, 720), (250, 680))
    m.click(250, 680)
    return (m.wait_prompt(start) or b"").decode(errors="replace")


def slide(m, *points):
    """Move the pointer through these points, a pause at each: desk sees
    where the pointer is once a frame, and must see each."""
    for x, y in points:
        m.move(x, y)
        time.sleep(0.15)


def clock_shown(m, sans, t):
    """The taskbar's clock shows t's hours and minutes (t: UTC, and the
    zone's offset since step 167)."""
    text = time.strftime("%H:%M", time.gmtime(t))
    _, end = font_pixels(sans, 0, 0, text)
    return text_shown(m, sans, 954 + (66 - end) // 2, 747, text, D_BLACK)


def paddle_top(m, x, color):
    """Where a paddle's top is: the first pixel of its colour, going down
    its column from the court's top (or None)."""
    width, height, rgb = m.screenshot()
    for y in range(R_TOP, height):
        i = (y * width + x) * 3
        if tuple(rgb[i:i + 3]) == color:
            return y
    return None


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_screen_")
    try:
        image = os.path.join(tmp, "disk.img")
        escapes = os.path.join(tmp, "escapes.hob")
        open(escapes, "w").write(ESCAPES_HOB)
        crash = os.path.join(tmp, "crash.hob")
        open(crash, "w").write(CRASH_HOB)
        hang = os.path.join(tmp, "hang.hob")
        open(hang, "w").write(HANG_HOB)
        slow = os.path.join(tmp, "slow.hob")
        open(slow, "w").write(SLOW_HOB)
        pics = os.path.join(tmp, "pics.html")           # (Step 128.)
        open(pics, "w").write(PICS_HTML)
        accents = os.path.join(tmp, "accents.html")     # (Step 127.)
        open(accents, "w", encoding="utf-8").write(ACCENTS_HTML)
        numbers = os.path.join(tmp, "numbers.txt")
        open(numbers, "w").write("".join(f"line {i}\n" for i in range(1, 101)))
        big = os.path.join(tmp, "big.txt")             # (Step 134.)
        open(big, "w").write("".join(f"line {i}: {BIG_LINE}\n" for i in range(1, BIG_LINES + 1)))
        mkfs(image, [HELLO_TXT, HOBC, STD, SPIN, EDIT, SKETCH, RALLY, CAT, GFX, SANS, SANS_BOLD,
                     SANS_BIG, SANS_BOLD_BIG,
                     DESK, DATE, GREETER, CALCULATOR, EDITOR, PROCESSES, WINDOW, escapes,
                     TERMINAL, SH, ECHO, PS, CLEAR, FILES, LS, GREP, MKDIR, RM,
                     TALK, CHAT, VIEW, SERVE, INDEX_HTML, accents, crash, hang, slow, numbers, big,
                     PICTURES, pics, NOTIFY, CLOCK_PROGRAM, ZONE, AGENDA, DRIFT, TUNES]
                     + test_pictures_files(tmp))

        m = Machine(image, screen=True)
        serial = [l.rstrip() for l in (m.boot_text or "").replace("\r\n", "\n").split("\n")]
        screen = m.screen_text()
        shown = "\n".join(screen)
        banner = [i for i, l in enumerate(serial)
                  if l.startswith("hobby_os 0.11 - booted on hart ")]
        first = banner[0] if banner else 0     # (Any hart: step 47.)
        check("the boot messages, printed before the screen was set up",
              screen[1:len(serial) - first] == serial[first:-1]
              and "Screen: 1024 x 768 pixels (virtio-gpu)" in screen, shown)
        check("the prompt and the cursor's line", screen[len(serial) - first] == "hobby>", shown)

        out = m.command("cat hello.txt")
        screen = m.screen_text()
        check("a command and what it prints",
              "hobby> cat hello.txt" in screen and out.strip() in screen, "\n".join(screen))

        text = "".join(chr(c) for c in range(33, 127))
        m.command("echo " + quote(text[:47]))   # (On two lines: a line has
        m.command("echo " + quote(text[47:]))   # 85 characters.)
        screen = m.screen_text()
        check("every character of the font, read back",
              text[:47] in screen and text[47:] in screen, "\n".join(screen))
        font = read_font()
        check("94 different characters, and the space", len(font) == 95)

        m.command("cat numbers.txt")
        screen = m.screen_text()
        check("100 lines: the screen scrolls",
              screen[-2:] == ["line 100", "hobby>"] and screen[-42] == "line 60",
              "\n".join(screen))

        m.command("clear")
        screen = m.screen_text()
        check("clear: an empty screen and the prompt",
              screen[0] == "hobby>" and not any(screen[1:]), "\n".join(screen))

        out = m.command("hobc escapes.hob")
        m.command("escapes")
        cells = m.screen_cells()
        screen = ["".join(c for c, _ in line).rstrip() for line in cells]
        reversed_text = "".join(c for c, r in cells[6] if r)
        check("escapes: clear, cursor moves",
              screen[0] == "first line" and screen[4] == " " * 9 + "at row 5, column 10",
              "\n".join(screen))
        check("escapes: reverse video", screen[6] == " reversed  and not"
              and reversed_text == " reversed ", "\n".join(screen))
        check("escapes: clear to the end of the line", screen[8] == "gone", "\n".join(screen))
        m.command("clear")

        # The keyboard (step 32).
        check("the keyboard, found at boot",
              "Keyboard: QEMU Virtio Keyboard" in (m.boot_text or ""), m.boot_text or "")
        check("the mouse, found at boot",
              "Mouse: QEMU Virtio Tablet" in (m.boot_text or ""), m.boot_text or "")
        m.click(300, 300)               # Without a program on the screen:
        out = m.type_command("echo still")  # nothing happens.
        check("the mouse: the console ignores it", out == "still\n", out or "")
        text = "Hello, World! 1+2=3 (a_b) {x|y} ~`'\"<>?/\\;:[]@#$%^&*-"
        out = m.type_command("echo " + quote(text))
        screen = m.screen_text()
        check("typing a command: letters, Shift, symbols",
              out == text + "\n" and "hobby> echo " + quote(text) in screen, "\n".join(screen))

        m.type_text("echo tyop")
        for _ in range(3):
            m.press("backspace")
        out = m.type_command("ypo")
        check("Backspace", out == "typo\n", out or "")

        m.type_text("echo ")
        m.press("caps_lock")
        m.type_text("loud Quiet")       # (Shift with Caps Lock: lower case.)
        m.press("caps_lock")
        out = m.type_command(" end")
        check("Caps Lock", out == "LOUD qUIET end\n", out or "")

        start = len(m.out)
        m.type_text("spin")
        m.press("ret")
        time.sleep(0.5)
        m.press("ctrl", "c")
        out = (m.wait_prompt(start) or b"").decode(errors="replace")
        check("Ctrl-C stops a program", "^C" in out and "[exited" in out, out)

        m.type_text("edit note.txt")    # (The editor asks for the screen's
        m.press("ret")                  # size: the screen answers at once.)
        m.type_text("first ")
        time.sleep(0.2)                 # A second answer, from the serial
        m.p.stdin.write(b"\x1b[50;200R")   # terminal, comes late: ignored.
        m.p.stdin.flush()
        time.sleep(0.2)
        m.type_text("line")
        m.press("ret")
        m.type_text("second")
        m.press("up")
        m.press("end")
        m.type_text("!")
        m.press("down")
        m.press("home")
        m.type_text("> ")
        screen = m.screen_text()
        check("the editor: typing, arrows, Home, End",
              screen[:2] == ["first line!", "> second"], "\n".join(screen))
        check("the editor: the whole screen, 42 rows",
              screen[40].startswith(" note.txt [modified]")
              and screen[41].startswith("Ctrl-S: save"), "\n".join(screen))
        start = len(m.out)
        m.press("ctrl", "s")
        time.sleep(0.2)
        m.press("ctrl", "q")
        m.wait_prompt(start)
        out = m.type_command("cat note.txt")
        check("the editor: Ctrl-S saves, Ctrl-Q quits",
              out == "first line!\n> second", out or "")
        m.command("clear")

        # A program that draws (step 33).
        start = len(m.out)
        m.type_text("sketch")
        m.press("ret")
        check("sketch: a program takes the screen",
              wait_pixel(m, 5, 5, BAR) and pixel(m, PEN_X + 3, PEN_Y + 3) == BLUE
              and pixel(m, 100, 300) == PAPER)
        bar_text(m)
        m.key("right")                  # Held down: the pen moves, 3
        time.sleep(0.4)                 # pixels a frame, until it goes up.
        m.key("right", down=False)
        check("sketch: a key held down", wait_pixel(m, PEN_X + 30, PEN_Y + 3, BLUE))
        m.press("spc")
        check("sketch: Space, the next colour", wait_pixel(m, *SWATCH, RED))
        m.press("c")
        check("sketch: C clears the page", wait_pixel(m, PEN_X + 30, PEN_Y + 3, PAPER))

        # The mouse (step 91): sketch draws its pointer, and draws with it.
        m.move(300, 200)
        check("sketch: the mouse's pointer",
              wait_pixel(m, 301, 203, WHITE) and pixel(m, 300, 200) == BLACK)
        m.drag([(300, 200), (450, 200), (600, 200), (600, 350), (600, 500)])
        check("sketch: the left button held draws",
              wait_pixel(m, 450, 200, RED) and pixel(m, 600, 350) == RED
              and pixel(m, 450, 350) == PAPER)
        check("sketch: the pointer moves, what it covered comes back",
              wait_pixel(m, 601, 503, WHITE) and pixel(m, 305, 210) == PAPER)
        m.click(700, 600, "right")
        check("sketch: the right button, the next colour", wait_pixel(m, *SWATCH, GREEN))
        m.click(700, 600, "wheel-up")
        check("sketch: the wheel, the colour before", wait_pixel(m, *SWATCH, RED))
        m.click(200, 600)
        check("sketch: a click, a dot", wait_pixel(m, 198, 598, RED))   # (Beside the pointer.)

        # Shapes and fill (step 193).
        sans = read_hob_font(SANS)
        m.press("b")
        check("sketch: B, the box, said on the bar",
              soon(lambda: text_shown(m, sans, 1024 - 80, 14, "box", PAPER)))
        m.drag([(300, 250), (400, 300), (500, 350)])
        check("sketch: a box, from where the button went down to where it was let go",
              wait_pixel(m, 400, 250, RED) and pixel(m, 300, 300) == RED
              and pixel(m, 500, 300) == RED and pixel(m, 400, 350) == RED)
        check("sketch: where it was on the way, the page again",
              pixel(m, 400, 300) == PAPER and pixel(m, 350, 300) == PAPER)
        m.press("f")
        m.press("spc")
        m.click(400, 300)
        check("sketch: F, a fill: inside the box, not outside",
              wait_pixel(m, 350, 320, GREEN) and pixel(m, 450, 270) == GREEN
              and pixel(m, 400, 250) == RED and pixel(m, 700, 320) == PAPER)
        m.press("o")
        m.drag([(300, 450), (500, 550)])
        check("sketch: an oval, in the box the drag made",
              wait_pixel(m, 300, 500, GREEN) and pixel(m, 400, 450) == GREEN
              and pixel(m, 400, 550) == GREEN and pixel(m, 400, 500) == PAPER
              and pixel(m, 305, 455) == PAPER)
        m.press("l")
        m.drag([(650, 250), (750, 350)])
        check("sketch: a line", wait_pixel(m, 700, 300, GREEN) and pixel(m, 700, 250) == PAPER)
        m.press("b")
        m.move(800, 250)
        time.sleep(0.05)
        m.button(True)
        time.sleep(0.05)
        m.move(900, 350)
        check("sketch: a box, while the button is held", wait_pixel(m, 850, 250, GREEN))
        m.press("esc")
        check("sketch: Esc, the box drawn no more", wait_pixel(m, 850, 250, PAPER))
        m.button(False)
        m.press("p")
        m.press("esc")
        m.wait_prompt(start)
        screen = m.screen_text()
        check("sketch: Esc, and the shell's text is back",
              screen[:2] == ["hobby> sketch", "hobby>"], "\n".join(screen))
        out = m.type_command("echo keys")
        check("sketch: and the keys are characters again", out == "keys\n", out or "")

        start = len(m.out)
        m.type_text("sketch")
        m.press("ret")
        wait_pixel(m, 5, 5, BAR)
        m.press("ctrl", "c")
        out = (m.wait_prompt(start) or b"").decode(errors="replace")
        screen = m.screen_text()
        check("sketch: Ctrl-C stops it, and the text is back",
              "^C" in out and "^C" in screen and "[exited with code 255]" in screen,
              "\n".join(screen))

        out = m.command("sketch &")     # (On the serial port: the keys
        pid = re.search(r"pid (\d+)", out or "")   # go to sketch now.)
        wait_pixel(m, 5, 5, BAR)
        out = m.command("sketch")
        check("one program at a time has the screen",
              out == "sketch: no screen (make screen has one)\n[exited with code 1]\n", out or "")
        m.command("kill " + (pid.group(1) if pid else "?"))
        check("kill: the text is back too",
              wait_pixel(m, 5, 5, (0x10, 0x18, 0x20)), "\n".join(m.screen_text()))

        # The game (step 34).
        out = m.command("rally 0")
        check("rally: usage", "Usage: rally [points to win, 1 to 99]\n"
              "[exited with code 1]\n" in (out or ""), out or "")
        start = len(m.out)
        m.type_text("rally 1")          # (First to 1 point.)
        m.press("ret")
        check("rally: the title", wait_pixel(m, *R_TITLE_STOP, R_BALL))
        m.press("2")                    # Two players.
        check("rally: two players, the paddles in the middle",
              wait_pixel(m, 5, 5, R_BAND) and paddle_top(m, R_LEFT_X, R_LEFT) == R_MIDDLE
              and paddle_top(m, R_RIGHT_X, R_RIGHT) == R_MIDDLE)
        m.key("w")                      # Left: up, and stay there.
        time.sleep(0.8)
        check("rally: W moves the left paddle up",
              paddle_top(m, R_LEFT_X, R_LEFT) == R_TOP
              and paddle_top(m, R_RIGHT_X, R_RIGHT) == R_MIDDLE)
        over = False                    # Someone scores: the game's over.
        for _ in range(300):
            if pixel(m, 400, 428) == R_BAND:    # (The banner.)
                over = True
                break
            time.sleep(0.1)
        m.key("w", down=False)
        m.press("esc")
        out = (m.wait_prompt(start) or b"").decode(errors="replace")
        check("rally: a point, and the game is over",
              over and re.search(r"rally: (1 - 0, left|0 - 1, right) wins!", out), out)

        start = len(m.out)
        m.type_text("rally")
        m.press("ret")
        wait_pixel(m, *R_TITLE_STOP, R_BALL)
        m.press("1")                    # Against the computer: the ball
        moved = False                   # goes its way first.
        for _ in range(60):
            top = paddle_top(m, R_RIGHT_X, R_RIGHT)
            if top is not None and top != R_MIDDLE:
                moved = True
                break
            time.sleep(0.1)
        check("rally: the computer moves its paddle", moved)
        m.key("up")                     # One player: the arrows work too.
        time.sleep(0.8)
        m.key("up", down=False)
        check("rally: one player, with the arrows", paddle_top(m, R_LEFT_X, R_LEFT) == R_TOP)
        m.press("esc")
        m.wait_prompt(start)
        test_desk(m)
        test_calculator(m)
        test_editor(m)
        test_greeter(m)
        test_crashes(m)
        test_many(m)
        test_terminal(m)
        test_clipboard(m)
        test_files(m)
        test_rename_and_paste(m)
        test_files_search(m)
        test_scrollback(m)
        test_full_screen(m)
        test_build(m)
        test_editor_debug(m)
        test_file_dialogs(m)
        test_print_screen(m)
        test_notifications(m)
        test_clock(m)
        test_calendar(m)
        test_desktops(m)
        test_themes(m)
        test_settings(m)
        test_desktop_icons(m)
        test_drag_and_drop(m)
        test_several_files(m)
        test_trash(m)
        test_right_click(m)
        test_keys(m)
        test_wallpaper(m)
        test_task_manager(m)
        test_processes_further(m)
        test_cpu_graphs(m)
        test_bigger_text(m)
        test_about(m)
        test_big_file(m)
        test_heap_shrinks(m)
        test_chat_window(m)
        test_page_viewer(m)
        test_games_in_windows(m)
        test_drift(m)
        test_tunes(m)
        test_screensaver(m)
        test_editor_replace(m)
        test_editor_marks(m)
        test_pictures(m)
        test_memory_comes_back(m)
        test_start_menu(m)              # (It powers the machine off.)
        m.stop()

        m = Machine(image)
        check("no GPU: no screen",
              "Screen: none (make screen adds one)" in (m.boot_text or ""), m.boot_text or "")
        check("no keyboard: the serial port only",
              "Keyboard: none (make screen adds one)" in (m.boot_text or ""), m.boot_text or "")
        check("no mouse", "Mouse: none (make screen adds one)" in (m.boot_text or ""),
              m.boot_text or "")
        m.stop()
    finally:
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} screen and keyboard tests failed")
    print("All the screen and keyboard tests passed")


if __name__ == "__main__":
    main()
