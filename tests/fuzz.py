#!/usr/bin/env python3
"""fuzz.py - test the code generator with random programs.

    python3 tests/fuzz.py                 100 random programs   (or: make fuzz)
    python3 tests/fuzz.py --count 500 --seed 7
    python3 tests/fuzz.py --ref seed/hobc --hobc build/user/hobc

The tests in tests/programs check what their authors thought of. This makes
programs nobody wrote: random expressions nested up to 7 deep, with calls,
indexes, fields, && and || (in values and in conditions), op=, loops,
if/else, local variables of every integer type, constants at the edges of
what fits in an instruction (2047, 2048, -2049...). Each one is compiled
and run twice, in hobby_os: by the compiler being tested (--hobc,
build/user/hobc by default) and by a reference compiler (--ref, seed/hobc
by default: an older code generator). The two must print exactly the same
thing.

Nobody has to know what the programs should print: two compilers that
disagree mean that one of them is wrong. That's "differential testing".
It found a bug in step 20 that the tests and the self-compile both missed
(docs/20-temporaries.md).

A program that differs is saved in build/fuzz/, with what each compiler's
version printed. The same --seed makes the same programs again.

When the reference IS the compiler being tested (after "make seed"), this
checks nothing: give another --ref, an older hobc (git show
<commit>:seed/hobc > old_hobc).
"""

import concurrent.futures
import os
import random
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS, STD          # tools/machine.py

PER_DISK = 25           # programs per disk (each one is 2 files, of 64)


# --- Random programs ----------------------------------------------------------

