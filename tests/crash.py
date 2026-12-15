#!/usr/bin/env python3
"""crash.py - pull the plug on the file system (steps 53 to 55).

    python3 tests/crash.py          (make test runs it too)

"powercut n" lets n more writes reach the disk, then cuts the power: the
machine stops, as if unplugged. "check" reads the whole file system and
says what's broken. This checks both, then pulls the plug on five
changes to the file system, after each of their writes in turn: a cut
after 0 writes, after 1, after 2... For each, it boots again, runs
"check" and "ls", and compares with what the journal (step 54) promises:
the change whole, or not at all.

Each change writes its file's contents, if any, directly; then its
blocks (folders, the FAT's that changed: step 55) into the journal; then
the journal's header, which IS the change; then the blocks in their
places; then the header, cleared. So a cut before the header leaves the old file system, and a
cut after it the new one: the next boot finishes the change from the
journal, and says so. Never anything broken, never anything else:

- "write new.txt hello": no new.txt, or new.txt with "hello";
- "mkdir new": no folder new, or an empty one;
- "rm hobbyfs.txt": hobbyfs.txt as it was, or none;
- "write hello.txt bye", over the old one: the old hello.txt, or the new
  one. (Step 53: from the moment the old one was deleted, none at all.)
- "mv hobbyfs.txt moved.txt" (step 110): one name or the other, never
  both, never neither.

Then: a cut in the middle of mkdir, then a file written (step 53: it got
the folder's block, and the damage spread); tools/mkfs.py finishing a
change itself, on a disk the power cut in the middle of one; the boot
loader reading the root folder and the FAT through the journal, when a
change to "kernel" is decided but not in place yet; and a disk without
a journal (the 2 MiB layout), whose changes go to the disk directly, as
before.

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
from machine import Machine, KERNEL, MKFS, TIMEOUT      # tools/machine.py
import mkfs as tool                     # tools/mkfs.py: its Disk, to read one

FILES = [os.path.join(ROOT, "disk", f) for f in ("hello.txt", "hobbyfs.txt")]
CAT = os.path.join(ROOT, "build", "user", "cat")
CP = os.path.join(ROOT, "build", "user", "cp")
CMP = os.path.join(ROOT, "build", "user", "cmp")
MV = os.path.join(ROOT, "build", "user", "mv")
LOADER = os.path.join(ROOT, "build", "boot")
CUT = b"[powercut: the power is out]"
FINISHED = re.compile(r"File system: a change the power cut, finished from the journal "
                      r"\((\d+) blocks\)")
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


def stopped(m):
    """The machine stopped by itself: let it go."""
    if m.p.poll() is None:
        m.stop()
    else:
        try:
            m.p.stdin.close()
        except OSError:
            pass


def cut(image, n, command):
    """Boot, "powercut n", then the command: the machine must stop. Boot
    again: -> (how many blocks the boot finished from the journal (0 if
    none), check's problems, ls's names, cat's output for hello.txt), or a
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
        stopped(m)
    m = Machine(image)
    try:
        finished = FINISHED.search(m.boot_text or "")
        found = problems(m.command("check"))
        if found is None:
            return "check: an odd output"
        ls = m.command("ls")
        cat = m.command("cat hello.txt")
        return int(finished.group(1)) if finished else 0, found, names(ls), cat
    finally:
        m.stop()


HELLO = open(FILES[0]).read()

# The five changes: the command; its writes; the one that makes it (the
# header): a cut after that many writes or more leaves the new file
# system; the blocks it puts in the journal; and a function: the change
# made or not -> (the names ls must show, those it mustn't, what cat
# hello.txt must say).
CHANGES = [
    # 1 for the contents, 2 into the journal (the entry's folder block,
    # the FAT's block that changed), the header, 2 in place, the header.
    ("write new.txt hello", 7, 4, 2,
     lambda made: ({"new.txt"}, set()) if made else (set(), {"new.txt"})),
    # The new folder's block too: 3.
    ("mkdir new", 8, 4, 3,
     lambda made: ({"new"}, set()) if made else (set(), {"new"})),
    # Nothing to write first: the entry's block and the FAT's, 2.
    ("rm hobbyfs.txt", 6, 3, 2,
     lambda made: (set(), {"hobbyfs.txt"}) if made else ({"hobbyfs.txt"}, set())),
    # The old one deleted, the new one written: the same folder block,
    # and the FAT's block of the old block and the new one: the same one
    # since step 165, the contents starting at 596, in the FAT's third
    # block, which holds 768 at most. (From step 162 to 164, 210: the
    # first free block was past 255, in the FAT's second block, a change
    # of 3.)
    ("write hello.txt bye", 7, 4, 2,
     lambda made: ({"hello.txt"}, set())),
    # A program, mv (step 110): the old entry cleared, the new one
    # written, in the same folder block: 1 into the journal.
    ("mv hobbyfs.txt moved.txt", 4, 2, 1,
     lambda made: ({"moved.txt"}, {"hobbyfs.txt"}) if made
     else ({"hobbyfs.txt"}, {"moved.txt"})),
]


def pulled(base, tmp):
    print("-- each change, its writes counted")
    for command, count, _, _, _ in CHANGES:
        m = Machine(copy(base, tmp, "count.img"))
        try:
            before = writes(m)
            m.command(command)
            after = writes(m)
            check(f"  {command}: {count} writes",
                  None not in (before, after) and after - before == count, (before, after))
        finally:
            m.stop()

    for command, count, header, blocks, expect in CHANGES:
        print(f"-- {command}: the power cut after each of its {count} writes")
        jobs = {}
        with concurrent.futures.ThreadPoolExecutor(WORKERS) as pool:
            for n in range(count):
                jobs[n] = pool.submit(cut, copy(base, tmp, f"cut{n}.img"), n, command)
        wrong = []
        for n in range(count):
            got = jobs[n].result()
            if isinstance(got, str):
                check(f"  cut after {n} writes", False, got)
                wrong.append(n)
                continue
            finished, found, listed, cat = got
            made = n >= header
            present, absent = expect(made)
            ok = found == "" and present <= listed and not (absent & listed) \
                and finished == (blocks if made else 0)
            if "hello.txt" in listed:
                ok = ok and cat == ("bye\n" if made and command.endswith("bye") else HELLO)
            if not ok:
                check(f"  cut after {n} writes", False, (finished, found, sorted(listed), cat))
                wrong.append(n)
        check(f"  ...before write {header}: as if nothing happened; after: the change, "
              f"finished at boot from the journal ({blocks} blocks)", not wrong, wrong)
        for n in range(count):
            os.remove(os.path.join(tmp, f"cut{n}.img"))


def after_a_cut(base, tmp):
    print("-- a cut, then more changes")
    image = copy(base, tmp, "after.img")
    got = cut(image, 2, "mkdir d")
    check("  a cut after write 2 of mkdir d: no d, nothing broken",
          not isinstance(got, str) and got[1] == "" and "d" not in got[2], got)
    m = Machine(image)
    try:
        m.command("write x hello")
        m.command("mkdir d")
        m.command("write d/y hi")
        out = problems(m.command("check"))
        check("  then x, d and d/y written: nothing broken (step 53: x got d's block)",
              out == "", out)
        out = m.command("ls d")
        check("  ...d holds y", names(out) == {"y"}, out)
    finally:
        m.stop()

    print("-- mkfs.py finishes a change too")
    image = copy(base, tmp, "mkfs.img")
    got = cut(image, 5, "write new.txt hello")          # (Into its places.)
    check("  a cut after write 5 of write new.txt hello: finished at boot",
          not isinstance(got, str) and got[0] == 2, got)
    image = copy(base, tmp, "mkfs.img")
    m = Machine(image)
    try:
        m.command("powercut 5")
        m.send("write new.txt hello\r")
        m.p.wait(timeout=TIMEOUT)
    finally:
        stopped(m)
    out = subprocess.run([sys.executable, MKFS, image, "other.txt=" + FILES[0]],
                         capture_output=True, text=True).stdout
    check("  mkfs.py on that disk: it finishes the change first",
          "finished from the journal (2 blocks)" in out, out)
    m = Machine(image)
    try:
        check("  ...so the boot finds nothing to finish",
              not FINISHED.search(m.boot_text or ""), m.boot_text)
        out = problems(m.command("check"))
        check("  ...nothing broken", out == "", out)
        ls = names(m.command("ls"))
        check("  ...new.txt and other.txt", {"new.txt", "other.txt"} <= ls, ls)
        out = m.command("cat new.txt")
        check("  ...new.txt says hello", out == "hello\n", out)
    finally:
        m.stop()

    print("-- the boot loader reads through the journal")
    image = os.path.join(tmp, "loader.img")
    subprocess.check_call([sys.executable, MKFS, "--new", image, CP, CMP, "k2=" + KERNEL],
                          stdout=subprocess.DEVNULL)
    counted = copy(image, tmp, "count.img")
    m = Machine(counted)
    try:
        before = writes(m)
        m.command("cp k2 kernel")
        after = writes(m)
        out = m.command("journal")
        last = re.search(r"the last one, (\d+) blocks", out or "")
    finally:
        m.stop()
    # The change: the root's block with the entry, and each block of the
    # FAT the new chain goes through (256 entries in one). Which ones
    # depends on where the copy landed: 2 or 3 of them.
    disk = tool.Disk(counted)
    entry = disk.find(disk.root, "kernel")
    fat_blocks = {b // 256 for b in disk.chain(entry[3])}
    blocks = 1 + len(fat_blocks)
    check(f"  journal: cp k2 kernel, a change of {blocks} blocks (the entry's, "
          f"{len(fat_blocks)} of the FAT)", last and last.group(1) == str(blocks), out)
    m = Machine(counted)
    try:
        out = problems(m.command("check"))
        check("  ...booted again: nothing broken", out == "", out)
        out = m.command("cmp k2 kernel")
        check("  ...kernel is k2", (out or "").startswith("the same"), out)
    finally:
        m.stop()
    # cp's change: the entry and the FAT. Cut right after its header:
    # decided, nothing in place.
    n = after - before - (blocks + 1)
    m = Machine(image)
    try:
        m.command(f"powercut {n}")
        m.send("cp k2 kernel\r")
        m.p.wait(timeout=TIMEOUT)
    finally:
        stopped(m)
    m = Machine(image, boot=LOADER)
    try:
        text = m.boot_text or ""
        check(f"  a cut after write {n} of cp k2 kernel: the loader finds kernel, whole",
              f"Loading kernel ({os.path.getsize(KERNEL)} bytes)" in text, text)
        found = FINISHED.search(text)
        check(f"  ...and the kernel it loaded finishes the change ({blocks} blocks)",
              found and found.group(1) == str(blocks), text)
        out = problems(m.command("check"))
        check("  ...nothing broken", out == "", out)
    finally:
        m.stop()

    print("-- a disk without a journal")
    image = os.path.join(tmp, "old.img")
    disk = tool.Disk(layout=tool.OLD_LAYOUT, wide=True)    # (2 MiB, no journal; and
    for path in FILES + [CAT]:                              # today's entries)
        disk.add(os.path.basename(path), open(path, "rb").read())
    disk.save(image)
    m = Machine(image)
    try:
        before = writes(m)
        m.command("write new.txt hello")
        after = writes(m)
        check("  write new.txt hello: 3 writes, directly (contents, entry, a block of the FAT)",
              None not in (before, after) and after - before == 3, (before, after))
        out = problems(m.command("check"))
        check("  ...nothing broken", out == "", out)
        out = m.command("cat new.txt")
        check("  ...new.txt says hello", out == "hello\n", out)
        out = m.command("journal")
        check("  journal: none", (out or "").startswith("Journal: none on this disk"), out)
    finally:
        m.stop()


def a_big_change(tmp):
    """Step 165: a change of more than 127 blocks, whose header takes more
    than one block (128 numbers in one). Its other blocks are written
    before the first, which says how many there are: a cut between them
    leaves the old file system."""
    print("-- a change of 255 blocks: a header of 2 blocks")
    image = os.path.join(tmp, "big.img")
    big = os.path.join(tmp, "big")
    room = tool.BLOCK_COUNT - tool.DATA_START - os.path.getsize(KERNEL) // 512 - 20
    open(big, "wb").write(b"x" * room * 512)
    subprocess.check_call([sys.executable, MKFS, "--new", image, FILES[0], "kernel=" + KERNEL,
                           big], stdout=subprocess.DEVNULL)
    os.remove(big)
    disk = tool.Disk(image)
    blocks = 1 + len({b // 256 for b in disk.chain(disk.find(disk.root, "big")[3])})
    check(f"  rm big: a change of {blocks} blocks, the root's and the FAT's", blocks > 128,
          blocks)
    m = Machine(copy(image, tmp, "count.img"))
    try:
        before = writes(m)
        m.command("rm big")
        after = writes(m)
        out = m.command("journal")
    finally:
        m.stop()
    # Into the journal; the header's second block, its first; in place;
    # the header cleared.
    check(f"  ...{2 * blocks + 3} writes", None not in (before, after)
          and after - before == 2 * blocks + 3, (before, after))
    check("  ...journal says so", f"the last one, {blocks} blocks" in (out or ""), out)
    got = cut(copy(image, tmp, "cut.img"), blocks + 1, "rm big")
    check("  a cut before the header's first block: nothing happened",
          not isinstance(got, str) and got[:2] == (0, "") and "big" in got[2], got)
    cutting = copy(image, tmp, "cut.img")
    got = cut(cutting, blocks + 2, "rm big")
    check(f"  a cut after it: the change, finished at boot ({blocks} blocks)",
          not isinstance(got, str) and got[:2] == (blocks, "") and "big" not in got[2], got)
    cutting = copy(image, tmp, "cut.img")
    m = Machine(cutting)
    try:
        m.command(f"powercut {blocks + 2}")
        m.send("rm big\r")
        m.p.wait(timeout=TIMEOUT)
    finally:
        stopped(m)
    loaded = copy(cutting, tmp, "loaded.img")
    m = Machine(loaded, boot=LOADER)
    try:
        text = m.boot_text or ""
        check("  ...the loader reads its header's 2 blocks, and finds kernel",
              f"Loading kernel ({os.path.getsize(KERNEL)} bytes)" in text, text)
        found = FINISHED.search(text)
        check("  ...and the kernel it loaded finishes the change",
              found and found.group(1) == str(blocks), text)
    finally:
        m.stop()
    out = subprocess.run([sys.executable, MKFS, cutting, "other.txt=" + FILES[0]],
                         capture_output=True, text=True).stdout
    check(f"  mkfs.py too: it finishes the change ({blocks} blocks)",
          f"finished from the journal ({blocks} blocks)" in out, out)
    disk = tool.Disk(cutting)
    check("  ...big is gone", disk.find(disk.root, "big") is None, disk.find(disk.root, "big"))
    for name in ("big.img", "count.img", "cut.img", "loaded.img"):
        os.remove(os.path.join(tmp, name))


def everything_written(base, tmp):
    """Only the FAT's blocks that changed are written (step 55): if a change
    to the FAT in memory missed being marked, the disk's FAT would be out of
    date, and nothing would show it until the next boot."""
    print("-- many changes, then a boot: the disk's FAT is up to date")
    image = copy(base, tmp, "many.img")
    m = Machine(image)
    try:
        m.command("mkdir d")
        for i in range(20):                             # d grows: 2 blocks
            m.command(f"write d/f{i} file {i}")
        m.command("cp cat d/c")                         # across the FAT's blocks?
        m.command("cat hobbyfs.txt > d/h.txt")          # an open file (file.hob)
        m.command("cat hello.txt >> d/h.txt")
        m.command("rm d/f3")
        m.command("write d/f5 again")
        m.command("rm hello.txt")
        m.command("mkdir d/e")
    finally:
        m.stop()
    m = Machine(image)
    try:
        out = problems(m.command("check"))
        check("  booted again: nothing broken", out == "", out)
        ls = names(m.command("ls d"))
        check("  ...d holds 19 files, c, h.txt and e",
              ls == {f"f{i}" for i in range(20) if i != 3} | {"c", "h.txt", "e"}, sorted(ls))
        out = m.command("cat d/h.txt")
        check("  ...h.txt: hobbyfs.txt then hello.txt",
              out == open(FILES[1]).read() + open(FILES[0]).read(), out)
        out = m.command("cmp cat d/c")
        check("  ...d/c is cat", (out or "").startswith("the same"), out)
    finally:
        m.stop()


def layout(data):
    """The superblock: (fat_start, dir_start, dir_blocks)."""
    _, _, fat_start, _, dir_start, dir_blocks = struct.unpack_from("<8s5I", data, 0)
    return fat_start, dir_start, dir_blocks


def entry(data, name):
    """The offset of a root entry, by name."""
    _, dir_start, dir_blocks = layout(data)
    for at in range(dir_start * 512, (dir_start + dir_blocks) * 512, 64):
        if data[at:at + 48].split(b"\0")[0] == name.encode():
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
        struct.pack_into("<I", d, entry(d, "hello.txt") + 52, 1000)

    def loop(d):
        first = struct.unpack_from("<H", d, entry(d, "hobbyfs.txt") + 48)[0]
        fat(d, fat(d, first), first)

    def outside(d):
        first = struct.unpack_from("<H", d, entry(d, "hobbyfs.txt") + 48)[0]
        fat(d, first, 5)

    def lost(d):
        fat(d, 4000, 0xFFFF)

    def kind(d):
        d[entry(d, "hello.txt") + 50] = 7

    def endless(d):
        at = entry(d, "hello.txt")
        d[at:at + 48] = b"a_name_of_48_characters_and_not_one_zero_after!!"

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
        ("a name without an end", endless, r"check: a_name_of_48_characters_and_not_one_zero_after!: a name without an end"),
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
        subprocess.check_call([sys.executable, MKFS, "--new", base] + FILES + [CAT, CMP, CP, MV],
                              stdout=subprocess.DEVNULL)

        print("-- check and powercut")
        m = Machine(copy(base, tmp, "first.img"))
        try:
            out = m.command("check")
            check("  check on a new disk: 6 files, no problems",
                  re.fullmatch(r"check: 6 files, 0 folders, \d+ blocks free\n"
                               r"check: no problems\n", out or ""), out)
            out = m.command("powercut")
            check("  powercut: off", out == "powercut: off\n", out)
            out = m.command("powercut x")
            check("  powercut x: how to use it", (out or "").startswith("Usage: powercut [n]"), out)
            out = m.command("powercut 100")
            check("  powercut 100", out == "powercut: after 100 more disk writes\n", out)
            m.command("write a.txt hello")      # (7 writes)
            out = m.command("powercut")
            check("  ...a file written: 93 to go", out == "powercut: after 93 more disk writes\n", out)
            out = m.command("journal")
            check("  journal: where it is, a change of 2 blocks",
                  out == "Journal: blocks 321 to 595, room for a change of 272 blocks\n"
                         "Changes: 1 since the boot, 2 blocks; the last one, 2 blocks\n", out)
        finally:
            m.stop()

        pulled(base, tmp)
        after_a_cut(base, tmp)
        everything_written(base, tmp)
        a_big_change(tmp)
        broken_on_purpose(base, tmp)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    if failed:
        print(f"{failed} failed")
        sys.exit(1)
    print("all passed")


if __name__ == "__main__":
    main()
