#!/usr/bin/env python3
"""asm.py - test the assembler, asm, by running it in hobby_os.

    python3 tests/asm.py               run every test   (make test runs it too)
    python3 tests/asm.py li evil       run only the tests with these names
    python3 tests/asm.py --random 20   and 20 more random programs

There are two kinds of tests:

- tests/asm/NAME.s, the programs user/evil.s, user/fregs.s and user/edit.s (each with
  user/lib.s), the kernel and the boot loader (src/kernel.args and
  src/boot.args list their files), and random
  programs: asm must write the same program, byte for byte, as GNU's tools
  on your computer, the reference:

      riscv64-unknown-elf-as -march=rv64imafd_zicsr_zifencei -mabi=lp64 -mno-relax
      riscv64-unknown-elf-ld -T user/user.ld        (or the test's script)
      riscv64-unknown-elf-objcopy -O binary

  Each one twice: as above, and as NAME_c with compressed instructions,
  asm -march=rv64imac and as -march=rv64imafdc_zicsr_zifencei. (The kernel
  and the loader once: their .args file says which. -mno-relax: see
  docs/24-assembler.md.)

- tests/asm/errors/NAME.s: a file with one mistake. asm's message must be
  NAME.expect. (A new test without one: the output is saved as NAME.expect,
  and shown. Check it!)

A test made of several files names the others on one of its first lines:
"# with: other.s". Those other files aren't tests by themselves. A test
laid out by another linker script than user.ld names it: "# script: x.ld".
The .inc and .ld files of the test's folder go on every disk.

Like run.py, this makes small disks with asm and the files on them, boots
hobby_os in QEMU, and types the commands into its shell:

    hobby> asm evil lib.s evil.s
    hobby> asm @kernel.args
"""

import concurrent.futures
import difflib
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

ASM = os.path.join(ROOT, "build", "user", "asm")
CROSS = "riscv64-unknown-elf-"
GNU_AS = [CROSS + "as", "-mabi=lp64", "-mno-relax"]
# without, with "c". (f and d: fld and fsd, which asm knows since step 72.)
MARCH = {False: "rv64imafd", True: "rv64imafdc"}
USER_LD = os.path.join(ROOT, "user", "user.ld")
SRC = os.path.join(ROOT, "src")
TESTS = os.path.join(ROOT, "tests", "asm")
ERRORS = os.path.join(TESTS, "errors")
LIB = os.path.join(ROOT, "user", "lib.s")

DISK_FILES = 120        # HobbyFS has 128 directory entries


class Test:
    def __init__(self, name, files, expect_path=None, script=USER_LD, more=(), args=None,
                 rvc=False):
        self.rvc = rvc                  # compressed instructions
        if rvc and not args:
            name += "_c"
        self.name = name                # the program asm writes
        self.files = files              # the .s files, in order
        self.script = script            # the linker script
        self.more = list(more)          # other files it needs on the disk
        self.args = args                # asm's arguments, if not the usual
        self.expect_path = expect_path  # an error test: NAME.expect
        self.expected = None
        if expect_path and os.path.exists(expect_path):
            self.expected = open(expect_path).read()
        self.output = None              # what asm printed
        self.program = None             # what it wrote
        self.reference = None           # what GNU wrote

    def command(self):
        if self.args:
            return "asm " + self.args
        script = ""
        if self.script != USER_LD:
            script = "-T " + os.path.basename(self.script) + " "
        if self.rvc:
            script += "-march=rv64imac "
        return f"asm {script}{self.name} " + " ".join(os.path.basename(f) for f in self.files)

    def disk_files(self):
        return [ASM, USER_LD, self.script] + self.files + self.more


def header(path, key):
    """The words of a "# key:" line, in the first lines of a test."""
    for line in open(path).read().split("\n")[:5]:
        if line.startswith(f"# {key}:"):
            return [os.path.join(os.path.dirname(path), f) for f in line[len(key) + 3:].split()]
    return []


