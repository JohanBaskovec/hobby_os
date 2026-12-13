#!/usr/bin/env python3
"""sleeps.py - test the disk that sleeps, and the file system's lock (step 51).

    python3 tests/sleeps.py         (make test runs it too)

This boots hobby_os on a disk with big files: big1 and big2 the same 640
KiB of random bytes, more than the block cache holds together (so cmp
reads them from the disk, every time), and mid1 to mid3, 160 KiB each,
mid3 differing from mid1 in one byte. And checks that:

- on one hart, a program reading the disk doesn't keep the hart: bench
  cmp big1 big2 shows it busy far less than all the time (until step 50:
  99%). The hart waits for the disk with nothing to do;
- ...so a program that computes gets that time: with burn running, cmp
  takes hardly longer than alone. The process the disk wakes up runs at
  once (trap.s), not at burn's next tick: cmp would take 5 times longer;
- on four harts, programs that use the disk at the same time: three cp in
  the background and a cmp. Each gets the file system's lock in turn, and
  the copies are right: compared by cmp in hobby_os, and read on this
  computer;
- a program killed while it uses the disk gives the lock back: the files
  are still there, written and read afterwards;
- a pipe from a file: cat holds the lock while it reads, wc doesn't wait
  for it (it waits for the pipe): no deadlock.

(The other tests cover the rest: since step 51 every read and write of the
disk checks that its process holds the lock, and stops the kernel if not.
Every test that touches a file is a test of that.)
"""

import os
import random
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, KERNEL, MKFS      # tools/machine.py

PROGRAMS = [os.path.join(ROOT, "build", "user", p)
            for p in ("hello", "wc", "cmp", "cat", "cp", "burn", "bench", "time")]
HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")
BIG = 640 * 1024
MID = 160 * 1024
CHANGED = 150000                        # The byte of mid3 that differs

failed = 0


def check(name, ok, output=""):
    global failed
    if ok:
        print(f"ok   {name}")
    else:
        failed += 1
        print(f"FAIL {name}")
        if output:
            print("     " + str(output).replace("\n", "\n     "))


def seconds(out):
    """time's line -> its milliseconds, or None."""
    found = re.search(r"^time: (\d+)\.(\d{3}) s$", out or "", re.M)
    return int(found.group(1)) * 1000 + int(found.group(2)) if found else None


def one_hart(image):
    print("-- 1 hart: the disk and a program that computes")
    m = Machine(image, qemu_args=["-smp", "1"])
    try:
        for attempt in (1, 2):
            out = m.command("bench cmp big1 big2") or ""
            row = re.search(r"^ +1  \d+\.\d{3} s +1\.00 +(\d+)% +\d+%$", out, re.M)
            if row and int(row.group(1)) < 70 or attempt == 2:
                break
            print("     (once more: the computer may have been busy)")
        check("  bench cmp big1 big2: the same", out.startswith(f"the same ({BIG} bytes)\n"), out)
        check("  ...the hart busy less than 70% of the time (step 50: 99%)",
              row and int(row.group(1)) < 70, out)

        for attempt in (1, 2):
            out = m.command("time cmp big1 big2")
            alone = seconds(out)
            check("  time cmp big1 big2, alone", alone, out)
            out = m.command("burn 20000000 > burn.txt &") or ""
            found = re.match(r"\[started in the background: pid (\d+)\]\n$", out)
            check("  burn in the background", found, out)
            out = m.command("time cmp big1 big2")
            beside = seconds(out)
            check("  time cmp big1 big2, burn computing beside it",
                  out.startswith(f"the same ({BIG} bytes)\n") and beside, out)
            if found:
                m.command("kill " + found.group(1))
                m.expect(rb"exited with code -?\d+\]\r\n")
            if alone and beside and beside < 3 * alone or attempt == 2:
                break
            print(f"     (once more: {alone} ms, then {beside} ms; the computer may have been busy)")
        check(f"  ...hardly longer: {beside} ms, alone {alone} ms (less than 3 times)",
              alone and beside and beside < 3 * alone)
        out = m.command("hello")
        check("  a program after that", (out or "").startswith("Hello"), out)
    finally:
        m.stop()


