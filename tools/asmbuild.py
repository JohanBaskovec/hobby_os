#!/usr/bin/env python3
"""asmbuild.py - assemble a program, INSIDE hobby_os.

    python3 tools/asmbuild.py build/user/evil user/lib.s user/evil.s

The assembler, asm, is a hobby_os program (user/asm.hob). So, as
hobbuild.py does for hobc, this makes a small disk with asm and the .s
files on it, boots hobby_os in QEMU, types into its shell:

    hobby> asm evil lib.s evil.s
    asm: wrote evil (1065 bytes)

and copies the program out of the disk, to build/user/evil.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from machine import Machine, MKFS, ROOT     # tools/machine.py

ASM = os.path.join(ROOT, "build", "user", "asm")
USER_LD = os.path.join(ROOT, "user", "user.ld")    # where asm puts what


def main():
    args = sys.argv[1:]
    if len(args) < 2 or not all(a.endswith(".s") for a in args[1:]):
        sys.exit("Usage: asmbuild.py OUTPUT FILE.s...")
    output, sources = args[0], args[1:]
    name = os.path.basename(output)
    tmp = tempfile.mkdtemp(prefix="asmbuild_")
    try:
        image = os.path.join(tmp, "disk.img")
        subprocess.check_call([sys.executable, MKFS, "--new", image, ASM, USER_LD] + sources,
                              stdout=subprocess.DEVNULL)
        m = Machine(image)
        files = " ".join(os.path.basename(s) for s in sources)
        out = m.command(f"asm {name} {files}")
        m.stop()
        if out is None:
            sys.exit(f"{output}: asm didn't answer (it hung, or crashed the OS)")
        if not re.search(rf"^asm: wrote {re.escape(name)} \(\d+ bytes\)$", out, re.M):
            sys.stderr.write(re.sub(r"\[exited with code \d+\]\n", "", out))
            sys.exit(1)
        subprocess.check_call([sys.executable, MKFS, "--get", image, name, output],
                              stdout=subprocess.DEVNULL)
        print("    " + out.strip())
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    main()
