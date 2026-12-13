#!/usr/bin/env python3
"""crash.py - pull the plug on the file system (step 53).

    python3 tests/crash.py          (make test runs it too)

"powercut n" lets n more writes reach the disk, then cuts the power: the
machine stops, as if unplugged. "check" reads the whole file system and
says what's broken. This checks both, then pulls the plug on four
changes to the file system, after each of their writes in turn: a cut
after 0 writes, after 1, after 2... For each, it boots again, runs
"check" and "ls", and compares with what the change's writes predict:

- "write new.txt hello": its block, its entry, then the FAT (32 blocks).
  Cut after the entry, before the FAT: the entry points to a block the
  FAT says is free. Before or after that: no damage.
- "mkdir new": the same.
- "rm hobbyfs.txt": the entry cleared, then the FAT. Cut between: its 4
  blocks are used, in no file: lost.
- "write hello.txt bye", over the old one: the old one deleted (entry,
  FAT), then the new one written (block, entry, FAT). Cut after the old
  one's entry: lost blocks. Then, until the new entry: no damage, but no
  hello.txt at all, neither the old nor the new. Cut after the new
  entry: the free block again.

And that the damage spreads: after the cut in mkdir, the next file
written gets the folder's block, which the FAT said was free.

"check" itself is also tried on disks broken on purpose, here, one way
at a time: a size its chain doesn't match, a chain that loops, a block
that isn't for contents, a lost block, an unknown type, a name without
an end.
"""

import concurrent.futures
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS, TIMEOUT      # tools/machine.py

FILES = [os.path.join(ROOT, "disk", f) for f in ("hello.txt", "hobbyfs.txt")]
CAT = os.path.join(ROOT, "build", "user", "cat")
CUT = b"[powercut: the power is out]"
WORKERS = 3                             # machines at once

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


def copy(base, tmp, name):
    path = os.path.join(tmp, name)
    shutil.copy(base, path)
    return path


def names(ls):
    """The names in ls's output."""
    return set(re.findall(r"^  (\S+?)/?\s", ls or "", re.M))


def writes(m):
    """How many writes the cache has counted."""
    found = re.search(r"Writes:\s+(\d+),", m.command("cache") or "")
    return int(found.group(1)) if found else None


def problems(out):
    """check's output -> its problem lines ("" if none), or None if it
    didn't end as it should."""
    lines = (out or "").splitlines()
    if len(lines) < 2 or not re.fullmatch(r"check: \d+ files?, \d+ folders?, \d+ blocks? free",
                                          lines[-2]):
        return None
    if lines[-1] == "check: no problems" and len(lines) == 2:
        return ""
    count = re.fullmatch(r"check: (\d+) problems?", lines[-1])
    if not count or int(count.group(1)) != len(lines) - 2:
        return None
    return "\n".join(lines[:-2])


