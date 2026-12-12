#!/usr/bin/env python3
"""harts.py - test the other processor cores, the harts (step 47).

    python3 tests/harts.py          (make test runs it too)

This boots hobby_os on boards of 1, 2, 4 and 8 harts (QEMU's -smp), and
checks that:

- the kernel starts the other harts, and they park: the boot message and
  the shell's "harts" say how many, which one booted, which one runs the
  shell (the PLIC sends the devices' interrupts to the boot hart, whichever
  it is);
- "race": every hart adds to one counter, at the same time. Plainly,
  additions may be lost (with one hart, none is); with the spinlock and
  with amoadd.d, none is. Each parked hart did one job per way;
- tp, which tells the kernel which hart it runs on, survives a program
  that writes nonsense into it ("evil 5"), and the program gets its own
  value back;
- the programs and the shell's pipes work as before;
- with 4 harts, through the boot loader too;
- the firmware starts the kernel on any hart, hart 0 or not: we boot until
  it's another one, and the disk (its interrupts) still works.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, KERNEL, MKFS      # tools/machine.py

BOOT = os.path.join(ROOT, "build", "boot")
PROGRAMS = [os.path.join(ROOT, "build", "user", p) for p in ("hello", "wc", "evil")]
HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")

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


def race(m, harts, count):
    """Run race, check its three lines. Returns the lost additions."""
    out = m.command(f"race {count}")
    total = harts * count
    first = (f"{harts} harts, each adds 1 to a counter {count} times: "
             f"it should reach {total}.\n")
    check(f"  race {count}: the title", out.startswith(first), out)
    lines = out[len(first):].splitlines()
    ways = {}
    for line in lines:
        found = re.match(r"  (.*?): +(\d+)(?: \((\d+) lost\))?, (\d+) ms$", line)
        if found:
            ways[found.group(1)] = (int(found.group(2)), int(found.group(3) or 0))
    check("  ...three ways", list(ways) == ["without a lock", "with a spinlock", "with amoadd.d"],
          out)
    if len(ways) != 3:
        return 0
    plain, lost = ways["without a lock"]
    check("  ...without a lock: what's left plus what's lost is the total",
          plain + lost == total and 0 < plain <= total, out)
    check("  ...with a spinlock: nothing lost", ways["with a spinlock"] == (total, 0), out)
    check("  ...with amoadd.d: nothing lost", ways["with amoadd.d"] == (total, 0), out)
    return lost


def board(tmp, harts, loader=False):
    print(f"-- {harts} hart{'s' if harts > 1 else ''}{', through the loader' if loader else ''}")
    image = os.path.join(tmp, f"disk{harts}.img")
    subprocess.check_call([sys.executable, MKFS, "--new", image, HELLO_TXT, KERNEL] + PROGRAMS,
                          stdout=subprocess.DEVNULL)
    m = Machine(image, qemu_args=["-smp", str(harts)], boot=BOOT if loader else None)
    try:
        text = m.boot_text or ""
        found = re.search(r"booted on hart (\d+)", text)
        check("boots", found is not None, text[-300:])
        if not found:
            return
        boot = int(found.group(1))
        if harts == 1:
            check("  Harts: 1", "\nHarts: 1\r\n" in text, text[-300:])
        else:
            check(f"  Harts: {harts} ({harts - 1} parked)",
                  f"\nHarts: {harts} ({harts - 1} parked, waiting for work)\r\n" in text,
                  text[-300:])

        def listing(jobs):
            lines = []
            for i in range(harts):
                if i == boot:
                    lines.append(f"hart {i}: booted, runs the kernel (this one)\n")
                else:
                    lines.append(f"hart {i}: parked, {jobs} jobs done\n")
            return "".join(lines)
        out = m.command("harts")
        check("  harts: who's who", out == listing(0), out)

        race(m, harts, 1000)
        lost = race(m, harts, 200000)
        if harts == 1:
            check("  ...alone, nothing lost even without a lock", lost == 0)
        out = m.command("harts")
        check("  harts: 3 jobs each now", out == listing(6), out)
        out = m.command("race x")
        check("  race x: its usage", out == "Usage: race [count]\n", out)

        out = m.command("evil 5")
        check("  evil 5: the program gets its tp back",
              out.endswith("tp still holds 0x80200000: the kernel kept its own, "
                           "and gave me mine.\n"), out)
        out = m.command("harts")
        check("  ...and the kernel kept its own", out == listing(6), out)
        out = m.command("hello")
        check("  a program", out.startswith("Hello"), out)
        out = m.command("hello | wc")
        check("  a pipe", re.fullmatch(r"\d+ lines, \d+ words, \d+ bytes\n", out or ""), out)
        out = m.command("wc hello.txt")
        check("  the disk", out == "1 lines, 10 words, 67 bytes\n", out)
    finally:
        m.stop()


def not_hart_0(tmp):
    """Boot 8 harts until the firmware picks another hart than 0 (it picks
    the first one ready: often 0, not always)."""
    print("-- booted on another hart than 0")
    image = os.path.join(tmp, "disk8.img")
    for attempt in range(20):
        m = Machine(image, qemu_args=["-smp", "8"])
        try:
            found = re.search(r"booted on hart (\d+)", m.boot_text or "")
            if not found or found.group(1) == "0":
                continue
            boot = found.group(1)
            out = m.command("harts")
            check(f"  hart {boot} runs the shell",
                  f"hart {boot}: booted, runs the kernel (this one)\n" in out, out)
            out = m.command("wc hello.txt")
            check("  the disk's interrupts reach it", out == "1 lines, 10 words, 67 bytes\n", out)
            return
        finally:
            m.stop()
    print("     (always hart 0 in 20 boots: not tested)")


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_harts_")
    try:
        for harts in (1, 2, 4, 8):
            board(tmp, harts)
        board(tmp, 4, loader=True)
        not_hart_0(tmp)
    finally:
        shutil.rmtree(tmp)
    print("all passed" if failed == 0 else f"{failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