def both(tests):
    """Each test, then the same with compressed instructions."""
    return tests + [Test(t.name, t.files, None, t.script, t.more, None, True) for t in tests]


def find_tests(directory, errors):
    tests = []
    names = sorted(f for f in os.listdir(directory) if f.endswith(".s"))
    others = set()
    for f in names:
        others.update(os.path.basename(w) for w in header(os.path.join(directory, f), "with"))
    # Every .inc and .ld file of the folder goes on the disk.
    includes = [os.path.join(directory, f) for f in sorted(os.listdir(directory))
                if f.endswith(".inc") or f.endswith(".ld")]
    for f in names:
        if f in others:
            continue
        path = os.path.join(directory, f)
        script = (header(path, "script") or [USER_LD])[0]
        tests.append(Test(f[:-2], [path] + header(path, "with"),
                          path[:-2] + ".expect" if errors else None, script, includes))
    return tests


def args_test(args_name):
    """The kernel, or the boot loader: asm @kernel.args, which says -T
    linker.ld kernel kernel.s trap.s..., with the .inc files on the disk
    too (and the same for boot.args)."""
    args_path = os.path.join(SRC, args_name)
    words = re.sub(r"#.*", "", open(args_path).read()).split()
    files = [os.path.join(SRC, w) if os.path.exists(os.path.join(SRC, w))
             else os.path.join(ROOT, "build", w)        # build/dtb.s (step 30)
             for w in words if w.endswith(".s")]
    includes = [os.path.join(SRC, f) for f in sorted(os.listdir(SRC)) if f.endswith(".inc")]
    includes += [f[:-len(".s")] + ".inc" for f in files     # build/dtb.inc (step 69)
                 if not f.startswith(SRC) and os.path.exists(f[:-len(".s")] + ".inc")]
    rvc = any(w.startswith("-march=") and "c" in w[11:].split("_")[0] for w in words)
    name = args_name[:-len(".args")]
    return Test(name, files, None, os.path.join(SRC, words[words.index("-T") + 1]),
                includes + [args_path], "@" + args_name, rvc)


def random_program(seed):
    """A random program: li with values of every shape, loads, stores,
    branches and jumps to labels before and after them."""
    r = random.Random(seed)
    regs = ("zero ra sp gp tp t0 t1 t2 s0 s1 a0 a1 a2 a3 a4 a5 a6 a7 "
            "s2 s3 s4 s5 s6 s7 s8 s9 s10 s11 t3 t4 t5 t6").split()

    def value():
        k = r.randrange(6)
        if k == 0:
            v = r.randrange(-3000, 3000)
        elif k == 1:
            v = r.randrange(-2**31, 2**31)
        elif k == 2:
            v = r.randrange(-2**63, 2**63)
        elif k == 3:                    # a few bits, anywhere
            v = r.randrange(1, 1 << 12) << r.randrange(0, 52)
        elif k == 4:                    # zeros at the bottom
            v = r.getrandbits(64) & ~((1 << r.randrange(0, 60)) - 1)
        else:                           # near a power of 2
            v = (1 << r.randrange(0, 63)) + r.randrange(-3, 3)
        return (v + 2**63) % 2**64 - 2**63

    lines = [f"# random program {seed}"]
    for i in range(300):
        lines.append(f"    li      {r.choice(regs)}, {value()}")
    n = 300
    for i in range(n):
        a, b = r.choice(regs), r.choice(regs)
        k = r.randrange(5)
        if k == 0:
            op = f"addi    {a}, {b}, {r.randrange(-2048, 2048)}"
        elif k == 1:
            op = f"s{r.choice('bhwd')}      {a}, {r.randrange(-2048, 2048)}({b})"
        elif k == 2:
            load = "l" + r.choice(["b", "h", "w", "d", "bu", "hu", "wu"])
            op = f"{load:<8}{a}, {r.randrange(-2048, 2048)}({b})"
        elif k == 3:
            branch = "b" + r.choice(["eq", "ne", "lt", "ge", "ltu", "geu", "gt", "le", "gtu", "leu"])
            op = f"{branch:<8}{a}, {b}, L{r.randrange(n)}"
        else:
            op = f"jal     {a}, L{r.randrange(n)}"
        lines.append(f"L{i}: {op}")
    return "\n".join(lines) + "\n"


