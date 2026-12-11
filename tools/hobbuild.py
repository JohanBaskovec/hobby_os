#!/usr/bin/env python3
"""hobbuild.py - compile a Hob program, INSIDE hobby_os.

    python3 tools/hobbuild.py user/edit.hob build/user/edit
    python3 tools/hobbuild.py user/tokens.hob build/user/tokens user/hob/lexer.hob

This runs on your computer, but the compiling happens in hobby_os: the only
Hob compiler there is, hobc, is a hobby_os program. So this makes a small
disk with hobc, std.hob, the source and the files it imports on it, boots
hobby_os in QEMU, and
types into its shell, as you would:

    hobby> hobc edit.hob
    hobc: wrote edit (9876 bytes)

Then it copies the program hobc wrote out of the disk, to build/user/edit.
make builds the programs of user/*.hob this way (see the Makefile).
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from machine import Machine, HOBC, MKFS, STD        # tools/machine.py


def main():
    if len(sys.argv) < 3 or not sys.argv[1].endswith(".hob"):
        sys.exit("Usage: hobbuild.py SOURCE.hob OUTPUT [IMPORTED.hob...]")
    source, output, imported = sys.argv[1], sys.argv[2], sys.argv[3:]
    name = os.path.basename(source)[:-len(".hob")]
    tmp = tempfile.mkdtemp(prefix="hobbuild_")
    try:
        image = os.path.join(tmp, "disk.img")
        subprocess.check_call([sys.executable, MKFS, "--new", image, HOBC, STD, source] + imported,
                              stdout=subprocess.DEVNULL)
        m = Machine(image)
        out = m.command(f"hobc {name}.hob")
        m.stop()
        if out is None:
            sys.exit(f"{source}: hobc didn't answer (it hung, or crashed the OS)")
        if not re.search(rf"^hobc: wrote {re.escape(name)} \(\d+ bytes\)$", out, re.M):
            sys.stderr.write(re.sub(r"\[exited with code \d+\]\n", "", out))
            sys.exit(1)
        subprocess.check_call([sys.executable, MKFS, "--get", image, name, output],
                              stdout=subprocess.DEVNULL)
        print("    " + out.strip())
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    main()
