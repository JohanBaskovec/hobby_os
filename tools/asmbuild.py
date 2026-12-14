#!/usr/bin/env python3
"""asmbuild.py - assemble a program, or the kernel, INSIDE hobby_os.

    python3 tools/asmbuild.py build/user/evil user/lib.s user/evil.s
    python3 tools/asmbuild.py build/kernel @src/kernel.args

The assembler, asm, is a hobby_os program (user/asm.hob). So, as
hobbuild.py does for hobc, this makes a small disk with asm and the files
on it, boots hobby_os in QEMU, types into its shell:

    hobby> asm evil lib.s evil.s
    asm: wrote evil (1065 bytes)

and copies the program out of the disk, to build/user/evil.

With @FILE, the arguments are in FILE, as for asm (src/kernel.args: "-T
linker.ld -march=rv64imac kernel kernel.s trap.s..."). The disk then gets FILE, the
linker script and the .s files it names, and the .inc files next to them;
the shell runs "asm @kernel.args". A .s file that isn't next to FILE is
taken from build/: dtb.s, which hobc -k writes from src/dtb.hob (step 30),
with its .inc (step 69).

The kernel that runs is build/kernel, or the one HOBBY_KERNEL names (see
tools/machine.py): make builds with seed/kernel.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from machine import Machine, LAYOUT_ARGS, MKFS, ROOT     # tools/machine.py

ASM = os.path.join(ROOT, "build", "user", "asm")
USER_LD = os.path.join(ROOT, "user", "user.ld")    # where asm puts what


def beside_or_built(folder, name):
    """folder/name, or build/name if it isn't there: a file made by the
    build (build/dtb.s, written by hobc -k from src/dtb.hob)."""
    path = os.path.join(folder, name)
    built = os.path.join(ROOT, "build", name)
    return path if os.path.exists(path) or not os.path.exists(built) else built


def main():
    args = sys.argv[1:]
    if len(args) == 2 and args[1].startswith("@"):
        output, args_file = args[0], args[1][1:]
        folder = os.path.dirname(args_file)
        words = re.sub(r"#.*", "", open(args_file).read()).split()
        script = words[words.index("-T") + 1] if "-T" in words else None
        names = [w for i, w in enumerate(words) if not w.startswith("-")
                 and (i == 0 or words[i - 1] != "-T")]     # (not -T x.ld, -march=)
        name = names[0]
        files = [args_file] + [beside_or_built(folder, w) for w in names[1:]]
        files += [os.path.join(folder, f) for f in sorted(os.listdir(folder)) if f.endswith(".inc")]
        files += [f[:-len(".s")] + ".inc" for f in files     # hobc -k's .inc
                  if f.endswith(".s") and os.path.dirname(f) != folder      # (step 69)
                  and os.path.exists(f[:-len(".s")] + ".inc")]
        if script:
            files.append(os.path.join(folder, script))
        command = "asm @" + os.path.basename(args_file)
    elif len(args) >= 2 and all(a.endswith(".s") for a in args[1:]):
        output, sources = args[0], args[1:]
        name = os.path.basename(output)
        files = sources
        command = f"asm {name} " + " ".join(os.path.basename(s) for s in sources)
    else:
        sys.exit("Usage: asmbuild.py OUTPUT FILE.s...  or  asmbuild.py OUTPUT @ARGUMENTS")
    tmp = tempfile.mkdtemp(prefix="asmbuild_")
    try:
        image = os.path.join(tmp, "disk.img")
        subprocess.check_call([sys.executable, MKFS, "--new"] + LAYOUT_ARGS + [image, ASM, USER_LD] + files,
                              stdout=subprocess.DEVNULL)
        m = Machine(image)
        out = m.command(command)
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