def random_rvc_program(seed):
    """A random program for compressed instructions: the registers, the
    constants and the offsets they take, near their limits, and branches
    and jumps of every length: to labels near and far (.space between
    them), in another section, in another file (the second file)."""
    r = random.Random(seed)
    creg = "s0 s1 a0 a1 a2 a3 a4 a5".split()
    other = "zero ra sp gp tp t0 t1 t2 a6 a7 s2 s3 s11 t3 t6".split()

    def reg():
        return r.choice(creg) if r.random() < 0.6 else r.choice(other + ["sp"])

    def imm():
        return r.choice([0, 1, -1, 31, -32, 32, -33, 16, -16, 496, -512, 512, 4, 8, 1020,
                         1024, 2047, -2048, r.randrange(-40, 40), r.randrange(-2048, 2048),
                         r.randrange(-32, 32) * 16, r.randrange(0, 260) * 4])

    def offset(size):
        return r.choice([0, size, 2 * size, 124, 128, 248, 252, 256, 504, 508, 512, -size,
                         r.randrange(0, 64) * size, r.randrange(-2048, 2048)])

    n = 400
    labels = [f"L{i}" for i in range(n)]

    def target():
        k = r.randrange(10)
        if k == 0:
            return "E0"                             # another section
        if k == 1:
            return "far_away"                       # another file
        return r.choice(labels)

    def line():
        a, b, c = reg(), reg(), reg()
        k = r.randrange(24)
        if k == 0:
            return f"addi    {a}, {r.choice([a, b, 'sp', 'zero'])}, {imm()}"
        if k == 1:
            return f"addiw   {a}, {r.choice([a, b, 'zero'])}, {imm()}"
        if k == 2:
            v = r.choice([0, 1, 31, 32, 0xfffe0, 0xfffdf, 0xfffff, r.randrange(0, 1 << 20)])
            return f"lui     {a}, {v}"
        if k == 3:
            op = r.choice(["slli", "srli", "srai"])
            return f"{op:<8}{a}, {r.choice([a, b])}, {r.choice([0, 1, 31, 32, 63, r.randrange(64)])}"
        if k == 4:
            return f"andi    {a}, {r.choice([a, b])}, {imm()}"
        if k == 5:
            op = r.choice(["add", "sub", "and", "or", "xor", "addw", "subw", "mul"])
            x, y = r.choice([(a, b), (b, a), (b, c)])
            return f"{op:<8}{a}, {x}, {y}" if r.random() < 0.8 else f"{op:<8}{a}, {b}, {c}"
        if k == 6:
            op = r.choice(["lw", "ld", "lwu", "lh"])
            base = r.choice([b, "sp"])
            return f"{op:<8}{a}, {offset(8 if op == 'ld' else 4)}({base})"
        if k == 7:
            op = r.choice(["sw", "sd", "sb"])
            base = r.choice([b, "sp"])
            return f"{op:<8}{a}, {offset(8 if op == 'sd' else 4)}({base})"
        if k == 8:
            return r.choice([f"mv      {a}, {b}", f"sext.w  {a}, {r.choice([a, b])}",
                             f"neg     {a}, {b}", f"not     {a}, {a}", "nop", "ret",
                             f"jr      {a}", f"jalr    {a}", f"jalr    ra, {a}, 0",
                             f"jalr    zero, 0({a})", "ebreak", "ecall",
                             f"li      {a}, {imm()}", f"li      {a}, {r.randrange(-2**31, 2**31)}"])
        if k in (9, 10, 11):
            op = r.choice(["beqz", "bnez", "beqz", "bnez", "bltz", "bgez"])
            return f"{op:<8}{r.choice([a, a, b])}, {target()}"
        if k in (12, 13):
            op = r.choice(["beq", "bne", "blt", "bgeu", "bgt"])
            return f"{op:<8}{a}, {r.choice([b, 'zero'])}, {target()}"
        if k in (14, 15):
            return f"j       {target()}"
        if k == 16:
            return f"jal     {r.choice(['', 'zero, ', 't0, '])}{target()}"
        if k == 17:
            return f"call    {target()}"
        if k == 18:
            return f".space  {r.choice([2, 4, 100, 240, 1000, 2000, 3800, 4090])}"
        if k == 19:
            return r.choice([f".byte   1{', 2' * r.randrange(3)}\n    .balign {r.choice([8, 16])}",
                             f".half   1\n    .balign {r.choice([2, 4, 8])}"])
        if k == 20:
            return f".option {r.choice(['rvc', 'norvc', 'rvc'])}"
        if k == 21:
            return f"la      {a if a != 'zero' else 't0'}, {target()}"
        return f"add     {a}, {a}, {b}"

    lines = [f"# random program {seed}, for compressed instructions",
             "# with: far_away.s",
             ".section .text.entry",
             "E0: beqz a0, L1",
             "    bnez s0, L2",
             "    j    L3",
             "    j    E0",
             ".text"]
    for i in range(n):
        lines.append(f"L{i}: {line()}")
    lines.append("    .option rvc")
    lines.append("1:  beqz s1, 1b")
    return "\n".join(lines) + "\n"