class Gen:
    """Makes one random program. Everything random comes from self.r, so a
    seed always makes the same program."""

    EDGES = [0, 1, 2, 3, 5, 7, 8, 63, 64, 100, 255, 256, 2047, 2048, -1, -2,
             -2048, -2049, 4095, 65535, 0x7fffffff, -0x80000000]
    COMPARE = ["<", "<=", ">", ">=", "==", "!="]

    def __init__(self, seed):
        self.r = random.Random(seed)
        # The variables an expression can use, by type, in the current
        # function (main or work), and those a statement can change (not a
        # loop's counter: the loop would never end).
        self.vars = {}
        self.changeable = {}
        self.names = 0                  # for new variables' names

    def chance(self, p):
        return self.r.random() < p

    def pick(self, items):
        return self.r.choice(items)

    def number(self):
        if self.chance(0.7):
            return str(self.pick(self.EDGES))
        return str(self.r.randrange(-5000, 5000))

    def leaf(self, t):
        if t == "i64":
            if self.chance(0.3):
                return self.number()
            slices = []
            if "t.len" in self.vars["i64"]:     # (work's t: 4 bytes or more)
                slices = ["(t[(%s & 3)] as i64)" % self.pick(self.vars["i64"])]
            return self.pick(self.vars["i64"] + slices + ["arr[%d]" % self.r.randrange(8),
                                                          "arr[(%s & 7)]" % self.pick(self.vars["i64"]),
                                                          "g"])
        if t == "u8":
            if self.chance(0.3):
                return "(%d as u8)" % self.r.randrange(256)
            return self.pick(self.vars["u8"] + ["bytes[%d]" % self.r.randrange(4)])
        if self.chance(0.3):                                    # i32
            return "(%d as i32)" % self.r.randrange(-3000, 3000)
        return self.pick(self.vars["i32"])

    def cond(self, d):
        """A bool expression."""
        x = self.r.random()
        if d <= 0 or x < 0.3:
            right = self.number() if self.chance(0.5) else self.expr("i64", d - 2)
            return "(%s %s %s)" % (self.expr("i64", d - 1), self.pick(self.COMPARE), right)
        if x < 0.5:
            return "(%s && %s)" % (self.cond(d - 1), self.cond(d - 1))
        if x < 0.7:
            return "(%s || %s)" % (self.cond(d - 1), self.cond(d - 1))
        if x < 0.8:
            return "!%s" % self.cond(d - 1)
        if x < 0.9:
            return "flags[(%s) & 3]" % self.expr("i64", d - 1)
        return "(%s == %s)" % (self.cond(d - 1), self.cond(d - 1))

    def condition(self, d):
        """An if's or a while's condition, the way people write them:
        a < b && c != 0 || !d, without parentheses, so that && and || make
        jumps and each comparison is one branch (step 23). (cond's are all
        in parentheses: values.)"""
        terms = []
        for _ in range(self.r.randrange(1, 4)):
            terms.append(" && ".join(self.cond_side(d) for _ in range(self.r.randrange(1, 4))))
        return " || ".join(terms)

    def cond_side(self, d):
        """A side of && or ||: a comparison (signed or unsigned, with a
        constant or not), !x, a bool, a constant, or a value in ()."""
        x = self.r.random()
        if x < 0.45:
            right = self.number() if self.chance(0.5) else self.expr("i64", d - 2)
            return "%s %s %s" % (self.expr("i64", d - 1), self.pick(self.COMPARE), right)
        if x < 0.6:
            t = self.pick(["u8", "i32"])
            if t == "u8" and self.chance(0.5):
                right = str(self.r.randrange(256))
            else:
                right = self.expr(t, d - 2)
            return "%s %s %s" % (self.expr(t, d - 1), self.pick(self.COMPARE), right)
        if x < 0.7:
            return "!%s" % self.cond(d - 1)
        if x < 0.8:
            return "flags[(%s) & 3]" % self.expr("i64", d - 1)
        if x < 0.83:
            return self.pick(["true", "false"])
        return self.cond(d - 1)

    def expr(self, t, d):
        """An expression of type t (i64, u8 or i32), d levels deep at most."""
        if d <= 0 or self.chance(0.15):
            return self.leaf(t)
        x = self.r.random()
        if t == "i64":
            if x < 0.10:
                return "id(%s)" % self.expr(t, d - 1)
            if x < 0.15:
                return "f3(%s, %s, %s)" % (self.expr(t, d - 1), self.expr(t, d - 2), self.expr(t, d - 2))
            if x < 0.19:
                return 'f8(%s, "%s", %s, %s, %s, %s)' % (
                    self.expr(t, d - 2), "x" * self.r.randrange(4), self.expr(t, d - 2),
                    self.expr(t, d - 3), self.expr(t, d - 3), self.expr(t, d - 3))
            if x < 0.23:
                return "arr[(%s) & 7]" % self.expr(t, d - 1)
            if x < 0.26:
                return "(%s as i64)" % self.expr(self.pick(["u8", "i32"]), d - 1)
            if x < 0.34:
                return "pick(%s, %s, %s)" % (self.cond(d - 1), self.expr(t, d - 2), self.expr(t, d - 2))
            if x < 0.38:
                return "(%s + pick(%s, %s, %s))" % (self.expr(t, d - 1), self.cond(d - 1),
                                                    self.expr(t, d - 2), self.expr(t, d - 2))
            if x < 0.41:
                return "*r"                     # a local whose address is taken
        op = self.pick(["+", "-", "*", "&", "|", "^", "<<", ">>", "+", "-"])
        left = self.expr(t, d - 1)
        if op in ("<<", ">>"):
            right = self.pick(["3", "1", "0", "7", "63", "65", "(%s & 7)" % self.expr(t, d - 2)])
        else:
            right = self.expr(t, d - 1)
        return "(%s %s %s)" % (left, op, right)

    def statement(self, depth, out, indent):
        """One random statement (or a few), into out."""
        pad = "    " * indent
        x = self.r.random()
        if x < 0.35:
            t = self.pick(["i64", "i64", "u8", "i32"])
            e = self.expr(t, self.r.randrange(2, 7))
            if t == "i64":
                out.append(pad + "show(%s);" % e)
            else:
                out.append(pad + "show((%s) as i64);" % e)
        elif x < 0.38 and "t.len" in self.vars["i64"]:
            out.append(pad + "if t.len > 4 { t = t[1..]; }")    # (A slice changes.)
        elif x < 0.6:
            t = self.pick(["i64", "i64", "u8", "i32"])
            target = self.pick(self.changeable[t])
            if t == "i64" and self.chance(0.3):
                target = self.pick(["arr[(%s & 7)]" % self.pick(self.vars["i64"]), "*r", "g"])
            op = self.pick(["", "+", "-", "^", "|", "&", "*", "<<", ">>"])
            if op in ("<<", ">>"):
                value = str(self.r.randrange(8))
            else:
                value = self.expr(t, 3)
            out.append(pad + "%s %s= %s;" % (target, op, value))
        elif x < 0.7 and depth > 0:
            out.append(pad + "if %s {" % self.condition(3))
            self.block(depth - 1, out, indent + 1)
            out.append(pad + "} else {")
            self.block(depth - 1, out, indent + 1)
            out.append(pad + "}")
        elif x < 0.8 and depth > 0:
            v = self.new_name("i")
            t = self.pick(["i64", "u8", "i32"])
            out.append(pad + "for %s: %s in %d..%s {" % (v, t, self.r.randrange(3),
                                                        self.pick(["3", "5", "(%s & 3)" % self.pick(self.vars[t])])))
            self.vars[t].append(v)
            self.block(depth - 1, out, indent + 1, loop=True)
            self.vars[t].remove(v)
            out.append(pad + "}")
        elif x < 0.87 and depth > 0:
            v = self.new_name("n")                      # A while loop that
            out.append(pad + "%s: i64 = %d;" % (v, self.r.randrange(1, 5)))   # ends.
            if self.chance(0.5):
                out.append(pad + "while %s > 0 {" % v)
            else:                                   # (Still ends: v > 0 &&...)
                out.append(pad + "while %s > 0 && (%s) {" % (v, self.condition(2)))
            out.append(pad + "    %s -= 1;" % v)
            self.vars["i64"].append(v)
            self.block(depth - 1, out, indent + 1, loop=True)
            self.vars["i64"].remove(v)
            out.append(pad + "}")
        elif depth > 0:
            v = self.new_name("v")                      # A block with its own
            t = self.pick(["i64", "u8", "i32"])         # variable.
            out.append(pad + "{")
            out.append(pad + "    %s: %s = %s;" % (v, t, self.expr(t, 3)))
            self.vars[t].append(v)
            self.changeable[t].append(v)
            self.block(depth - 1, out, indent + 1)
            self.vars[t].remove(v)
            self.changeable[t].remove(v)
            out.append(pad + "}")
        else:
            out.append(pad + "show(%s);" % self.expr("i64", 3))

    def new_name(self, prefix):
        self.names += 1
        return "%s%d" % (prefix, self.names)

    def block(self, depth, out, indent, loop=False):
        for _ in range(self.r.randrange(1, 4)):
            self.statement(depth, out, indent)
        if loop and self.chance(0.2):
            out.append("    " * indent + "if %s { %s; }" % (self.condition(2), self.pick(["break", "continue"])))

    def function_body(self, statements):
        out = []
        for _ in range(statements):
            self.statement(2, out, 1)
        return out

    def program(self):
        lines = [HEADER]
        # work: 4 parameters (one a slice) and 14 locals, more than there
        # are registers to keep variables in.
        self.vars = {"i64": ["x", "y", "w0", "w1", "w2", "w3", "w4", "w5", "w6", "w7"],
                     "u8": ["z", "w8", "w9"], "i32": ["w10", "w11", "w12", "w13"]}
        self.changeable = {t: list(v) for t, v in self.vars.items()}
        self.vars["i64"].append("t.len")
        lines.append("fn work(x: i64, t: []const u8, y: i64, z: u8) -> i64 {")
        lines.append("    q: i64 = x;")
        lines.append("    r: *i64 = &q;")
        everything = self.vars
        for i in range(8):              # Each one with those declared before.
            self.vars = {"i64": ["x", "y"] + ["w%d" % j for j in range(i)], "u8": ["z"], "i32": ["(-7 as i32)"]}
            lines.append("    w%d: i64 = %s;" % (i, self.expr("i64", 2)))
        self.vars = everything
        lines.append("    w8: u8 = z;")
        lines.append("    w9: u8 = %d;" % self.r.randrange(256))
        for i in range(10, 14):
            lines.append("    w%d: i32 = %d;" % (i, self.r.randrange(-100000, 100000)))
        lines += self.function_body(4)
        lines.append("    return w0 + w1 * 3 + w7 - q + (w8 as i64) + (w12 as i64) + t.len;")
        lines.append("}")
        lines.append("")
        self.vars = {"i64": ["a", "b", "c", "p.x", "pp.y", "s.len"],
                     "u8": ["k", "s[1]"], "i32": ["m", "m2"]}
        self.changeable = {"i64": ["a", "b", "c", "p.x", "pp.y"], "u8": ["k"], "i32": ["m", "m2"]}
        lines.append(MAIN)
        lines += self.function_body(10)
        lines.append('    show(work(a, "abcdefgh", b, k) + work(%s, s, c, (%s) as u8));' % (self.expr("i64", 3), self.expr("i64", 2)))
        lines.append("    show(a + b + c + arr[0] + arr[2] + p.x + q + (k as i64) + (m as i64));")
        lines.append("    return 0;")
        lines.append("}")
        return "\n".join(lines) + "\n"


