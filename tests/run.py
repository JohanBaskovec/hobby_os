#!/usr/bin/env python3
"""run.py - test the Hob compiler, by running it in hobby_os.

    python3 tests/run.py                  run every test   (or: make test)
    python3 tests/run.py ptrs e05         run only the tests with these names
    python3 tests/run.py -v               show every test's output

This runs on your computer. For each group of tests it makes a small disk
with hobc, std.hob and the tests' .hob files on it, boots hobby_os in QEMU, and types
into its shell, as you would:

    hobby> hobc ptrs.hob
    hobby> ptrs

Then it compares what the shell printed with what was expected.

A test is either:
- a file in tests/programs or tests/errors, NAME.hob, with the output
  expected in NAME.expect next to it. The output is what hobc prints (minus
  its "wrote NAME (N bytes)" line, which changes whenever the code
  generator does), then, if it compiled, what the program prints, including
  the shell's "[exited with code N]";
- or one of the expressions of tests/exprs.py, generated as a program.

A test whose first line is "// args: x y" runs as "NAME x y". A file named
lib_*.hob isn't a test: it's put on every disk, for the tests to import.

A new NAME.hob without a NAME.expect: the output is saved as NAME.expect,
and shown. Check it! From then on, it's what the test must print.
"""

import concurrent.futures
import difflib
import os
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KERNEL = os.path.join(ROOT, "build", "kernel.elf")
HOBC = os.path.join(ROOT, "build", "user", "hobc")
MKFS = os.path.join(ROOT, "tools", "mkfs.py")
STD = os.path.join(ROOT, "disk", "std.hob")      # the library, for import "std"
DIRS = ["tests/programs", "tests/errors"]

# The disk has 64 directory entries. Each test takes two (NAME.hob, and the
# program NAME), plus two for hobc and std.hob.
PER_DISK = 30
TIMEOUT = 30            # seconds for one command, at most
PROMPT = b"hobby> "

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import exprs


class Test:
    def __init__(self, name, source, expect_path=None, expected=None):
        self.name = name                # file NAME.hob on the disk
        self.source = source            # its text
        self.expect_path = expect_path  # NAME.expect, or None (generated)
        self.expected = expected        # the expected output, or None (new)
        self.output = None              # what it printed
        self.args = ""                  # "// args: x y" on its first line
        first = source.split("\n", 1)[0]
        if first.startswith("// args:"):
            self.args = " " + first[len("// args:"):].strip()


LIBS = []               # tests/*/lib_*.hob: on every disk, for import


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
            tests.append(Test(f[:-4], open(path).read(), expect, expected))
    for name, source, expected in exprs.tests():
        tests.append(Test(name, source, None, expected))
    names = [t.name for t in tests]
    for n in names:
        if len(n) + 4 > 23:
            sys.exit(f"{n}.hob: the name is too long for HobbyFS (23 characters)")
        if names.count(n) > 1:
            sys.exit(f"two tests are named {n}: names must be different")
    return tests


class Machine:
    """hobby_os running in QEMU, on its own disk image."""

    def __init__(self, image):
        self.p = subprocess.Popen(
            ["qemu-system-riscv64", "-machine", "virt", "-bios", "default",
             "-nographic", "-m", "128M", "-kernel", KERNEL,
             "-global", "virtio-mmio.force-legacy=false",
             "-drive", f"file={image},if=none,format=raw,id=disk0",
             "-device", "virtio-blk-device,drive=disk0,bus=virtio-mmio-bus.0"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL)
        os.set_blocking(self.p.stdout.fileno(), False)
        self.out = b""
        self.wait_prompt(0)

    def wait_prompt(self, start):
        """Read until the shell's prompt appears after position start.
        Returns what came before it, or None after TIMEOUT seconds."""
        end = time.time() + TIMEOUT
        while True:
            i = self.out.find(PROMPT, start)
            if i >= 0:
                text = self.out[start:i]
                self.out = self.out[i + len(PROMPT):]
                return text
            if time.time() > end or self.p.poll() is not None:
                return None
            r, _, _ = select.select([self.p.stdout], [], [], 0.05)
            if r:
                self.out += self.p.stdout.read() or b""

    def command(self, line):
        """Type a command, wait for the next prompt, return what was printed
        (as text, without the command's own echo), or None on a timeout."""
        start = len(self.out)
        for ch in line.encode() + b"\r":
            self.p.stdin.write(bytes([ch]))
            self.p.stdin.flush()
            time.sleep(0.002)
        text = self.wait_prompt(start)
        if text is None:
            return None
        text = text.decode(errors="replace").replace("\r\n", "\n")
        return text.split("\n", 1)[1] if "\n" in text else ""

    def stop(self):
        try:
            self.p.stdin.write(b"\x01x")    # Ctrl-A x: QEMU's "quit".
            self.p.stdin.flush()
            self.p.wait(timeout=2)
        except Exception:
            self.p.kill()
            self.p.wait()


WROTE = re.compile(r"hobc: wrote \S+ \(\d+ bytes\)\n")


def run_group(tests, tmp):
    """Run some tests on one fresh hobby_os. If one of them hangs, the
    machine is stopped, and the rest run on a new one."""
    d = tempfile.mkdtemp(dir=tmp)
    files = []
    for t in tests:
        files.append(os.path.join(d, t.name + ".hob"))
        open(files[-1], "w").write(t.source)
    image = os.path.join(d, "disk.img")
    subprocess.check_call([sys.executable, MKFS, "--new", image, HOBC, STD] + LIBS + files,
                          stdout=subprocess.DEVNULL)
    m = Machine(image)
    for i, t in enumerate(tests):
        out = m.command(f"hobc {t.name}.hob")
        if out is not None and WROTE.search(out):
            out = WROTE.sub("", out)
            ran = m.command(t.name + t.args)
            out = None if ran is None else out + ran
        if out is None:
            t.output = "(no answer: the test hung or crashed the OS)\n"
            m.stop()
            return run_group(tests[i + 1:], tmp) if i + 1 < len(tests) else None
        t.output = out
    m.stop()


def main():
    args = sys.argv[1:]
    verbose = "-v" in args
    names = [a for a in args if a != "-v"]
    for f in (KERNEL, HOBC):
        if not os.path.exists(f):
            sys.exit(f"{f} is missing: run make first")
    tests = find_tests()
    if names:
        tests = [t for t in tests if t.name in names]
        if not tests:
            sys.exit("no test has these names")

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
