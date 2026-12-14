#!/usr/bin/env python3
"""mk.py - test mk, the make of hobby_os (step 121).

    python3 tests/mk.py             (make test runs it too)

This boots hobby_os with a disk holding hobc, mk and a few tools, writes a
Mkfile and a program there, and checks what mk does:

- the first time, everything is made, in order (prerequisites first);
- then nothing: the fingerprints in .mkstate match;
- mk -n says what it would run, and runs nothing;
- a file changed: what's made from it is made again; a change that makes
  the same program (a comment) stops there ("early cutoff");
- a target asked by name; a target that's no file, made every time;
- hobc -o: a program under another name than its source's;
- the mistakes: no Mkfile, a line that isn't a rule, a command before any
  rule, a second rule for a target, nothing to make a file, a cycle, a
  command that fails (and is made again next time), one that isn't there.
"""

import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS, HOBC, STD      # tools/machine.py

PROGRAMS = [os.path.join(ROOT, "build", "user", p)
            for p in ("mk", "cp", "cat", "echo", "ls", "rm", "cmp", "grep")]

failed = 0


def check(name, ok, output=""):
    global failed
    if ok:
        print(f"ok   {name}")
    else:
        failed += 1
        print(f"FAIL {name}")
        for line in output.splitlines():
            print(f"     | {line}")


HELLO = """import "std";

fn main() -> i64 {
    print("Hello from mk!\\n");
    return 0;
}
"""

MKFILE = """# A Mkfile, for mk.py (step 121).
all: hello.copy

hello: hello.hob std.hob
    hobc hello.hob

hello.copy: hello
    cp hello hello.copy

shout: hello
    hello
"""


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_mk_")
    try:
        image = os.path.join(tmp, "disk.img")
        hello = os.path.join(tmp, "hello.hob")
        again = os.path.join(tmp, "again.hob")
        mkfile = os.path.join(tmp, "Mkfile")
        open(hello, "w").write(HELLO)
        open(again, "w").write(HELLO.replace("Hello from mk!", "Hello again!"))
        open(mkfile, "w").write(MKFILE)
        subprocess.check_call([sys.executable, MKFS, "--new", image, HOBC, STD, hello, again,
                               mkfile] + PROGRAMS, stdout=subprocess.DEVNULL)
        m = Machine(image)

        def run(line, expected, name):
            out = m.command(line)
            check(name, out == expected, out or "")

        run("hobc -o greet hello.hob", "hobc: wrote greet (1285 bytes)\n",
            "hobc -o: the program, under another name")
        run("greet", "Hello from mk!\n", "...it runs")
        run("mk", "hobc hello.hob\nhobc: wrote hello (1285 bytes)\n"
                  "cp hello hello.copy\n1285 bytes copied.\n",
            "mk: the first target, its prerequisites first")
        run("hello.copy", "Hello from mk!\n", "...made")
        run("mk", "mk: nothing to do\n", "mk again: nothing to do")
        out = m.command("cat .mkstate")
        lines = out.splitlines()
        check("....mkstate: a fingerprint for each target made",
              len(lines) == 2 and all(len(l.split()[0]) == 16 for l in lines)
              and [l.split()[1] for l in lines] == ["hello", "hello.copy"], out)

        m.command("echo // a comment >> hello.hob")
        run("mk -n", "hobc hello.hob\ncp hello hello.copy\n",
            "mk -n: a prerequisite changed: what would run")
        run("mk", "hobc hello.hob\nhobc: wrote hello (1285 bytes)\n",
            "a comment: hello made again, into the same bytes: hello.copy isn't")
        run("mk", "mk: nothing to do\n", "...then nothing")
        run("rm hello.copy", "", "a target removed...")
        run("mk", "cp hello hello.copy\n1285 bytes copied.\n", "...made again")

        m.command("cp again.hob hello.hob")
        run("mk", "hobc hello.hob\nhobc: wrote hello (1285 bytes)\n"
                  "cp hello hello.copy\n1285 bytes copied.\n",
            "the program changed: both made again")
        run("hello.copy", "Hello again!\n", "...the new one")
        run("mk shout", "hello\nHello again!\n", "mk shout: a target that's no file...")
        run("mk shout", "hello\nHello again!\n", "...made every time")
        run("mk hello", "mk: nothing to do\n", "mk hello: by name")

        # The mistakes.
        run("mk nothing", "mk: nothing makes nothing, and there's no such file\n"
                          "[exited with code 1]\n", "a target nobody makes")
        m.command("echo oops: hello missing.txt >> Mkfile")
        m.command("echo '    cp hello oops' >> Mkfile")
        run("mk oops", "mk: nothing makes missing.txt (for oops), and there's no such file\n"
                       "[exited with code 1]\n", "a prerequisite nobody makes")
        m.command("echo loop: knot >> Mkfile")
        m.command("echo '    cp hello loop' >> Mkfile")
        m.command("echo knot: loop >> Mkfile")
        m.command("echo '    cp hello knot' >> Mkfile")
        run("mk loop", "mk: loop needs itself (through knot)\n[exited with code 1]\n",
            "a cycle")
        m.command("echo fails: hello >> Mkfile")
        m.command("echo '    grep zzz hello.hob' >> Mkfile")
        run("mk fails", "grep zzz hello.hob\nmk: fails: the command failed (exit code 1)\n"
                        "[exited with code 1]\n", "a command that fails: mk stops")
        run("mk fails", "grep zzz hello.hob\nmk: fails: the command failed (exit code 1)\n"
                        "[exited with code 1]\n", "...and tries again next time")
        m.command("echo absent: hello >> Mkfile")
        m.command("echo '    nowhere hello' >> Mkfile")
        run("mk absent", "nowhere hello\nmk: can't start nowhere: no such file or folder\n"
                         "[exited with code 1]\n", "a command that isn't there")

        m.command("echo not a rule >> Mkfile")
        run("mk", "mk: Mkfile:22: expected target: prerequisites\n[exited with code 2]\n",
            "a line that isn't a rule")
        m.command("echo '    hobc x.hob' > Mkfile")
        run("mk", "mk: Mkfile:1: a command, but no rule above it\n[exited with code 2]\n",
            "a command before any rule")
        m.command("echo a: >> Mkfile")
        run("mk", "mk: Mkfile:1: a command, but no rule above it\n[exited with code 2]\n",
            "...the first mistake")
        m.command("echo a: > Mkfile")
        m.command("echo a: >> Mkfile")
        run("mk", "mk: Mkfile:2: a second rule for this target\n[exited with code 2]\n",
            "two rules for a target")
        run("rm Mkfile", "", "(no Mkfile)")
        run("mk", "mk: no Mkfile here: no such file or folder\n[exited with code 2]\n",
            "no Mkfile")
        # -C: in another folder first (step 124: the Editor's Make).
        run("mkdir sub", "", "(a folder)")
        m.command("echo all: > sub/Mkfile")
        m.command("echo '    echo made in sub' >> sub/Mkfile")
        run("mk -C sub", "echo made in sub\nmade in sub\n", "mk -C: the folder's Mkfile")
        run("mk -C nowhere", "mk: can't go to the folder nowhere: no such file or folder\n"
            "[exited with code 2]\n", "mk -C: no such folder")
        run("mk -C", "mk: -C wants a folder: mk -C src\n[exited with code 2]\n",
            "mk -C: no folder")
        m.stop()
    finally:
        shutil.rmtree(tmp)
    if failed:
        print(f"{failed} of mk's tests failed")
        sys.exit(1)
    print("All of mk's tests passed")


if __name__ == "__main__":
    main()
