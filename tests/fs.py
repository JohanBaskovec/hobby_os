#!/usr/bin/env python3
"""fs.py - test HobbyFS's folders (step 29), in hobby_os.

    python3 tests/fs.py             (make test runs it too)

On disks made by tools/mkfs.py, this types commands into hobby_os's shell
and checks what they print: mkdir, cd, ls, rm, paths with "." and "..",
folders that grow past one block, programs run from a folder, hobc and asm
working in a folder (std.hob and user.ld are in the root), the errors (a
name too long, a full root, a full disk...), and mkfs.py's PATH=FILE and
--get, which must agree with the kernel.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS      # tools/machine.py
import mkfs as tool                     # tools/mkfs.py: its Disk, for an old disk

BUILD = os.path.join(ROOT, "build", "user")
STD = os.path.join(ROOT, "disk", "std.hob")
HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")

# A program that reads and writes files through paths, from its folder.
PATHS_HOB = """import "std";

fn main(args: []u8) -> i64 {
    data: []u8, err: i64 = read_file("../data.txt");
    if err != 0 {
        print("can't read ../data.txt\\n");
        return 1;
    }
    print(data);
    if write_file("out/copy.txt", data) != 0 {
        print("can't write out/copy.txt\\n");
        return 1;
    }
    none: []u8, err2: i64 = read_file("nowhere/x");
    print_int(err2);
    print_char('\\n');
    return 0;
}
"""

FAR_S = """# in a folder, assembled with the default user.ld, from the root
.section .text.entry
.global _start
_start:
    li      a0, 7
    li      a7, 0           # exit(7)
    ecall
