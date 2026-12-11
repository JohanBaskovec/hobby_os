#!/usr/bin/env python3
"""screen.py - test the screen (step 31) and the keyboard (step 32).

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
- a kernel without a GPU or a keyboard: "Screen: none", "Keyboard: none".
"""

import os
import re
import subprocess
import sys
import tempfile
import shutil
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS, HOBC, STD, read_font     # tools/machine.py

HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")
SPIN = os.path.join(ROOT, "build", "user", "spin")
EDIT = os.path.join(ROOT, "build", "user", "edit")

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

failed = 0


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


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_screen_")
    try:
        image = os.path.join(tmp, "disk.img")
        escapes = os.path.join(tmp, "escapes.hob")
        open(escapes, "w").write(ESCAPES_HOB)
        numbers = os.path.join(tmp, "numbers.txt")
        open(numbers, "w").write("".join(f"line {i}\n" for i in range(1, 101)))
        mkfs(image, [HELLO_TXT, HOBC, STD, SPIN, EDIT, escapes, numbers])

        m = Machine(image, screen=True)
        serial = [l.rstrip() for l in (m.boot_text or "").replace("\r\n", "\n").split("\n")]
        screen = m.screen_text()
        shown = "\n".join(screen)
        first = serial.index("hobby_os 0.11 - booted on hart 0") if \
            "hobby_os 0.11 - booted on hart 0" in serial else 0
        check("the boot messages, printed before the screen was set up",
              screen[1:len(serial) - first] == serial[first:-1]
              and "Screen: 1024 x 768 pixels (virtio-gpu)" in screen, shown)
        check("the prompt and the cursor's line", screen[len(serial) - first] == "hobby>", shown)

        out = m.command("cat hello.txt")
        screen = m.screen_text()
        check("a command and what it prints",
              "hobby> cat hello.txt" in screen and out.strip() in screen, "\n".join(screen))

        text = "".join(chr(c) for c in range(33, 127))
        m.command("echo " + text[:47])          # (On two lines: a line has
        m.command("echo " + text[47:])          # 85 characters.)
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
        text = "Hello, World! 1+2=3 (a_b) {x|y} ~`'\"<>?/\\;:[]@#$%^&*-"
        out = m.type_command("echo " + text)
        screen = m.screen_text()
        check("typing a command: letters, Shift, symbols",
              out == text + "\n" and "hobby> echo " + text in screen, "\n".join(screen))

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
        m.stop()

        m = Machine(image)
        check("no GPU: no screen",
              "Screen: none (make screen adds one)" in (m.boot_text or ""), m.boot_text or "")
        check("no keyboard: the serial port only",
              "Keyboard: none (make screen adds one)" in (m.boot_text or ""), m.boot_text or "")
        m.stop()
    finally:
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} screen and keyboard tests failed")
    print("All the screen and keyboard tests passed")


if __name__ == "__main__":
    main()