def cut(image, n, command):
    """Boot, "powercut n", then the command: the machine must stop. Boot
    again: -> (check's problems, ls's names, cat's output for hello.txt), or a
    string saying what went wrong."""
    m = Machine(image)
    try:
        out = m.command(f"powercut {n}")
        if out != f"powercut: after {n} more disk writes\n":
            return f"powercut {n}: {out!r}"
        m.send(command + "\r")
        try:
            m.p.wait(timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            return "the machine didn't stop"
        rest = m.p.stdout.read() or b""
        if CUT not in m.out + rest:
            return f"no power cut: {(m.out + rest)[-200:]!r}"
    finally:
        if m.p.poll() is None:
            m.stop()
        else:
            try:
                m.p.stdin.close()
            except OSError:
                pass
    m = Machine(image)
    try:
        found = problems(m.command("check"))
        if found is None:
            return "check: an odd output"
        ls = m.command("ls")
        cat = m.command("cat hello.txt")
        return found, names(ls), cat
    finally:
        m.stop()


# The four changes: the command, its writes, and what each cut should
# leave: a function of n -> (a regular expression for check's problems, ""
# for none; the names that must be in ls, and those that must not).
LOST_HOBBYFS = r"check: 4 blocks used, in no file \(lost\): \d+ \d+ \d+ \d+"


def expect_write(n):
    if n == 2:
        return r"check: new.txt: block \d+ is free in the FAT, but in its chain", {"new.txt"}, set()
    return "", ({"new.txt"} if n > 2 else set()), (set() if n > 2 else {"new.txt"})


def expect_mkdir(n):
    if n == 2:
        return r"check: new: block \d+ is free in the FAT, but in its chain", {"new"}, set()
    return "", ({"new"} if n > 2 else set()), (set() if n > 2 else {"new"})


def expect_rm(n):
    if n == 0:
        return "", {"hobbyfs.txt"}, set()
    if n == 1:
        return LOST_HOBBYFS, set(), {"hobbyfs.txt"}
    return "", set(), {"hobbyfs.txt"}


def expect_replace(n):
    if n == 0:
        return "", {"hello.txt"}, set()
    if n == 1:
        return r"check: 1 block used, in no file \(lost\): \d+", set(), {"hello.txt"}
    if n < 35:
        return "", set(), {"hello.txt"}            # Neither the old nor the new.
    if n == 35:
        return r"check: hello.txt: block \d+ is free in the FAT, but in its chain", \
            {"hello.txt"}, set()
    return "", {"hello.txt"}, set()


CHANGES = [
    ("write new.txt hello", 34, expect_write),
    ("mkdir new", 34, expect_mkdir),
    ("rm hobbyfs.txt", 33, expect_rm),
    ("write hello.txt bye", 67, expect_replace),
]


def pulled(base, tmp):
    print("-- each change, its writes counted")
    for command, count, _ in CHANGES:
        m = Machine(copy(base, tmp, "count.img"))
        try:
            before = writes(m)
            m.command(command)
            after = writes(m)
            check(f"  {command}: {count} writes",
                  None not in (before, after) and after - before == count, (before, after))
        finally:
            m.stop()

    for command, count, expect in CHANGES:
        print(f"-- {command}: the power cut after each of its {count} writes")
        jobs = {}
        with concurrent.futures.ThreadPoolExecutor(WORKERS) as pool:
            for n in range(count):
                jobs[n] = pool.submit(cut, copy(base, tmp, f"cut{n}.img"), n, command)
        broken = []
        for n in range(count):
            got = jobs[n].result()
            pattern, present, absent = expect(n)
            if isinstance(got, str):
                check(f"  cut after {n} writes", False, got)
                continue
            found, listed, cat = got
            ok = (re.fullmatch(pattern, found) is not None if pattern else found == "") \
                and present <= listed and not (absent & listed)
            if command.startswith("write hello.txt") and "hello.txt" in listed and not pattern:
                ok = ok and cat == ("bye\n" if n > 35 else open(FILES[0]).read())
            if not ok:
                check(f"  cut after {n} writes", False, (found, sorted(listed), cat))
            if found:
                broken.append(n)
        check(f"  ...{count} cuts, as predicted; broken after: {broken}", True)
        for n in range(count):
            os.remove(os.path.join(tmp, f"cut{n}.img"))


def spreads(base, tmp):
    print("-- the damage spreads")
    image = copy(base, tmp, "spread.img")
    got = cut(image, 2, "mkdir d")
    check("  a cut in mkdir d: d's block free in the FAT",
          not isinstance(got, str) and re.fullmatch(
              r"check: d: block \d+ is free in the FAT, but in its chain", got[0]), got)
    m = Machine(image)
    try:
        m.command("write x hello")
        out = problems(m.command("check"))
        check("  then a new file gets that block: x's is in another chain too",
              out is not None and re.fullmatch(
                  r"check: x: block \d+ is in another chain too \(or twice in this one\)", out),
              out)
        out = m.command("ls d")
        check("  ...and d shows x's contents as an entry", (out or "").startswith("  hello\n"), out)
    finally:
        m.stop()


def layout(data):
    """The superblock: (fat_start, dir_start, data_start)."""
    _, _, fat_start, _, dir_start, _, data_start = struct.unpack_from("<8s6I", data, 0)
    return fat_start, dir_start, data_start


def entry(data, name):
    """The offset of a root entry, by name."""
    _, dir_start, data_start = layout(data)
    for at in range(dir_start * 512, data_start * 512, 32):
        if data[at:at + 24].split(b"\0")[0] == name.encode():
            return at
    raise KeyError(name)


def fat(data, block, value=None):
    """A block's FAT entry; with value, change it."""
    at = layout(data)[0] * 512 + block * 2
    if value is not None:
        struct.pack_into("<H", data, at, value)
    return struct.unpack_from("<H", data, at)[0]


def broken_on_purpose(base, tmp):
    print("-- check, on disks broken on purpose")

    def size(d):
        struct.pack_into("<I", d, entry(d, "hello.txt") + 28, 1000)

    def loop(d):
        first = struct.unpack_from("<H", d, entry(d, "hobbyfs.txt") + 24)[0]
        fat(d, fat(d, first), first)

    def outside(d):
        first = struct.unpack_from("<H", d, entry(d, "hobbyfs.txt") + 24)[0]
        fat(d, first, 5)

    def lost(d):
        fat(d, 4000, 0xFFFF)

    def kind(d):
        d[entry(d, "hello.txt") + 26] = 7

    def endless(d):
        at = entry(d, "hello.txt")
        d[at:at + 24] = b"a_name_of_24_characters!"

    cases = [
        ("a size its chain doesn't match", size,
         r"check: hello.txt: 1000 bytes need 2 blocks, its chain has 1"),
        ("a chain that loops", loop,
         r"check: hobbyfs.txt: block \d+ is in another chain too \(or twice in this one\)\n"
         r"check: 2 blocks used, in no file \(lost\): \d+ \d+"),
        ("a block that isn't for contents", outside,
         r"check: hobbyfs.txt: block 5 isn't a block for contents\n"
         r"check: 3 blocks used, in no file \(lost\): \d+ \d+ \d+"),
        ("a lost block", lost, r"check: 1 block used, in no file \(lost\): 4000"),
        ("an unknown type", kind, r"check: hello.txt: type 7, neither a file nor a folder\n"
                                  r"check: 1 block used, in no file \(lost\): \d+"),
        ("a name without an end", endless, r"check: a_name_of_24_characters: a name without an end"),
    ]
    for what, change, pattern in cases:
        image = copy(base, tmp, "broken.img")
        with open(image, "rb") as f:
            data = bytearray(f.read())
        change(data)
        with open(image, "wb") as f:
            f.write(data)
        m = Machine(image)
        try:
            out = problems(m.command("check"))
            check(f"  {what}", out is not None and re.fullmatch(pattern, out), out)
        finally:
            m.stop()


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_crash_")
    try:
        base = os.path.join(tmp, "base.img")
        subprocess.check_call([sys.executable, MKFS, "--new", base] + FILES + [CAT],
                              stdout=subprocess.DEVNULL)

        print("-- check and powercut")
        m = Machine(copy(base, tmp, "first.img"))
        try:
            out = m.command("check")
            check("  check on a new disk: 3 files, no problems",
                  re.fullmatch(r"check: 3 files, 0 folders, \d+ blocks free\n"
                               r"check: no problems\n", out or ""), out)
            out = m.command("powercut")
            check("  powercut: off", out == "powercut: off\n", out)
            out = m.command("powercut x")
            check("  powercut x: how to use it", (out or "").startswith("Usage: powercut [n]"), out)
            out = m.command("powercut 100")
            check("  powercut 100", out == "powercut: after 100 more disk writes\n", out)
            m.command("write a.txt hello")      # (34 writes)
            out = m.command("powercut")
            check("  ...a file written: 66 to go", out == "powercut: after 66 more disk writes\n", out)
        finally:
            m.stop()

        pulled(base, tmp)
        spreads(base, tmp)
        broken_on_purpose(base, tmp)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    if failed:
        print(f"{failed} failed")
        sys.exit(1)
    print("all passed")


if __name__ == "__main__":
    main()