FAR_AWAY = """# the second file of the random programs for compressed instructions
.global far_away
far_away:
    beqz    s0, far_away
    bnez    a5, 1f
    nop
1:  j       far_away
"""


def gnu(test, tmp):
    """Build test's program with GNU's tools: the reference."""
    objects = []
    march = ["-march=" + MARCH[test.rvc] + "_zicsr_zifencei"]
    for i, f in enumerate(test.files):
        objects.append(os.path.join(tmp, f"{test.name}.{i}.o"))
        subprocess.check_call(GNU_AS + march + ["-I", os.path.dirname(f),     # (build/:
            "-I", os.path.join(ROOT, "build"), f, "-o", objects[-1]])        # step 69)
    elf = os.path.join(tmp, test.name + ".elf")
    subprocess.check_call([CROSS + "ld", "--no-warn-rwx-segments", "-T", test.script]
                          + objects + ["-o", elf], stderr=subprocess.DEVNULL)
    binary = os.path.join(tmp, test.name + ".bin")
    subprocess.check_call([CROSS + "objcopy", "-O", "binary", elf, binary])
    test.reference = open(binary, "rb").read()


WROTE = re.compile(r"^asm: wrote (\S+) \(\d+ bytes\)$", re.M)


def run_group(tests, tmp):
    """Run some tests on one fresh hobby_os."""
    d = tempfile.mkdtemp(dir=tmp)
    files = {}
    for t in tests:
        for f in t.disk_files():
            files[os.path.basename(f)] = f
    image = os.path.join(d, "disk.img")
    subprocess.check_call([sys.executable, MKFS, "--new", image] + list(files.values()),
                          stdout=subprocess.DEVNULL)
    m = Machine(image)
    wrote = []
    for i, t in enumerate(tests):
        out = m.command(t.command())
        if out is None:
            t.output = "(no answer: asm hung or crashed the OS)\n"
            m.stop()
            get(image, wrote, d)
            return run_group(tests[i + 1:], tmp) if i + 1 < len(tests) else None
        t.output = out
        if WROTE.search(out):
            wrote.append(t)
    m.stop()
    get(image, wrote, d)


def get(image, tests, d):
    """Copy the programs asm wrote out of the disk."""
    for t in tests:
        path = os.path.join(d, t.name)
        subprocess.check_call([sys.executable, MKFS, "--get", image, t.name, path],
                              stdout=subprocess.DEVNULL)
        t.program = open(path, "rb").read()


