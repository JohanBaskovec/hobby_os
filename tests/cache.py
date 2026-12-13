#!/usr/bin/env python3
"""cache.py - test the block cache (step 50).

    python3 tests/cache.py          (make test runs it too)

This boots hobby_os on a disk with three big files: big1 and big2 the
same 640 KiB of random bytes, big3 the same but for one byte, near its
end. And checks that:

- "cache" shows the cache: empty but for what the boot read;
- a file read twice goes to the disk once: the second time, the misses
  don't grow, the hits do;
- a file written then read gives what was written, the new bytes, not
  the cached old ones (write-through: the cache and the disk agree), and
  so does the disk itself, read on this computer after QEMU stopped;
- more than the cache holds (1 MiB): cmp of big1 and big2 reads 1.25 MiB,
  so the cache fills up and the sectors used least recently make room.
  The contents stay right: "the same", then the difference in big3, at
  the right byte. Twice, the second time with the cache full;
- a program still runs after all that.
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

PROGRAMS = [os.path.join(ROOT, "build", "user", p) for p in ("hello", "wc", "cmp", "cat")]
HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")
BIG = 640 * 1024
CHANGED = 600000                        # The byte of big3 that differs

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


def cache(m):
    """The cache command -> (used, hits, misses, writes), or None."""
    out = m.command("cache") or ""
    found = re.fullmatch(r"Block cache: (\d+) of 2048 sectors \((\d+) KiB\)\n"
                         r"Reads:       (\d+) found in the cache, (\d+) from the disk \(\d+%\)\n"
                         r"Writes:      (\d+), to the disk and the cache\n", out)
    check("  cache: its three lines", found, out)
    if not found:
        return None
    used, kib, hits, misses, writes = (int(x) for x in found.groups())
    check("  ...KiB: sectors / 2", kib == used // 2, out)
    return used, hits, misses, writes


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_cache_")
    try:
        rng = random.Random(50)
        data = bytes(rng.getrandbits(8) for _ in range(BIG))
        changed = bytearray(data)
        changed[CHANGED] ^= 0xff
        for name, content in (("big1", data), ("big2", data), ("big3", bytes(changed))):
            with open(os.path.join(tmp, name), "wb") as f:
                f.write(content)
        image = os.path.join(tmp, "disk.img")
        subprocess.check_call([sys.executable, MKFS, "--new", image, HELLO_TXT, KERNEL] + PROGRAMS
                              + [os.path.join(tmp, n) for n in ("big1", "big2", "big3")],
                              stdout=subprocess.DEVNULL)

        m = Machine(image)
        try:
            print("-- the cache")
            first = cache(m)
            if first:
                check("  at first: what the boot read, nothing written",
                      0 < first[0] < 2048 and first[3] == 0, first)

            print("-- a file read twice")
            out = m.command("wc hello.txt")
            check("  wc hello.txt", out == "1 lines, 10 words, 67 bytes\n", out)
            before = cache(m)
            out = m.command("wc hello.txt")
            check("  wc hello.txt again", out == "1 lines, 10 words, 67 bytes\n", out)
            after = cache(m)
            if before and after:
                check("  ...the second time, nothing from the disk", after[2] == before[2],
                      (before, after))
                check("  ...but from the cache", after[1] > before[1], (before, after))

            print("-- written, then read")
            out = m.command("write note.txt first")
            out = m.command("cat note.txt")
            check("  cat note.txt: first", out == "first\n", out)
            m.command("rm note.txt")
            m.command("write note.txt second, longer")
            out = m.command("cat note.txt")
            check("  written again: the new text, not the cached one",
                  out == "second, longer\n", out)
            after = cache(m)
            if after:
                check("  ...the writes counted", after[3] > 0, after)

            print("-- more than the cache holds")
            for attempt in ("full", "again"):
                out = m.command("cmp big1 big2")
                check(f"  cmp big1 big2 ({attempt}): the same",
                      out == f"the same ({BIG} bytes)\n", out)
                full = cache(m)
                if full:
                    check("  ...the cache is full", full[0] == 2048, full)
                out = m.command("cmp big1 big3")
                check(f"  cmp big1 big3 ({attempt}): they differ at byte {CHANGED}",
                      out == f"they differ at byte {CHANGED}\n[exited with code 1]\n", out)
            out = m.command("hello")
            check("  a program after that", (out or "").startswith("Hello"), out)
        finally:
            m.stop()

        # The disk itself, read here: what was written is there.
        got = os.path.join(tmp, "note.txt")
        subprocess.check_call([sys.executable, MKFS, "--get", image, "note.txt", got],
                              stdout=subprocess.DEVNULL)
        with open(got, "rb") as f:
            text = f.read()
        check("disk.img, read on this computer: note.txt holds the second text",
              text == b"second, longer\n", text)
    finally:
        shutil.rmtree(tmp)
    print("all passed" if failed == 0 else f"{failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
