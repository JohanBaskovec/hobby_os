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
        run("mkdir abcdefghijklmnopqrstuvwx", "Bad name: 1 to 23 characters, and 127 for a whole path.\n",
            "a name of 24 characters")
        run("mkdir abcdefghijklmnopqrstuvw", "", "a name of 23 characters")
        run("rm abcdefghijklmnopqrstuvw", "")
        # Paths of 127 characters at most: 5 folders of 23 characters make
        # one of 120 ("/" and the name, 5 times). (The shell's lines are
        # 127 characters long at most: a longer path can't be typed.)
        name = "abcdefghijklmnopqrstuvw"
        for i in range(5):
            m.command(f"mkdir {name}")
            m.command(f"cd {name}")
        run("write abcdef x", "Wrote 2 bytes to abcdef\n", "a path of 127 characters")
        run("write abcdefg x", "Bad name: 1 to 23 characters, and 127 for a whole path.\n",
            "a path of 128 characters")
        run("cat ../abcdefg", "cat: ../abcdefg: no such file or folder\n[exited with code 1]\n",
            "a path that's shorter once normalized")
        run("rm abcdef", "")
        for i in range(5):
            m.command("cd ..")
            m.command(f"rm {name}")
        run("ls " + name, "No such file or folder.\n", "and they're gone")
        run("rm /", "Bad name: 1 to 23 characters, and 127 for a whole path.\n")
        run("rm work", "The folder isn't empty.\n")
        run("rm work/sub", "", "rm an empty folder")
        run("ls work", free_line(2, 0))

        # A folder that grows past its first block (16 entries).
        for i in range(20):
            m.command(f"write work/f{i}.txt {i}")
        run("ls work", free_line(22, 0), "a folder of 22 files (2 blocks)")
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

        # A full root: 256 entries.
        files = [HELLO_TXT] + [f"r{i}={HELLO_TXT}" for i in range(254)]
        mkfs(image, files)
        m = Machine(image)
        check("the 256th entry", m.command("mkdir d"), "")
        check("a full root", m.command("write x y"), "The root folder is full.\n")
        check("a folder isn't limited", m.command("write d/x y"), "Wrote 2 bytes to d/x\n")
        m.stop()

        # A full disk: one block left. (Contents from tool.DATA_START: 162
        # since step 122, after the journal.)
        big = os.path.join(tmp, "big")
        open(big, "wb").write(b"x" * (tool.BLOCK_COUNT - tool.DATA_START - 1) * 512)
        mkfs(image, [big])
        m = Machine(image)
        check("mkdir on a full disk", m.command("mkdir d"), "Not enough free space on the disk.\n")
        check("write on a full disk", m.command("write a b"), "Not enough free space on the disk.\n")
        # Deleting it frees a block in each of the FAT's 64 blocks: a
        # change of 65 blocks with the root's, more than the journal held
        # until step 122 (64). It takes 80 now.
        check("rm a file as big as the disk", m.command("rm big"), "")
        check("...a change of 65 blocks", m.command("journal").splitlines()[-1],
              "Changes: 1 since the boot, 65 blocks; the last one, 65 blocks")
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

        # A disk of the old layout (2 MiB, a root of 128 entries, until step
        # 44): the kernel reads it, and mkfs.py makes it a new one.
        old = tool.Disk(layout=tool.OLD_LAYOUT)
        old.add("hello.txt", open(HELLO_TXT, "rb").read())
        old.add("cat", open(os.path.join(BUILD, "cat"), "rb").read())
        for i in range(20):
            old.add(f"a/b/f{i}.txt", b"file %d\n" % i)
        old.folder("empty", create=True)
        old.save(image)
        m = Machine(image)
        check("an old disk: ls", m.command("ls"), free_line(2, 2))
        check("an old disk: a file in a folder", m.command("cat a/b/f19.txt"), "file 19\n")
        m.stop()
        upgrade = subprocess.run([sys.executable, MKFS, image], capture_output=True, text=True)
        check("mkfs.py upgrades it", upgrade.stdout.splitlines()[0],
              f"{image}: an older layout: copying its files to a new one")
        check("8 MiB", os.path.getsize(image), 8 * 1024 * 1024)
        m = Machine(image)
        check("upgraded: cat", m.command("cat a/b/f19.txt"), "file 19\n")
        check("upgraded: ls a/b", m.command("ls a/b"), free_line(20, 0))
        check("upgraded: the empty folder", m.command("ls empty"), free_line(0, 0))
        m.stop()

        # A disk of the layout of steps 44 to 121 (4 MiB, a FAT of 32 blocks,
        # a journal of 65): the kernel reads it, without its journal (80
        # blocks a change now), and mkfs.py makes it an 8 MiB one.
        step44 = tool.Disk(layout=(8192, 1, 32, 33, 16, 114, 49, 65))
        step44.add("hello.txt", open(HELLO_TXT, "rb").read())
        step44.add("cat", open(os.path.join(BUILD, "cat"), "rb").read())
        step44.add("a/b/f.txt", b"deep\n")
        step44.save(image)
        m = Machine(image)
        check("a 4 MiB disk: ls", m.command("ls"), free_line(2, 1))
        check("a 4 MiB disk: journal", m.command("journal"),
              "Journal: none on this disk (changes go to their places directly)\n")
        check("a 4 MiB disk: write", m.command("write a/new.txt hi"), "Wrote 3 bytes to a/new.txt\n")
        m.stop()
        upgrade = subprocess.run([sys.executable, MKFS, image], capture_output=True, text=True)
        check("mkfs.py upgrades a 4 MiB disk", upgrade.stdout.splitlines()[0],
              f"{image}: an older layout: copying its files to a new one")
        check("now 8 MiB", os.path.getsize(image), 8 * 1024 * 1024)
        m = Machine(image)
        check("upgraded: cat a/b/f.txt", m.command("cat a/b/f.txt"), "deep\n")
        check("upgraded: cat a/new.txt", m.command("cat a/new.txt"), "hi\n")
        m.stop()
    finally:
        shutil.rmtree(tmp)

    if failed:
        print(f"{failed} file system tests failed")
        sys.exit(1)
    print("All the file system tests passed")


if __name__ == "__main__":
    main()
