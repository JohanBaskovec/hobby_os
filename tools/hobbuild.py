#!/usr/bin/env python3
"""hobbuild.py - compile a Hob program, INSIDE hobby_os.

    python3 tools/hobbuild.py user/edit.hob build/user/edit
    python3 tools/hobbuild.py user/tokens.hob build/user/tokens user/hob/lexer.hob
    python3 tools/hobbuild.py --hobc seed/hobc user/hobc.hob build/stage1/hobc user/hob/*.hob
                        (with another compiler: it goes on the disk as hobc)
    python3 tools/hobbuild.py -k src/dtb.hob build/dtb.s
                        (a part of the kernel: hobc -k writes dtb.s, step 30,
                        and dtb.inc, step 69: build/dtb.inc)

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
from machine import Machine, LAYOUT_ARGS, HOBC, MKFS, STD        # tools/machine.py


def main():
    args = sys.argv[1:]
    compiler = HOBC
    if args[:1] == ["--hobc"] and len(args) > 1:
        compiler, args = args[1], args[2:]
    kernel = args[:1] == ["-k"]
    if kernel:
        args = args[1:]
    if len(args) < 2 or not args[0].endswith(".hob"):
        sys.exit("Usage: hobbuild.py [--hobc COMPILER] [-k] SOURCE.hob OUTPUT [IMPORTED.hob...]")
    source, output, imported = args[0], args[1], args[2:]
    name = os.path.basename(source)[:-len(".hob")] + (".s" if kernel else "")
    tmp = tempfile.mkdtemp(prefix="hobbuild_")
    try:
        hobc = os.path.join(tmp, "hobc")
        shutil.copy(compiler, hobc)
        image = os.path.join(tmp, "disk.img")
        subprocess.check_call([sys.executable, MKFS, "--new"] + LAYOUT_ARGS + [image, hobc, STD, source] + imported,
                              stdout=subprocess.DEVNULL)
        m = Machine(image)
        out = m.command(("hobc -k " if kernel else "hobc ") + os.path.basename(source))
        m.stop()
        if out is None:
            sys.exit(f"{source}: hobc didn't answer (it hung, or crashed the OS)")
        if not re.search(rf"^hobc: wrote {re.escape(name)} \(\d+ bytes\)$", out, re.M):
            sys.stderr.write(re.sub(r"\[exited with code \d+\]\n", "", out))
            sys.exit(1)
        subprocess.check_call([sys.executable, MKFS, "--get", image, name, output],
                              stdout=subprocess.DEVNULL)
        if kernel:                      # NAME.inc too: its structures (step 69)
            inc = name[:-len(".s")] + ".inc"
            subprocess.check_call([sys.executable, MKFS, "--get", image, inc,
                                   output[:-len(".s")] + ".inc"], stdout=subprocess.DEVNULL)
        print("    " + out.strip())
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    main()