def wait_alone(m):
    """Wait until the shell is the only process left -> True."""
    for _ in range(100):
        out = m.command("ps") or ""
        rest = [line for line in out.splitlines()
                if line and not line.startswith("[") and "PID" not in line]
        if len(rest) == 1 and "shell (kernel)" in rest[0]:
            return True
    return False


def four_harts(image):
    print("-- 4 harts: several programs on the disk at once")
    m = Machine(image, qemu_args=["-smp", "4"])
    try:
        for n in (1, 2, 3):
            out = m.command(f"cp mid{n} copy{n} &") or ""
            check(f"  cp mid{n} copy{n} &",      # (An earlier copy may end
                  "[started in the background" in out, out)     # meanwhile.)
        out = m.command("cmp big1 big2")
        check("  cmp big1 big2 meanwhile: the same",          # (The copies' messages
              (out or "").endswith(f"the same ({BIG} bytes)\n"), out)   # may come between.)
        check("  ...the three copies end", wait_alone(m), m.out[-2000:])
        for n in (1, 2, 3):
            out = m.command(f"cmp mid{n} copy{n}")
            check(f"  cmp mid{n} copy{n}: the same", out == f"the same ({MID} bytes)\n", out)
        out = m.command("cmp copy1 copy3")
        check(f"  cmp copy1 copy3: they differ at byte {CHANGED}",
              out == f"they differ at byte {CHANGED}\n[exited with code 1]\n", out)

        print("-- killed while it uses the disk")
        out = m.command("cp big1 killed &") or ""
        found = re.match(r"\[started in the background: pid (\d+)\]\n$", out)
        check("  cp big1 killed &", found, out)
        if found:
            m.command("kill " + found.group(1))
        check("  ...it ends", wait_alone(m), m.out[-2000:])
        m.command("rm killed")              # (If it got that far.)
        m.command("write after.txt the lock was given back")
        out = m.command("cat after.txt")
        check("  a file written and read after it", out == "the lock was given back\n", out)
        out = m.command("cmp mid1 copy1")
        check("  cmp mid1 copy1: still the same", out == f"the same ({MID} bytes)\n", out)

        print("-- a pipe from a file")
        out = m.command("cat big1 | wc")
        check("  cat big1 | wc: all of it", (out or "").endswith(f" {BIG} bytes\n"), out)
    finally:
        m.stop()


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_sleeps_")
    try:
        rng = random.Random(51)
        big = bytes(rng.getrandbits(8) for _ in range(BIG))
        mid = bytes(rng.getrandbits(8) for _ in range(MID))
        changed = bytearray(mid)
        changed[CHANGED] ^= 0xff
        files = {"big1": big, "big2": big, "mid1": mid, "mid2": mid, "mid3": bytes(changed)}
        for name, content in files.items():
            with open(os.path.join(tmp, name), "wb") as f:
                f.write(content)
        image = os.path.join(tmp, "disk.img")
        subprocess.check_call([sys.executable, MKFS, "--new", image, HELLO_TXT] + PROGRAMS
                              + [os.path.join(tmp, n) for n in files],
                              stdout=subprocess.DEVNULL)
        one_hart(image)
        four_harts(image)

        # The disk itself, read here: the copies are there.
        for n, content in ((2, mid), (3, bytes(changed))):
            got = os.path.join(tmp, f"copy{n}.got")
            subprocess.check_call([sys.executable, MKFS, "--get", image, f"copy{n}", got],
                                  stdout=subprocess.DEVNULL)
            with open(got, "rb") as f:
                check(f"disk.img, read on this computer: copy{n} is mid{n}", f.read() == content)
    finally:
        shutil.rmtree(tmp)
    print("all passed" if failed == 0 else f"{failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