HEADER = '''import "std";

fn id(x: i64) -> i64 { return x; }
fn f3(x: i64, y: i64, z: i64) -> i64 { return x - y * 3 + (z ^ 5); }
fn f8(x: i64, s: []const u8, y: i64, z: i64, u: i64, v: i64) -> i64 {
    return x + s.len * 7 - y + (z << 1) - u * 3 + (v & 255);
}
fn pick(c: bool, x: i64, y: i64) -> i64 {
    if c {
        return x;
    }
    return y;
}
fn show(n: i64) {
    print_int(n);
    print_char('\\n');
}

struct P { x: i64, y: i64, }
arr: [8]i64 = { 3, -1, 2047, 2048, -2049, 100, 7, 0x12345 };
bytes: [4]u8 = { 1, 200, 255, 17 };
flags: [4]bool = { true, false, false, true };
g: i64 = -77;
'''

MAIN = '''fn main() -> i64 {
    a: i64 = 12;
    b: i64 = -3;
    c: i64 = 1000;
    k: u8 = 250;
    m: i32 = -70000;
    m2: i32 = 123;
    s: []const u8 = "hello";
    p: P;
    p.x = 5;
    p.y = -6;
    pp: *P = &p;
    q: i64 = 4;
    r: *i64 = &q;'''