def groups_of(tests):
    """Groups of tests whose files and programs fit on one disk."""
    groups, group, files = [], [], set()
    for t in tests:
        more = set(os.path.basename(f) for f in t.disk_files()) | {t.name}
        if group and len(files | more) + 1 > DISK_FILES:
            groups.append(group)
            group, files = [], set()
        group.append(t)
        files |= more
    if group:
        groups.append(group)
    return groups


def difference(t):
    """Where asm's program and GNU's differ."""
    a, b = t.program, t.reference
    if len(a) != len(b):
        first = f"{len(a)} bytes, GNU's {len(b)} bytes"
    else:
        first = f"{len(a)} bytes, like GNU's"
    for k in range(min(len(a), len(b))):
        if a[k] != b[k]:
            w = k - k % 4
            return (f"{first}; first difference at 0x{0x40000000 + k:x}: "
                    f"asm {a[w:w + 4][::-1].hex()}, GNU {b[w:w + 4][::-1].hex()}")
    return first


def main():
    args = sys.argv[1:]
    count = 2
    if args[:1] == ["--random"] and len(args) > 1:
        count, args = int(args[1]), args[2:]
    names = args
    for f in (KERNEL, ASM):
        if not os.path.exists(f):
            sys.exit(f"{f} is missing: run make first")
    # hobby_os doesn't need GNU's tools any more (step 26), but most of
    # these tests compare asm with them.
    gnu_here = shutil.which(GNU_AS[0]) is not None

    tmp = tempfile.mkdtemp(prefix="hobby_asm_")
    try:
        same = find_tests(TESTS, False)
        same.append(Test("evil", [LIB, os.path.join(ROOT, "user", "evil.s")]))
        same.append(Test("fregs", [LIB, os.path.join(ROOT, "user", "fregs.s")]))   # (step 72)
        same.append(Test("edit", [LIB, os.path.join(ROOT, "user", "edit.s")]))
        far = os.path.join(tmp, "far_away.s")
        open(far, "w").write(FAR_AWAY)
        for seed in range(1, count + 1):
            path = os.path.join(tmp, f"random{seed}.s")
            open(path, "w").write(random_program(seed))
            same.append(Test(f"random{seed}", [path]))
            path = os.path.join(tmp, f"rvc{seed}.s")
            open(path, "w").write(random_rvc_program(seed))
            same.append(Test(f"rvc{seed}", [path, far]))
        same = both(same) + [args_test("kernel.args"), args_test("boot.args")]
        if not gnu_here:
            print(f"{GNU_AS[0]} isn't installed: only the error tests run, not the"
                  " comparisons with GNU's tools.")
            same = []
        errors = find_tests(ERRORS, True)
        tests = same + errors
        if names:
            tests = [t for t in tests if t.name in names]
            if not tests:
                print("No assembler test has these names.")
                sys.exit(0)
        print(f"Running {len(tests)} assembler tests...", flush=True)
        for t in tests:
            if t.expect_path is None:
                gnu(t, tmp)
        with concurrent.futures.ThreadPoolExecutor(os.cpu_count() or 1) as pool:
            for f in [pool.submit(run_group, g, tmp) for g in groups_of(tests)]:
                f.result()
    finally:
        shutil.rmtree(tmp)

    failed = new = 0
    for t in tests:
        if t.expect_path is None:               # The same as GNU?
            if t.program is not None and t.program == t.reference:
                continue
            failed += 1
            print(f"FAIL {t.name}")
            if t.program is None:
                print("     " + t.output.rstrip().replace("\n", "\n     "))
            else:
                print("     " + difference(t))
        elif t.expected is None:
            new += 1
            open(t.expect_path, "w").write(t.output)
            print(f"NEW  {t.name}: saved as its expected output. Check it:")
            print("     " + t.output.replace("\n", "\n     ").rstrip())
        elif t.output != t.expected:
            failed += 1
            print(f"FAIL {t.name}")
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
