#!/usr/bin/env python3
"""files.py - test file descriptors (step 35), in hobby_os.

    python3 tests/files.py          (make test runs it too)

This compiles the programs of tests/files/ with hobc, inside hobby_os, then
types into the shell and checks what they print. (tests/programs/files.hob,
which run.py runs, checks open, read, write and close themselves.) Here:

- reading the console (descriptor 0): a line at a time, with Backspace,
  Ctrl-D for the end, and a line longer than the program's buffer;
- a file a program leaves open is closed (and written) when it ends.
"""

import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS, HOBC, STD      # tools/machine.py

PROGRAMS = os.path.join(ROOT, "tests", "files")
CTRL_D = "\x04"

failed = 0


def check(name, ok, output=""):
    global failed
    if ok:
        print(f"ok   {name}")
    else:
        failed += 1
        print(f"FAIL {name}")
        if output:
            print("     got:\n" + "".join("     | " + l + "\n" for l in output.splitlines()))


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_files_")
    try:
        image = os.path.join(tmp, "disk.img")
        sources = sorted(os.path.join(PROGRAMS, f) for f in os.listdir(PROGRAMS)
                         if f.endswith(".hob"))
        cat = os.path.join(ROOT, "build", "user", "cat")   # a program since step 38
        subprocess.check_call([sys.executable, MKFS, "--new", image, HOBC, STD, cat] + sources,
                              stdout=subprocess.DEVNULL)
        m = Machine(image)
        for source in sources:
            name = os.path.basename(source)
            out = m.command("hobc " + name)
            if not (out or "").startswith("hobc: wrote "):
                check("compile " + name, False, out or "")

        # Step 35: the console, as descriptor 0.
        m.send("readin\r")
        m.expect(rb"readin\r\n")
        m.send("hello\r")
        out = m.expect(rb"\]")
        check("console: a line, when Enter is pressed",
              out == "hello\r\n[hello\r\n]", repr(out))
        m.send("0123456789abc\r")       # Longer than readin's 10 bytes:
        out = m.expect(rb"abc\r\n\]")   # two reads.
        check("console: a long line, in two reads",
              out.endswith("[0123456789][abc\r\n]"), repr(out))
        m.send("abx\x7fc\r")            # Backspace.
        out = m.expect(rb"abc\r\n\]")
        check("console: Backspace", out.endswith("[abc\r\n]"), repr(out))
        m.send("xy" + CTRL_D)           # Ctrl-D: what's there, without
        out = m.expect(rb"xy\]")        # Enter...
        check("console: Ctrl-D after some text", out.endswith("[xy]"), repr(out))
        m.send(CTRL_D)                  # ...and on its own: the end.
        out = m.expect(rb"<end>")
        check("console: Ctrl-D on its own, the end", out is not None, m.out.decode())
        m.wait_prompt(0)

        m.command("leave")
        out = m.command("cat left.txt")
        check("a file left open is closed when the program ends",
              out == "written, never closed\n", out or "")
        m.stop()
    finally:
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} file tests failed")
    print("All the file tests passed")


if __name__ == "__main__":
    main()
