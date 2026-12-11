#!/usr/bin/env python3
"""screen.py - test the screen (step 31), in hobby_os.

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
- a kernel without a GPU: "Screen: none".
"""

import os
import re
import subprocess
import sys
import tempfile
import shutil

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS, HOBC, STD, read_font     # tools/machine.py

HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")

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
        mkfs(image, [HELLO_TXT, HOBC, STD, escapes, numbers])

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
        m.stop()

        m = Machine(image)
        check("no GPU: no screen",
              "Screen: none (make screen adds one)" in (m.boot_text or ""), m.boot_text or "")
        m.stop()
    finally:
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} screen tests failed")
    print("All the screen tests passed")


if __name__ == "__main__":
    main()