# --- Running them -------------------------------------------------------------

def run_group(compiler, group, tmp):
    """Compile and run some programs with a compiler, on one hobby_os.
    -> {name: what the shell printed}"""
    d = tempfile.mkdtemp(dir=tmp)
    hobc = os.path.join(d, "hobc")
    shutil.copy(compiler, hobc)
    files = []
    for name, text in group:
        files.append(os.path.join(d, name + ".hob"))
        open(files[-1], "w").write(text)
    image = os.path.join(d, "disk.img")
    subprocess.check_call([sys.executable, MKFS, "--new", image, hobc, STD] + files,
                          stdout=subprocess.DEVNULL)
    m = Machine(image)
    results = {}
    for name, _ in group:
        out = m.command(f"hobc {name}.hob")
        if out is not None and "hobc: wrote" in out:
            ran = m.command(name)
            out = None if ran is None else "(compiled)\n" + ran
        if out is None:                 # It hung: a new machine for the rest.
            out = "(no answer)\n"
            m.stop()
            m = Machine(image)
        results[name] = out
    m.stop()
    return results


def main():
    args = sys.argv[1:]
    options = {"--seed": None, "--count": "100", "--ref": "seed/hobc", "--hobc": "build/user/hobc"}
    while args:
        a = args.pop(0)
        if a not in options or not args:
            sys.exit(__doc__.strip().split("\n\n")[0])
        options[a] = args.pop(0)
    seed = int(options["--seed"]) if options["--seed"] else random.randrange(1000000)
    count = int(options["--count"])
    ref = os.path.join(ROOT, options["--ref"])
    hobc = os.path.join(ROOT, options["--hobc"])
    for f in (ref, hobc):
        if not os.path.exists(f):
            sys.exit(f"{f} doesn't exist (make builds build/user/hobc)")

    cases = [("r%03d" % i, Gen(seed * 100000 + i).program()) for i in range(count)]
    groups = [cases[i:i + PER_DISK] for i in range(0, len(cases), PER_DISK)]
    print(f"{count} random programs (--seed {seed}), with {options['--hobc']} and {options['--ref']}...")
    tmp = tempfile.mkdtemp(prefix="hobfuzz_")
    got, expected = {}, {}
    try:
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            mine = [pool.submit(run_group, hobc, g, tmp) for g in groups]
            refs = [pool.submit(run_group, ref, g, tmp) for g in groups]
            for f in mine:
                got.update(f.result())
            for f in refs:
                expected.update(f.result())
    finally:
        shutil.rmtree(tmp)

    bad = [name for name, _ in cases if got[name] != expected[name]]
    ran = sum(1 for name, _ in cases if expected[name].startswith("(compiled)"))
    if bad:
        out = os.path.join(ROOT, "build", "fuzz")
        os.makedirs(out, exist_ok=True)
        texts = dict(cases)
        for name in bad:
            open(os.path.join(out, name + ".hob"), "w").write(texts[name])
            open(os.path.join(out, name + ".got"), "w").write(got[name])
            open(os.path.join(out, name + ".expected"), "w").write(expected[name])
            print(f"DIFFERENT {name}: see build/fuzz/{name}.hob, .got and .expected")
    print(f"{count - len(bad)}/{count} the same ({ran} compiled and ran)")
    if ran < count * 0.9:
        print("(Fewer than 90% compiled: the generator makes programs Hob refuses. Fix it.)")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
