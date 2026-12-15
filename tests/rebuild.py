#!/usr/bin/env python3
"""rebuild.py - hobby_os makes itself, with mk and disk/Mkfile (step 123),
and from the desktop (step 124).

    python3 tests/rebuild.py FILE...

FILE... are what make newdisk puts on a disk (the Makefile passes them:
NEWDISK_FILES). On that disk, "mk" makes everything inside hobby_os: the
kernel from its sources, hobc from its own (twice: hobc2, then hobc3),
every program. Each must come out the same bytes as the one made outside,
by the Makefile. Then "mk" has nothing to do, and a change to one of the
kernel's files makes only what it must.

Then from the desktop (step 124): the Editor changes the kernel's
banner; Make (F7) runs mk, which stops on an error put in another file,
opened at its line; fixed, Make again, a new kernel; Start, Shut Down,
Restart: the boot loader starts it, and it says the new banner.
"""

import os
import re
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import machine                          # tools/machine.py
from machine import Machine, MKFS, KERNEL, read_hob_font
import mkfile                           # tools/mkfile.py
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from screen import (open_program, editor_status, text_shown, wait_pixel, slide,  # tests/
                    until, SANS, SANS_BOLD, D_DESKTOP, D_WHITE)                   # screen.py

LOADER = os.path.join(ROOT, "build", "boot")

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

        make_and_restart(files, tmp)

    if failed:
        sys.exit(f"{failed} failed")
    print("all passed")


def make_and_restart(files, tmp):
    """From the desktop (step 124): Make in the Editor, then Restart."""
    print("-- make and restart, from the desktop")
    image = os.path.join(tmp, "desk.img")
    subprocess.check_call([sys.executable, MKFS, "--new", image] + files,
                          stdout=subprocess.DEVNULL)
    sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
    m = Machine(image, screen=True, boot=LOADER)
    try:
        out = m.command("mk") or ""     # Everything made once: from now on,
        check("mk: everything, first", "mk: " in out, False)    # what changed.
        m.command("echo oops >> traps.hob")     # A mistake in another file.
        start = len(m.out)
        m.type_text("desk")
        m.press("ret")
        wait_pixel(m, 5, 5, D_DESKTOP)
        open_program(m, "Editor")       # Its window, then its Open window,
        until(lambda: text_shown(m, bold, 127, 86, "Untitled - Editor", D_WHITE), 10)
        m.press("ctrl", "o")            # before typing (keys typed earlier
        time.sleep(1)                   # were lost, once).
        m.type_text("kernel.s")
        m.press("ret")
        check("the Editor: kernel.s opened", until(lambda: editor_status(
            m, sans, "Opened kernel.s", None), 10), True)
        m.press("ctrl", "f")            # The banner: "hobby_os 0.11 - booted..."
        m.type_text("0.11 -")
        m.press("ret")
        time.sleep(0.5)                 # (Found: then the Editor takes keys.)
        m.type_text("0.11, made by itself -")   # (In place of what's found.)
        m.press("f7")                   # Make: saved, then mk.
        lines = open(os.path.join(ROOT, "src", "traps.hob")).read().count("\n") + 1
        check("Make: mk stops on hobc's error in traps.hob, opened there",
              until(lambda: editor_status(m, sans, "Error 1 of 1: error:", f"Ln {lines}, Col 1")
                    and text_shown(m, bold, 127, 86, "traps.hob - Editor", D_WHITE), 120), True)
        m.press("shift", "end")         # "oops", gone.
        m.press("backspace")
        m.press("ctrl", "s")
        m.press("f7")
        check("Make again: a new kernel, and what to do with it",
              until(lambda: editor_status(
                  m, sans, "A new kernel: Restart to start it (Start, Shut Down)", None), 120), True)
        m.click(30, 752)                # Start, Shut Down, Restart.
        slide(m, (100, 720), (250, 720), (250, 702))
        m.click(250, 702)
        out = (m.wait_prompt(start) or b"").decode(errors="replace")
        size = len(get(image, "kernel", tmp) or b"")
        check("Restart: the boot loader loads the new kernel",
              f"Loading kernel ({size} bytes)" in out and size > 0, True)
        check("...and it says so", "hobby_os 0.11, made by itself - booted on hart" in out, True)
        if failed:
            print(out[-800:])
        out = m.command("check") or ""
        check("...and the disk is whole", out.splitlines()[-1:], ["check: no problems"])
    finally:
        m.stop()


if __name__ == "__main__":
    main()
