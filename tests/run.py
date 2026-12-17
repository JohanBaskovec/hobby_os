#!/usr/bin/env python3
"""run.py - test the Hob compiler, by running it in hobby_os.

    python3 tests/run.py                  run every test   (or: make test)
    python3 tests/run.py ptrs e05         run only the tests with these names
    python3 tests/run.py -v               show every test's output
    python3 tests/run.py --hobc seed/hobc test another compiler: that file
                                          goes on the disks as hobc
    python3 tests/run.py --save DIR       keep every program compiled, in DIR
                                          (to compare two compilers'
                                          programs with diff -r)

This runs on your computer. For each group of tests it makes a small disk
with hobc, tokens, std.hob, gfx.hob, testing.hob, math.hob and the tests' .hob files on it, boots hobby_os
in QEMU, and types into its shell, as you would:

    hobby> hobc ptrs.hob
    hobby> ptrs

Then it compares what the shell printed with what was expected.

A test is either:
- a file in tests/programs or tests/errors, NAME.hob, with the output
  expected in NAME.expect next to it. The output is what hobc prints (minus
  its "wrote NAME (N bytes)" line, which changes whenever the code
  generator does), then, if it compiled, what the program prints, including
  the shell's "[exited with code N]";
- a file in tests/tokens, NAME.hob: the test is what "tokens NAME.hob"
  prints (the lexer's tokens, or its error), expected in NAME.expect;
- or one of the expressions of tests/exprs.py, generated as a program;
- or the tests of a program of disk/ (DISK_TESTED, step 71), or the
  program itself (DISK_RUN, step 72).

A test whose first line is "// args: x y" runs as "NAME x y". One whose
first line is "// hobc -k" is compiled as a part of the kernel: "hobc -k
NAME.hob", which writes NAME.s and NAME.inc; the test is then what NAME.s
says, but its .word and .byte lines (its labels and its calls of the
kernel's functions), then NAME.inc (its structures, step 69). One whose
first line is "// hobc -t" is compiled with its tests (step 71): "hobc -t
NAME.hob", then NAME_test runs them ("// hobc -t x y": NAME_test x y). A file named lib_*.hob isn't a test:
it's put on every disk, for the tests to import.

A new NAME.hob without a NAME.expect: the output is saved as NAME.expect,
and shown. Check it! From then on, it's what the test must print.
"""

import concurrent.futures
import difflib
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, KERNEL, HOBC, MKFS, STD      # tools/machine.py

TOKENS = os.path.join(ROOT, "build", "user", "tokens")
CAT = os.path.join(ROOT, "build", "user", "cat")     # a program since step 38
GFX = os.path.join(ROOT, "disk", "gfx.hob")    # the graphics library (step 33)
TESTING = os.path.join(ROOT, "disk", "testing.hob")    # for hobc -t (step 71)
MATH = os.path.join(ROOT, "disk", "math.hob")  # floats (step 72)
ORDER = os.path.join(ROOT, "disk", "order.hob")    # sorting anything (step 80)
WINDOW = os.path.join(ROOT, "disk", "window.hob")  # desk's messages (step 100)
WIDGETS = os.path.join(ROOT, "disk", "widgets.hob")    # buttons (step 101)
DIRS = ["tests/programs", "tests/errors", "tests/tokens"]

# The disk has 128 directory entries. Each test takes two (NAME.hob, and the
# program NAME), plus hobc, tokens, std.hob, gfx.hob, testing.hob, math.hob,
# order.hob, window.hob, widgets.hob and the lib_*.hob files.
PER_DISK = 29

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import exprs


class Test:
    def __init__(self, name, source, expect_path=None, expected=None, tool="hobc"):
        self.name = name                # file NAME.hob on the disk
        self.tool = tool                # what runs on it: hobc or tokens
        self.source = source            # its text
        self.expect_path = expect_path  # NAME.expect, or None (generated)
        self.expected = expected        # the expected output, or None (new)
        self.output = None              # what it printed
        self.args = ""                  # "// args: x y" on its first line
        self.kernel = False             # "// hobc -k" on its first line
        self.testing = False            # "// hobc -t" on its first line
        first = source.split("\n", 1)[0]
        if first.startswith("// args:"):
            self.args = " " + first[len("// args:"):].strip()
        if first.strip() == "// hobc -k":
            self.kernel = True
        if first.startswith("// hobc -t"):     # (and perhaps arguments)
            self.testing = True
            rest = first[len("// hobc -t"):].strip()
            self.args = " " + rest if rest else ""


LIBS = []               # tests/*/lib_*.hob: on every disk, for import
# The programs of disk/ that have tests (step 71): their tests are run too,
# "hobc -t NAME.hob" then "NAME_test", expected in tests/programs/disk_NAME.expect.
DISK_TESTED = ["words", "order", "calendar", "calc", "text", "bmp", "compare", "users"]
# And those that are run as they are, with their output expected there too.
DISK_RUN = ["mandel"]


def find_tests():
    tests = []
    for d in DIRS:
        for f in sorted(os.listdir(os.path.join(ROOT, d))):
            if not f.endswith(".hob"):
                continue
            path = os.path.join(ROOT, d, f)
            if f.startswith("lib_"):        # a file to import, not a test
                LIBS.append(path)
                continue
            expect = path[:-4] + ".expect"
            expected = open(expect).read() if os.path.exists(expect) else None
            # (newline="": the source exactly as it is, \r included.)
            tests.append(Test(f[:-4], open(path, newline="").read(), expect, expected,
                              "tokens" if d == "tests/tokens" else "hobc"))
    for name, source, expected in exprs.tests():
        tests.append(Test(name, source, None, expected))
    for name in DISK_TESTED + DISK_RUN:     # (Their tests: hobc -t, step 71.)
        expect = os.path.join(ROOT, "tests", "programs", f"disk_{name}.expect")
        t = Test(name, open(os.path.join(ROOT, "disk", name + ".hob")).read(), expect,
                 open(expect).read() if os.path.exists(expect) else None)
        t.testing = name in DISK_TESTED
        tests.append(t)
    names = [t.name for t in tests]
    for n in names:
        if len(n) + 4 > 47:
            sys.exit(f"{n}.hob: the name is too long for HobbyFS (47 characters)")
    for t in tests:
        if t.testing and len(t.name) + 5 > 47:
            sys.exit(f"{t.name}_test: the name is too long for HobbyFS (47 characters)")
        if names.count(n) > 1:
            sys.exit(f"two tests are named {n}: names must be different")
    return tests


