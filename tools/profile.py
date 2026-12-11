#!/usr/bin/env python3
"""profile.py - where does a Hob program spend its time?

    python3 tools/profile.py PROGRAM.hob "COMMAND" [FILE...]

For example, hobc compiling itself:

    python3 tools/profile.py user/hobc.hob "hobc hobc.hob" user/hobc.hob user/hob/*.hob

It boots hobby_os on a disk with the program (build/user/PROGRAM, as make
built it), std.hob and the FILEs, and types COMMAND. While the command
runs, it stops QEMU again and again, through its "monitor" (QEMU's own
command line, on a socket), and asks for the processor's registers: where
is pc, the instruction being run? Each answer is a SAMPLE. A function that
runs for 30% of the time is where pc is in about 30% of the samples.

That's a "sampling profiler", the way most profilers work. The samples are
taken every millisecond or so of your computer's time, not of the virtual
machine's, so the numbers are approximate: run it twice, and they move by
a few percent. Good enough to see where the time goes.

A sample's pc is turned into a function's name: every function hobc writes
starts with the same four instructions (its prologue), and hobc writes the
functions in order: the files in the order it reads them (the program, then
its imports, as it meets them), the functions of each file from top to
bottom. Samples outside the program are the kernel's: system calls,
waiting for the disk.
"""

import bisect
import collections
import os
import re
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS, STD          # tools/machine.py

LOAD_ADDRESS = 0x40000000                       # where programs are loaded
PROLOGUE = [0xff010113, 0x00113423, 0x00813023, 0x00010413]
# addi sp, sp, -16; sd ra, 8(sp); sd s0, 0(sp); addi s0, sp, 0
SEARCH = ["user", "user/hob", "disk"]           # where imports are found


def function_names(source):
    """The program's functions' names, in the order hobc writes them."""
    files = [os.path.basename(source)]
    dirs = [os.path.dirname(os.path.abspath(source))] + [os.path.join(ROOT, d) for d in SEARCH]
    names = []
    for name in files:                          # (The list grows as it goes.)
        path = next((os.path.join(d, name) for d in dirs
                     if os.path.exists(os.path.join(d, name))), None)
        if path is None:
            sys.exit(f"can't find {name}")
        text = open(path).read()
        for imported in re.findall(r'^import "(\w+)";', text, re.M):
            if imported + ".hob" not in files:
                files.append(imported + ".hob")
        names += re.findall(r"^fn (\w+)", text, re.M)
    return names


def function_starts(code):
    """The positions of the prologues in the program."""
    words = [struct.unpack_from("<I", code, i)[0] for i in range(0, len(code) - 3, 4)]
    return [i * 4 for i in range(len(words) - 3) if words[i:i + 4] == PROLOGUE]


def sample(image, command):
    """Run the command, sampling pc. -> (what it printed, the pcs)"""
    tmp = tempfile.mkdtemp(prefix="hobprof_")
    path = os.path.join(tmp, "monitor")
    m = Machine(image, ["-monitor", f"unix:{path},server,nowait"])
    monitor = socket.socket(socket.AF_UNIX)
    monitor.connect(path)

    def answer():                               # read up to the next prompt
        data = b""
        while not data.endswith(b"(qemu) "):
            data += monitor.recv(65536)
        return data.decode(errors="replace")

    answer()
    result = {}
    t = threading.Thread(target=lambda: result.update(out=m.command(command)))
    t.start()
    pcs = []
    while t.is_alive():
        monitor.sendall(b"info registers\n")
        found = re.search(r"\bpc\s+([0-9a-f]+)", answer())
        if found:
            pcs.append(int(found.group(1), 16))
        time.sleep(0.001)
    t.join()
    m.stop()
    return result.get("out"), pcs


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__.strip().split("\n\n")[1])
    source, command, files = sys.argv[1], sys.argv[2], sys.argv[3:]
    program = os.path.join(ROOT, "build", "user", os.path.basename(source)[:-4])
    code = open(program, "rb").read()
    names = function_names(source)
    starts = function_starts(code)
    if len(names) != len(starts):
        sys.exit(f"{len(starts)} functions in {program}, {len(names)} in the sources: rebuild it?")

    with tempfile.TemporaryDirectory() as tmp:
        image = os.path.join(tmp, "disk.img")
        subprocess.check_call([sys.executable, MKFS, "--new", image, program, STD] + files,
                              stdout=subprocess.DEVNULL)
        out, pcs = sample(image, command)
    print(out if out is not None else "(no answer)")

    counts = collections.Counter()
    for pc in pcs:
        offset = pc - LOAD_ADDRESS
        if 0 <= offset < len(code) and offset >= starts[0]:
            counts[names[bisect.bisect_right(starts, offset) - 1]] += 1
        elif 0 <= offset < len(code):
            counts["(the runtime)"] += 1
        else:
            counts["(the kernel)"] += 1
    print(f"{len(pcs)} samples")
    for name, n in counts.most_common(15):
        print(f"{100 * n / len(pcs):5.1f}%  {name}")


if __name__ == "__main__":
    main()
