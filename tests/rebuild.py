#!/usr/bin/env python3
"""rebuild.py - hobby_os makes itself, with mk and disk/Mkfile (step 123).

    python3 tests/rebuild.py FILE...

FILE... are what make newdisk puts on a disk (the Makefile passes them:
NEWDISK_FILES). On that disk, "mk" makes everything inside hobby_os: the
kernel from its sources, hobc from its own (twice: hobc2, then hobc3),
every program. Each must come out the same bytes as the one made outside,
by the Makefile. Then "mk" has nothing to do, and a change to one of the
kernel's files makes only what it must.
"""

import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import machine                          # tools/machine.py
from machine import Machine, MKFS, KERNEL
import mkfile                           # tools/mkfile.py

BUILD = os.path.join(ROOT, "build", "user")
failed = 0


def check(name, got, expected):
    global failed
    if got == expected:
        print("ok  ", name)
    else:
        failed += 1
        print("FAIL", name)
        print("     expected:", repr(expected)[:300])
        print("     got:     ", repr(got)[:300])


def get(image, name, tmp):
    """A file of the disk, its bytes (None if it isn't there)."""
    out = os.path.join(tmp, "got")
    if subprocess.run([sys.executable, MKFS, "--get", image, name, out],
                      capture_output=True).returncode != 0:
        return None
    return open(out, "rb").read()


def main():
    files = sys.argv[1:]
    if not files:
        sys.exit("usage: rebuild.py FILE... (make test passes them)")
    machine.TIMEOUT = 600               # mk makes everything: 20 seconds here.

    # disk/Mkfile says what the Makefile says.
    text = mkfile.mkfile()
    check("disk/Mkfile is up to date (python3 tools/mkfile.py writes it)",
          open(os.path.join(ROOT, "disk", "Mkfile")).read() == text, True)
    programs = mkfile.make_variable("HOB_PROGS") + mkfile.make_variable("ASM_PROGS")

    with tempfile.TemporaryDirectory() as tmp:
        image = os.path.join(tmp, "disk.img")
        subprocess.check_call([sys.executable, MKFS, "--new", image] + files,
                              stdout=subprocess.DEVNULL)
        m = Machine(image)
        try:
            out = m.command("mk -n") or ""
            lines = out.splitlines()
            parts = mkfile.kernel_parts()
            check("mk -n: hobc -k for each part of the kernel first",
                  sorted(lines[:len(parts)]), [f"hobc -k {p}.hob" for p in parts])
            check("mk -n: then the kernel", lines[len(parts):len(parts) + 1],
                  ["asm @kernel.args"])
            check("mk -n: then all of it, one command a line",
                  len(lines), len(parts) + 1 + 3 + len(programs))
            out = m.command("mk") or ""
            check("mk: everything, no failure", "mk: " in out, False)
            if "mk: " in out:
                print(out[-2000:])
            check("mk: hobc3 is hobc2", "the same (" in out, True)
            out = m.command("mk")
            check("mk again: nothing to do", out, "mk: nothing to do\n")

            # A comment in a part of the kernel: its .s is made again, into
            # the same bytes (comments don't reach the assembly), and the
            # kernel isn't.
            m.command("echo // a comment >> spawn.hob")
            out = m.command("mk")
            check("a comment in spawn.hob: spawn.s made again, and that's all",
                  re.fullmatch(r"hobc -k spawn\.hob\n"
                               r"hobc: wrote spawn\.s \(\d+ bytes\)\n"
                               r"hobc: wrote spawn\.inc \(\d+ bytes\)\n", out or "") is not None,
                  True)
            out = m.command("mk")
            check("...and then nothing to do", out, "mk: nothing to do\n")
        finally:
            m.stop()

        # The same bytes as outside.
        check("the kernel made inside is build/kernel",
              get(image, "kernel", tmp) == open(KERNEL, "rb").read(), True)
        hobc = open(os.path.join(BUILD, "hobc"), "rb").read()
        check("hobc2 is build/user/hobc", get(image, "hobc2", tmp) == hobc, True)
        check("hobc3 is build/user/hobc", get(image, "hobc3", tmp) == hobc, True)
        different = [p for p in programs
                     if get(image, p, tmp) != open(os.path.join(BUILD, p), "rb").read()]
        check(f"the {len(programs)} programs made inside are build/user's", different, [])

    if failed:
        sys.exit(f"{failed} failed")
    print("all passed")


if __name__ == "__main__":
    main()