WROTE = re.compile(r"hobc: wrote \S+ \(\d+ bytes\)\n")
# A program the kernel stops (step 70: csr_kernel): its pid depends on what
# ran before it on the machine, its pc on the compiler's code. Not checked.
CRASH = re.compile(r"(\*\*\* \S+ )\(pid \d+\)( killed: [^\n]*?) at 0x[0-9a-f]+,")


COMPILER = HOBC        # what goes on the disks as hobc (--hobc)
SAVE = None             # where to keep the programs compiled (--save)


def run_group(tests, tmp):
    """Run some tests on one fresh hobby_os. If one of them hangs, the
    machine is stopped, and the rest run on a new one."""
    d = tempfile.mkdtemp(dir=tmp)
    compiler = os.path.join(d, "hobc")
    shutil.copy(COMPILER, compiler)
    files = []
    for t in tests:
        files.append(os.path.join(d, t.name + ".hob"))
        open(files[-1], "w", newline="").write(t.source)
    image = os.path.join(d, "disk.img")
    subprocess.check_call([sys.executable, MKFS, "--new", image, compiler, TOKENS, CAT, STD, GFX, TESTING, MATH, ORDER, WINDOW, WIDGETS] + LIBS + files,
                          stdout=subprocess.DEVNULL)
    m = Machine(image)
    compiled = []
    for i, t in enumerate(tests):
        flag = " -k" if t.kernel else " -t" if t.testing else ""
        out = m.command(f"{t.tool}{flag} {t.name}.hob")
        if t.kernel and out is not None and WROTE.search(out):
            ran = m.command(f"cat {t.name}.s")
            inc = m.command(f"cat {t.name}.inc")    # (its structures: step 69)
            out = None if ran is None or inc is None else WROTE.sub("", out) + "".join(
                l + "\n" for l in (ran + inc).split("\n")
                if l and not re.match(r"\s+\.(word|byte)\b", l))
        elif t.kernel:
            pass
        elif t.tool == "hobc" and out is not None and WROTE.search(out):
            program = t.name + ("_test" if t.testing else "")
            compiled.append(program)
            out = WROTE.sub("", out)
            ran = m.command(program + t.args)
            out = None if ran is None else out + CRASH.sub(r"\1(pid N)\2 at ...,", ran)
        if out is None:
            t.output = "(no answer: the test hung or crashed the OS)\n"
            m.stop()
            save(image, compiled)
            return run_group(tests[i + 1:], tmp) if i + 1 < len(tests) else None
        t.output = out
    m.stop()
    save(image, compiled)


def save(image, names):
    """--save: copy the programs compiled out of the disk."""
    if SAVE:
        for name in names:
            subprocess.check_call([sys.executable, MKFS, "--get", image, name,
                                   os.path.join(SAVE, name)], stdout=subprocess.DEVNULL)


def main():
    global COMPILER, SAVE
    args = sys.argv[1:]
    verbose = "-v" in args
    names = []
    while args:
        a = args.pop(0)
        if a in ("--hobc", "--save") and args:
            value = os.path.abspath(args.pop(0))
            if a == "--hobc":
                COMPILER = value
            else:
                SAVE = value
                os.makedirs(SAVE, exist_ok=True)
        elif a != "-v":
            names.append(a)
    for f in (KERNEL, COMPILER, TOKENS):
        if not os.path.exists(f):
            sys.exit(f"{f} is missing: run make first")
    tests = find_tests()
    if names:
        tests = [t for t in tests if t.name in names]
        if not tests:
            print("No compiler test has these names.")
            sys.exit(0)

    print(f"Running {len(tests)} tests...", flush=True)
    groups = [tests[i:i + PER_DISK] for i in range(0, len(tests), PER_DISK)]
    tmp = tempfile.mkdtemp(prefix="hobby_tests_")
    try:
        # Several QEMUs at once, one per processor (each one is one thread).
        with concurrent.futures.ThreadPoolExecutor(os.cpu_count() or 1) as pool:
            for f in [pool.submit(run_group, g, tmp) for g in groups]:
                f.result()
    finally:
        shutil.rmtree(tmp)

    failed = new = 0
    for t in tests:
        if verbose:
            print(f"--- {t.name}\n{t.output}", end="")
        if t.expected is None:
            new += 1
            open(t.expect_path, "w").write(t.output)
            print(f"NEW  {t.name}: saved as its expected output. Check it:")
            print("     " + t.output.replace("\n", "\n     ").rstrip())
        elif t.output != t.expected:
            failed += 1
            print(f"FAIL {t.name}")
            if t.expect_path is None:
                print("     " + t.source.splitlines()[-2].strip())
            for line in difflib.unified_diff(
                    t.expected.splitlines(), t.output.splitlines(),
                    "expected", "got", lineterm="", n=2):
                print("     " + line)
    print(f"{len(tests) - failed - new}/{len(tests)} passed"
          + (f", {failed} failed" if failed else "")
          + (f", {new} new" if new else ""))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
