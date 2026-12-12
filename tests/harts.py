#!/usr/bin/env python3
"""harts.py - test the other processor cores, the harts (step 47).

    python3 tests/harts.py          (make test runs it too)

This boots hobby_os on boards of 1, 2, 4 and 8 harts (QEMU's -smp), and
checks that:

- the kernel starts the other harts: the boot message and the shell's
  "harts" say how many, and which one runs the shell (any of them, since
  step 48), the others idle;
- "race": every hart adds to one counter, at the same time. Plainly,
  additions may be lost (with one hart, none is); with the spinlock and
  with amoadd.d, none is;
- step 48: programs run on every hart at once. With spins on the other
  harts (3 at most), ps shows each on its own hart, race only gets the
  harts left, a program still gets its turns; kill stops them;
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
PROGRAMS = [os.path.join(ROOT, "build", "user", p) for p in ("hello", "wc", "evil", "spin")]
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
    first = (f"{harts} harts, each adds 1 to a counter {count} times: " if harts > 1 else
             f"1 hart adds 1 to a counter {count} times: ") + f"it should reach {total}.\n"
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
            check(f"  Harts: {harts}, each runs programs",
                  f"\nHarts: {harts}, each runs programs\r\n" in text, text[-300:])

        def who(name):
            """harts: every hart, the shell on one of them, the others idle."""
            out = m.command("harts") or ""
            found = re.findall(r"hart (\d): (.*)\n", out)
            check(f"  harts ({name}): one line per hart",
                  [int(i) for i, _ in found] == list(range(harts)), out)
            shell = [i for i, what in found if what == "shell (kernel) (pid 0) (this one)"]
            check(f"  ...the shell on one of them", len(shell) == 1, out)
            check(f"  ...the others idle",
                  all(what == "idle" for i, what in found if i not in shell), out)
        who("at first")

        race(m, harts, 1000)
        lost = race(m, harts, 200000)
        if harts == 1:
            check("  ...alone, nothing lost even without a lock", lost == 0)
        out = m.command("race x")
        check("  race x: its usage", out == "Usage: race [count]\n", out)

        out = m.command("evil 5")
        check("  evil 5: the program gets its tp back",
              out.endswith("tp still holds 0x80200000: the kernel kept its own, "
                           "and gave me mine.\n"), out)
        who("after evil 5: the kernel kept its own tp")

        # Step 48: programs on every hart, at once.
        if harts > 1:
            pids = []
            spins = min(harts - 1, 3)   # (Room for hello: 8 processes at most.)
            for _ in range(spins):
                out = m.command("spin &") or ""
                found = re.match(r"\[started in the background: pid (\d+)\]\n$", out)
                check("  spin &", found, out)
                pids.append(found.group(1) if found else "?")
            out = m.command("ps") or ""
            on = dict(re.findall(r"^ +(\d+)  hart (\d)    ", out, re.M))
            check(f"  ps: the shell and {spins} spins, each on its own hart",
                  sorted(on) == sorted(pids + ["0"]) and len(set(on.values())) == spins + 1, out)
            free = harts - spins
            out = m.command("race 1000") or ""
            check(f"  race: {free} hart{'s' if free > 1 else ''}, the others are busy",
                  out.startswith(f"{free} harts, each adds" if free > 1 else "1 hart adds"), out)
            out = m.command("hello")
            check("  a program meanwhile: it waits for a hart", out.startswith("Hello"), out)
            for pid in pids:
                m.command("kill " + pid)
            for _ in range(20):         # (They stop at their next tick.)
                out = m.command("ps") or ""
                rest = "".join(line + "\n" for line in out.splitlines()
                               if line and not line.startswith("[spin "))
                if re.fullmatch(r"  PID  STATE     NAME\n    0  hart \d    shell \(kernel\)\n",
                                rest):
                    break
            check("  kill: the spins are gone", rest.count("\n") == 2, out)
            who("after the spins")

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
            out = m.command("wc hello.txt")
            check(f"  hart {boot}: the disk's interrupts reach it",
                  out == "1 lines, 10 words, 67 bytes\n", out)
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