"""

failed = 0


def check(name, got, expected):
    """expected: the exact text, or a regex (re.compile) it must match."""
    global failed
    ok = (expected.fullmatch(got or "") is not None if isinstance(expected, re.Pattern)
          else got == expected)
    if ok:
        print(f"ok   {name}")
    else:
        failed += 1
        print(f"FAIL {name}")
        print("     expected: " + (expected.pattern if isinstance(expected, re.Pattern)
                                    else repr(expected)))
        print("     got:      " + repr(got))


def mkfs(image, files):
    subprocess.check_call([sys.executable, MKFS, "--new", image] + files,
                          stdout=subprocess.DEVNULL)


def free_line(files, folders):
    return re.compile(rf"(.*\n)*{files} files, {folders} folders, \d+ KiB free\n")


def session(image):
    """The commands, in one hobby_os."""
    m = Machine(image)
    try:
        def run(line, expected, name=None):
            check(name or line, m.command(line), expected)

        def prompt(expected, name):
            check(name, m.prompt, expected)

        run("mkdir work", "")
        run("ls work", free_line(0, 0))
        run("cd work", "")
        prompt("hobby:/work> ", "the prompt shows the folder")
        run("write a.txt one", "Wrote 4 bytes to a.txt\n")
        run("cat a.txt", "one\n")
        run("cat /work/a.txt", "one\n")
        run("cat ../work/./a.txt", "one\n")
        run("cat //work//a.txt", "one\n")
        run("cat ../../../work/a.txt", "one\n", "cat ../../../work/a.txt (.. stops at the root)")
        run("hello", "Hello from Hob!\n", "a program from the root, run in a folder")
        run("cp a.txt b.txt", "4 bytes copied.\n")
        run("cat b.txt", "one\n")
        run("mkdir sub", "")
        run("cd sub", "")
        prompt("hobby:/work/sub> ", "the prompt in /work/sub")
        run("cd ..", "")
        prompt("hobby:/work> ", "cd ..")
        run("cd", "")
        prompt("hobby> ", "cd alone: the root")
        run("cd work/sub/../..", "")
        prompt("hobby> ", "cd work/sub/../..")

        # Errors.
        run("cd nowhere", "No such file or folder.\n")
        run("cd work/a.txt", "Not a folder.\n")
        run("cat work", "cat: work: that's a folder\n[exited with code 1]\n")
        run("cat work/a.txt/x", "cat: work/a.txt/x: not a folder\n[exited with code 1]\n")
        run("write work/sub x", "That's a folder.\n", "write over a folder")
        run("write nope/a.txt x", "No such file or folder.\n")
        run("mkdir work", "That name is taken.\n")
        run("mkdir work/a.txt", "That name is taken.\n")
        long = "a-name-of-47-characters-since-the-step-137-disk"
        assert len(long) == 47
        run(f"mkdir {long}x", "Bad name: 1 to 47 characters, and 127 for a whole path.\n",
            "a name of 48 characters")
        run(f"mkdir {long}", "", "a name of 47 characters")
        run(f"rm {long}", "")
        # Paths of 127 characters at most: 2 folders of 47 characters make
        # one of 96 ("/" and the name, twice), and a name of 30 one of 127.
        # (The shell's lines are 127 characters long at most: a longer path
        # can't be typed.)
        for i in range(2):
            m.command(f"mkdir {long}")
            m.command(f"cd {long}")
        run("write " + "f" * 30 + " x", "Wrote 2 bytes to " + "f" * 30 + "\n",
            "a path of 127 characters")
        run("write " + "f" * 31 + " x", "Bad name: 1 to 47 characters, and 127 for a whole path.\n",
            "a path of 128 characters")
        run("cat ../" + "g" * 31, "cat: ../" + "g" * 31 + ": no such file or folder\n[exited with code 1]\n",
            "a path that's shorter once normalized")
        run("rm " + "f" * 30, "")
        for i in range(2):
            m.command("cd ..")
            m.command(f"rm {long}")
        run("ls " + long, "No such file or folder.\n", "and they're gone")
        run("rm /", "Bad name: 1 to 47 characters, and 127 for a whole path.\n")
        run("rm work", "The folder isn't empty.\n")
        run("rm work/sub", "", "rm an empty folder")
        run("ls work", free_line(2, 0))

        # A folder that grows past its first block (8 entries since step
        # 137, 16 before).
        for i in range(20):
            m.command(f"write work/f{i}.txt {i}")
        run("ls work", free_line(22, 0), "a folder of 22 files (3 blocks)")
        run("cat work/f19.txt", "19\n")
        for i in range(20):
            m.command(f"rm work/f{i}.txt")
        run("ls work", free_line(2, 0), "and the 20 deleted")

        # Programs: by path, from a folder.
        run("rm work/a.txt", "")
        run("rm work/b.txt", "")
        run("rm work", "")
        run("cd progs", "")
        run("hobc paths.hob", re.compile(r"hobc: wrote paths \(\d+ bytes\)\n"),
            "hobc in a folder (std.hob in the root)")
        run("mkdir out", "")
        run("paths", "the data\n-1\n", "a program reading and writing with paths")
        run("cat out/copy.txt", "the data\n")
        run("asm far far.s", re.compile(r"asm: wrote far \(\d+ bytes\)\n"),
            "asm in a folder (user.ld in the root)")
        run("far", "[exited with code 7]\n")
        run("cd /", "")
        run("progs/paths", "the data\ncan't write out/copy.txt\n[exited with code 1]\n",
            "a program run by its path, from the root (no /out)")
        run("paths", "Unknown command or program: paths. Type 'help' to see the commands.\n",
            "a program in a folder isn't found from the root")
        run("ls progs/paths", re.compile(r"  paths +\d+ bytes   \(first block \d+\)\n"),
            "ls of a file")

        # Step 74: a program's file replaced while it runs. Its pages are
        # read as it touches them, from its file's blocks: those are kept
        # for it, in no file, until it ends (exe_keeps, proc.s).
        out = m.command("spin > dots.txt &") or ""
        found = re.match(r"\[started in the background: pid (\d+)\]\n$", out)
        check("spin in the background", bool(found), True)
        pid = found.group(1) if found else "?"
        run("cp hello spin", re.compile(r"\d+ bytes copied.\n"), "cp over the running program's file")
        out = m.command("check") or ""
        check("check: its old blocks are kept, not lost",
              bool(re.search(r"^check: \d+ blocks kept for running programs\n", out, re.M))
              and out.endswith("check: no problems\n"), True)
        m.command(f"kill {pid}")
        m.expect(rb"exited with code 255\]\r\n")
        out = m.command("check") or ""
        check("...freed when it ends", "kept" not in out and out.endswith("check: no problems\n"),
              True)
        run("spin", "Hello from Hob!\n", "the new spin")
    finally:
        m.stop()


def main():
    for f in ("hello", "cp", "asm"):
        if not os.path.exists(os.path.join(BUILD, f)):
            sys.exit(f"build/user/{f} is missing: run make first.")
    tmp = tempfile.mkdtemp(prefix="hobby_fs_")
    try:
        image = os.path.join(tmp, "disk.img")
        paths = os.path.join(tmp, "paths.hob")
        open(paths, "w").write(PATHS_HOB)
        far = os.path.join(tmp, "far.s")
        open(far, "w").write(FAR_S)
        data = os.path.join(tmp, "data.txt")
        open(data, "w").write("the data\n")
        mkfs(image, [os.path.join(BUILD, f) for f in ("hello", "cp", "hobc", "asm", "cat", "spin")]
             + [STD, HELLO_TXT, os.path.join(ROOT, "user", "user.ld"),
                data, f"progs/paths.hob={paths}", f"progs/far.s={far}"])
        session(image)

        # A full root: 512 entries (256 until step 162).
        files = [HELLO_TXT] + [f"r{i}={HELLO_TXT}" for i in range(510)]
        mkfs(image, files)
        m = Machine(image)
        check("the 512th entry", m.command("mkdir d"), "")
        check("a full root", m.command("write x y"), "The root folder is full.\n")
        check("a folder isn't limited", m.command("write d/x y"), "Wrote 2 bytes to d/x\n")
        m.stop()

        # A full disk: one block left. (Contents from tool.DATA_START: 596
        # since step 165, after the journal; 32 MiB of x.)
        big = os.path.join(tmp, "big")
        open(big, "wb").write(b"x" * (tool.BLOCK_COUNT - tool.DATA_START - 1) * 512)
        mkfs(image, [big])
        m = Machine(image)
        check("mkdir on a full disk", m.command("mkdir d"), "Not enough free space on the disk.\n")
        check("write on a full disk", m.command("write a b"), "Not enough free space on the disk.\n")
        # Deleting it frees a block in each of the FAT's blocks but the
        # first two (blocks 0 to 511 aren't for contents): a change of
        # 255 blocks with the root's, more than the journal held until
        # step 165 (80). It takes 272 now.
        check("rm a file as big as the disk", m.command("rm big"), "")
        check("...a change of 255 blocks", m.command("journal").splitlines()[-1],
              "Changes: 1 since the boot, 255 blocks; the last one, 255 blocks")
        check("...the disk is whole", m.command("check").splitlines()[0],
              f"check: 0 files, 0 folders, {tool.BLOCK_COUNT - tool.DATA_START} blocks free")
        m.stop()

        # mkfs.py and the kernel agree: files deep in folders, a folder of
        # 40 files (3 blocks), and --get.
        files = [f"a/b/c/f{i}.txt={HELLO_TXT}" for i in range(40)]
        mkfs(image, files + [f"a/hello={os.path.join(BUILD, 'hello')}"])
        m = Machine(image)
        check("mkfs.py's folders", m.command("ls a/b/c"), free_line(40, 0))
        check("a program in a folder made by mkfs.py", m.command("a/hello x"),
              'Hello from Hob!\nYou said: "x"\n')
        m.command("write a/b/new.txt made in hobby_os")
        m.stop()
        out = os.path.join(tmp, "got")
        subprocess.check_call([sys.executable, MKFS, "--get", image, "a/b/new.txt", out])
        check("mkfs.py --get a/b/new.txt", open(out).read(), "made in hobby_os\n")
        subprocess.check_call([sys.executable, MKFS, "--get", image, "a/b/c/f39.txt", out])
        check("mkfs.py --get a/b/c/f39.txt", open(out).read(), open(HELLO_TXT).read())

        # Names of 47 characters (step 137): from mkfs.py to the kernel, and
        # back. Long names push ls's sizes, by one space at least.
        long = "notes-from-the-week-the-disk-format-changed.txt"
        assert len(long) == 47
        cat = os.path.join(BUILD, "cat")
        mkfs(image, [f"{long}={HELLO_TXT}", f"{long[:-4]}/inside.txt={HELLO_TXT}", cat])
        m = Machine(image)
        listed = m.command("ls")
        check("a name of 47 characters: ls", listed, free_line(2, 1))
        check("...the folder, and a space at least",
              re.search(rf"^  {re.escape(long[:-4])}/ folder   \(first block \d+\)$",
                        listed, re.M) is not None, True)
        check("...the file", re.search(rf"^  {re.escape(long)} \d+ bytes   \(first block \d+\)$",
                                       listed, re.M) is not None, True)
        check("...and cat", m.command(f"cat {long}"), open(HELLO_TXT).read())
        check("...a folder's", m.command(f"cat {long[:-4]}/inside.txt"), open(HELLO_TXT).read())
        m.command(f"write {long[:-4]}/{long[:-5]}x a long name, written")
        check("...ls in its folder", m.command(f"ls {long[:-4]}"), free_line(2, 0))
        check("...a name of 48: refused", m.command(f"write {long}x y"),
              "Bad name: 1 to 47 characters, and 127 for a whole path.\n")
        check("...check", m.command("check").splitlines()[0],
              re.compile(r"check: 4 files, 1 folders?, \d+ blocks free"))
        m.stop()
        subprocess.check_call([sys.executable, MKFS, "--get", image,
                               f"{long[:-4]}/{long[:-5]}x", out])
        check("mkfs.py --get, a long name", open(out).read(), "a long name, written\n")
        # Step 138: when each was changed. mkfs.py's: when the file it copied
        # was; the kernel's write: now (QEMU's clock is this computer's).
        disk = tool.Disk(image)
        check("a file from mkfs.py: changed when its file here was",
              disk.lookup(long)[6], int(os.path.getmtime(HELLO_TXT)))
        written = disk.lookup(f"{long[:-4]}/{long[:-5]}x")[6]
        check("a file the kernel wrote: changed now", abs(written - time.time()) < 180,
              True)

        # A disk of today's layout but the old format (steps 122 to 136,
        # names of 23 characters): refused, and mkfs.py makes it again.
        before = tool.Disk(layout=(16384, 1, 64, 65, 16, 162, 81, 81), wide=False)
        before.add("hello.txt", open(HELLO_TXT, "rb").read())
        before.add("docs/a-name-of-23-chars.txt", b"short names\n")
        before.add("cat", open(cat, "rb").read())
        before.save(image)
        m = Machine(image)
        check("a disk of steps 122-136: refused", m.command("ls"),
              "There's no file system (no disk, or not HobbyFS).\n")
        m.stop()
        upgrade = subprocess.run([sys.executable, MKFS, image], capture_output=True, text=True)
        check("mkfs.py makes it again", upgrade.stdout.splitlines()[0],
              f"{image}: an older layout: copying its files to a new one")
        m = Machine(image)
        check("...with its files", m.command("cat docs/a-name-of-23-chars.txt"), "short names\n")
        m.stop()

        # A disk of the old layout (2 MiB, a root of 128 entries, until step
        # 44), and of the old format (names of 23 characters, until step
        # 137): the kernel refuses it, and mkfs.py makes it a new one.
        old = tool.Disk(layout=tool.OLD_LAYOUT)
        old.add("hello.txt", open(HELLO_TXT, "rb").read())
        old.add("cat", open(os.path.join(BUILD, "cat"), "rb").read())
        for i in range(20):
            old.add(f"a/b/f{i}.txt", b"file %d\n" % i)
        old.folder("empty", create=True)
        old.save(image)
        m = Machine(image)
        check("an old disk: refused, and why",
              "File system: an older HobbyFS, with names of 23 characters: make the disk again"
              in (m.boot_text or ""), True)
        check("an old disk: ls", m.command("ls"),
              "There's no file system (no disk, or not HobbyFS).\n")
        m.stop()
        upgrade = subprocess.run([sys.executable, MKFS, image], capture_output=True, text=True)
        check("mkfs.py upgrades it", upgrade.stdout.splitlines()[0],
              f"{image}: an older layout: copying its files to a new one")
        check("32 MiB, less a block", os.path.getsize(image), 32 * 1024 * 1024 - 512)
        m = Machine(image)
        check("upgraded: cat", m.command("cat a/b/f19.txt"), "file 19\n")
        check("upgraded: ls a/b", m.command("ls a/b"), free_line(20, 0))
        check("upgraded: the empty folder", m.command("ls empty"), free_line(0, 0))
        m.stop()

        # A disk of the layout of steps 44 to 121 (4 MiB, a FAT of 32 blocks,
        # a journal of 65), but of today's format: the kernel reads it, and
        # uses its journal (since step 165: it has room for a change to the
        # whole of its FAT, 32 blocks, and folders), and mkfs.py makes it a
        # 32 MiB one.
        step44 = tool.Disk(layout=(8192, 1, 32, 33, 16, 114, 49, 65))
        step44.add("hello.txt", open(HELLO_TXT, "rb").read())
        step44.add("cat", open(os.path.join(BUILD, "cat"), "rb").read())
        step44.add("a/b/f.txt", b"deep\n", 1797157327)    # (Step 138: a time.)
        step44.save(image)
        m = Machine(image)
        check("a 4 MiB disk: ls", m.command("ls"), free_line(2, 1))
        check("a 4 MiB disk: journal", m.command("journal").splitlines()[0],
              "Journal: blocks 49 to 113, room for a change of 64 blocks")
        check("a 4 MiB disk: write", m.command("write a/new.txt hi"), "Wrote 3 bytes to a/new.txt\n")
        m.stop()
        upgrade = subprocess.run([sys.executable, MKFS, image], capture_output=True, text=True)
        check("mkfs.py upgrades a 4 MiB disk", upgrade.stdout.splitlines()[0],
              f"{image}: an older layout: copying its files to a new one")
        check("now 32 MiB", os.path.getsize(image), 32 * 1024 * 1024 - 512)
        m = Machine(image)
        check("upgraded: cat a/b/f.txt", m.command("cat a/b/f.txt"), "deep\n")
        check("upgraded: cat a/new.txt", m.command("cat a/new.txt"), "hi\n")
        m.stop()
        check("upgraded: a/b/f.txt changed when it was (step 138)",
              tool.Disk(image).lookup("a/b/f.txt")[6], 1797157327)

        # A disk of steps 137 to 161: a root of 32 blocks, 256 entries. The
        # kernel reads it (the layout is in its superblock); mkfs.py makes
        # it today's, with a root of 512.
        step137 = tool.Disk(layout=(16384, 1, 64, 65, 32, 178, 97, 81))
        step137.add("hello.txt", open(HELLO_TXT, "rb").read())
        step137.add("cat", open(os.path.join(BUILD, "cat"), "rb").read())
        step137.add("a/b/f.txt", b"deep\n")
        step137.save(image)
        m = Machine(image)
        check("a disk of steps 137-161: read", m.command("cat a/b/f.txt"), "deep\n")
        check("...its journal where it is", m.command("journal").splitlines()[0],
              "Journal: blocks 97 to 177, room for a change of 80 blocks")
        m.stop()
        upgrade = subprocess.run([sys.executable, MKFS, image], capture_output=True, text=True)
        check("mkfs.py makes it a root of 512 entries", upgrade.stdout.splitlines()[0],
              f"{image}: an older layout: copying its files to a new one")
        check("...its layout today's", tool.Disk(image).layout, tool.LAYOUT)
        m = Machine(image)
        check("...with its files", m.command("cat hello.txt"), open(HELLO_TXT).read())
        m.stop()

        # A disk of steps 162 to 164: 8 MiB, a root of 512 entries. The
        # kernel reads it, its journal too (room for the 64 blocks of its
        # FAT, and folders); mkfs.py makes it 32 MiB.
        step162 = tool.Disk(layout=(16384, 1, 64, 65, 64, 210, 129, 81))
        step162.add("hello.txt", open(HELLO_TXT, "rb").read())
        step162.add("cat", open(os.path.join(BUILD, "cat"), "rb").read())
        step162.add("a/b/f.txt", b"deep\n")
        step162.save(image)
        m = Machine(image)
        check("an 8 MiB disk of steps 162-164: read", m.command("cat a/b/f.txt"), "deep\n")
        check("...its journal where it is", m.command("journal").splitlines()[0],
              "Journal: blocks 129 to 209, room for a change of 80 blocks")
        check("...written", m.command("write a/new.txt hi"), "Wrote 3 bytes to a/new.txt\n")
        check("...check", m.command("check").splitlines()[-1], "check: no problems")
        m.stop()
        upgrade = subprocess.run([sys.executable, MKFS, image], capture_output=True, text=True)
        check("mkfs.py makes it 32 MiB", upgrade.stdout.splitlines()[0],
              f"{image}: an older layout: copying its files to a new one")
        check("...its layout today's", tool.Disk(image).layout, tool.LAYOUT)
        m = Machine(image)
        check("...with its files", m.command("cat a/new.txt"), "hi\n")
        check("...and room: check", m.command("check").splitlines()[0],
              re.compile(r"check: 4 files, 2 folders, 6\d{4} blocks free"))
        m.stop()
    finally:
        shutil.rmtree(tmp)

    if failed:
        print(f"{failed} file system tests failed")
        sys.exit(1)
    print("All the file system tests passed")


if __name__ == "__main__":
    main()
