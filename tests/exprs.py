"""exprs.py - expressions, and the value each one must give.

Each expression becomes a program, return (EXPR) as i64;, and the test
checks its exit code. Most are tested twice:

- as written: the compiler computes the value while compiling (constant
  folding), and the program is just li a0, VALUE;
- with every literal passed through a function, n(17) / n(5): the compiler
  can't know the values, so the program computes them when it runs.

Both must give the same value: so the compiler's own computing and the code
it generates agree. Cases marked "runtime" only make sense the second way
(1 / 0 as written is an error at compile time).
"""

import re

CASES = [
    # Precedence and associativity
    ("1 + 2 * 3", 7), ("(1 + 2) * 3", 9), ("10 - 3 - 2", 5), ("100 / 10 / 5", 2),
    ("3 * -2 + 10 / 3 % 2 << 2", -2),
    # Division rounds toward zero; the remainder has the sign of the left side
    ("17 % 5", 2), ("-17 / 5", -3), ("-17 % 5", -2),
    # Shifts and bits
    ("1 << 10", 1024), ("-16 >> 2", -4), ("0x1234_5678_9abc_def0 >> 32", 305419896),
    ("0xf0 & 0x3c", 48), ("0xf0 | 0x0f", 255), ("0xff ^ 0x0f", 240),
    ("6 & 3 == 2", 1), ("~0", -1),
    # Comparisons
    ("1 + 2 == 3", 1), ("2 < 3", 1), ("3 < 2", 0), ("3 <= 3", 1), ("4 > 5", 0),
    ("5 >= 5", 1), ("1 != 2", 1), ("2 != 2", 0), ("-1 < 0", 1),
    # Unary operators
    ("!false", 1), ("!true", 0), ("-(-5)", 5), ("- - 5", 5),
    # && and ||, and their short circuit: the 1 / 0 must never run
    ("true && false", 0), ("true && true", 1), ("false || true", 1),
    ("false || false", 0), ("true || false && false", 1),
    ("(true || false) && false", 0),
    ("false && 1 / 0 == 0", 0, "runtime"), ("true || 1 / 0 == 0", 1, "runtime"),
    ("1 < 2 && 2 < 3 || 1 / 0 == 0", 1, "runtime"),
    # Characters, bools
    ("'A' + 1", 66), ("'\\n'", 10), ("true as i64 + true as i64", 2), ("false", 0),
    # 64-bit wrap-around, and the one division that overflows
    ("0x7fff_ffff_ffff_ffff + 1", -9223372036854775808),
    ("0x8000_0000_0000_0000 / -1", -9223372036854775808),
    ("0x8000_0000_0000_0000 % -1", 0),
    # Loading constants: around the 12-bit and 32-bit limits of li
    ("2047", 2047), ("2048", 2048), ("-2048", -2048), ("-2049", -2049), ("4095", 4095),
    ("0x7fff_f800", 0x7ffff800), ("0x7fff_ffff", 0x7fffffff), ("0x8000_0000", 0x80000000),
    ("0xffff_ffff", 0xffffffff), ("0x1_0000_0000", 0x100000000),
    ("0xffff_ffff_f800", 0xfffffffff800), ("0xffff_ffff_ffff_ffff", -1),
    ("0x7fff_ffff_ffff_f800", 0x7ffffffffffff800), ("-0x8000_0000", -2147483648),
    ("0xdead_beef_0000_0001", 0xdeadbeef00000001 - (1 << 64)),
    # Deep and long
    ("(" * 30 + "42" + ")" * 30, 42),
    (" + ".join(["1"] * 300), 300, "folded"),
    (" + ".join(["1"] * 30), 30, "runtime"),
]

LITERAL = re.compile(
    r"0x[0-9a-fA-F_]+|0b[01_]+|(?<!\w)\d[\d_]*|'(?:\\.|[^'])'|\btrue\b|\bfalse\b")

HELPERS = ("fn n(x: i64) -> i64 { return x; }\n"
           "fn b(x: bool) -> bool { return x; }\n")


def at_runtime(e):
    """1 + 2 -> n(1) + n(2), true -> b(true)."""
    def wrap(m):
        f = "b" if m.group(0) in ("true", "false") else "n"
        return f"{f}({m.group(0)})"
    return LITERAL.sub(wrap, e)


def tests():
    """(name, source, expected output) for each program."""
    out = []
    for i, (e, value, *how) in enumerate(CASES):
        versions = []
        if how != ["runtime"]:
            versions.append(("c", e))               # c: computed by hobc
        if how != ["folded"]:
            versions.append(("r", at_runtime(e)))   # r: at run time
        for mode, expr in versions:
            source = (HELPERS + "fn main() -> i64 {\n"
                      f"    return ({expr}) as i64;\n}}\n")
            # The shell only shows an exit code that isn't 0.
            expected = f"[exited with code {value}]\n" if value else ""
            out.append((f"x{i:02d}{mode}", source, expected))
    return out
