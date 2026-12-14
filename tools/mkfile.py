#!/usr/bin/env python3
"""mkfile.py - write disk/Mkfile: hobby_os's Mkfile, for mk (step 123).

    python3 tools/mkfile.py            write disk/Mkfile
    python3 tools/mkfile.py --check    only check that it's up to date
                                       (tests/rebuild.py does)

disk/Mkfile goes on hobby_os's disk with the rest of disk/, and says how
hobby_os makes itself, inside hobby_os, with mk (user/mk.hob): the kernel
from its sources, the compiler from its own, and every program. It says
the same as the Makefile, which this reads, so it's written from it: the
kernel's files (src/kernel.args), the programs (HOB_PROGS, ASM_PROGS), and
each program's imports (its import lines, and theirs). On the disk, every
file is in the root folder: user/hob/lexer.hob is lexer.hob there.
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.environ.get("MKFILE_OUT", os.path.join(ROOT, "disk", "Mkfile"))


def make_variable(name):
    """A variable of the Makefile, its words (continued lines too)."""
    text = open(os.path.join(ROOT, "Makefile")).read()
    m = re.search(rf"^{name}\s*:=((?:.*\\\n)*.*)$", text, re.M)
    return m.group(1).replace("\\\n", " ").split()


def args_words(name):
    """An asm arguments file's words, without its comments."""
    return re.sub(r"#.*", "", open(os.path.join(ROOT, "src", name)).read()).split()


def source_of(name):
    """Where a .hob that's on the disk comes from, in the repository."""
    for folder in ("user", "user/hob", "disk", "src"):
        path = os.path.join(ROOT, folder, name)
        if os.path.exists(path):
            return path
    return None


def imports(name, seen=None):
    """The .hob files a .hob file needs: itself, and what it imports, and
    so on, each once, in the order they're met."""
    seen = [] if seen is None else seen
    if name in seen:
        return seen
    seen.append(name)
    path = source_of(name)
    if path:
        for imported in re.findall(r'^import\s+"([^"]+)"', open(path).read(), re.M):
            imports(imported + ".hob", seen)
    return seen


def kernel_parts():
    """The kernel's parts written in Hob: src/*.hob, without .hob."""
    return sorted(f[:-len(".hob")] for f in os.listdir(os.path.join(ROOT, "src"))
                  if f.endswith(".hob"))


def mkfile():
    out = []
    put = out.append
    put("# hobby_os, made by hobby_os (step 123): this is its Mkfile, for mk.")
    put("# In the root folder:")
    put("#")
    put("#   mk              everything that changed: the kernel, the compiler,")
    put("#                   the programs")
    put("#   mk kernel       the kernel: then Start, Shut Down, Restart starts it")
    put("#   mk compiler     hobc2, by hobc, then hobc3, by hobc2: the same bytes")
    put("#   mk -n           what it would do")
    put("#")
    put("# mk compares contents, not dates (docs/121-mk.md): the first time, it")
    put("# makes everything; after that, what changed, and what's made from it.")
    put("# (Written by tools/mkfile.py, from the Makefile.)")
    put("")
    put("all: kernel compiler programs")
    put("")

    # The kernel.
    words = args_words("kernel.args")
    script = words[words.index("-T") + 1]
    sources = [w for i, w in enumerate(words)
               if not w.startswith("-") and words[i - 1] != "-T"][1:]
    parts = kernel_parts()
    incs = sorted(f for f in os.listdir(os.path.join(ROOT, "src")) if f.endswith(".inc"))
    needs = ["kernel.args", script]
    for s in sources:
        needs.append(s)
        if s[:-len(".s")] in parts:
            needs.append(s[:-len(".s")] + ".inc")   # (hobc -k writes it too)
    needs += incs
    put("# --- The kernel -------------------------------------------------------")
    put("# asm assembles it from the files kernel.args lists. Those written in")
    put("# Hob are .s files first: hobc -k (docs/30-kernel-in-hob.md).")
    put("")
    put("kernel: " + " ".join(needs))
    put("    asm @kernel.args")
    put("")
    for p in parts:
        put(f"{p}.s: {p}.hob")
        put(f"    hobc -k {p}.hob")
        put("")
    boot = args_words("boot.args")
    boot_script = boot[boot.index("-T") + 1]
    boot_sources = [w for i, w in enumerate(boot)
                    if not w.startswith("-") and boot[i - 1] != "-T"][1:]
    put("# The boot loader. (QEMU loads the one made outside, from build/boot.)")
    put("boot: boot.args " + boot_script + " " + " ".join(boot_sources))
    put("    asm @boot.args")
    put("")

    # The compiler.
    hobc_needs = imports("hobc.hob")
    put("# --- The compiler -----------------------------------------------------")
    put("# hobc, the compiler on the disk, compiles hobc.hob into hobc2; hobc2")
    put("# compiles it again into hobc3, which must be the same bytes: the")
    put("# compiler compiles itself (docs/19-self-hosting.md). hobc itself is")
    put("# left alone, while it runs: cp hobc2 hobc, to use the new one.")
    put("")
    put("compiler: hobc3")
    put("")
    put("hobc2: " + " ".join(hobc_needs))
    put("    hobc -o hobc2 hobc.hob")
    put("")
    put("hobc3: hobc2 " + " ".join(hobc_needs))
    put("    hobc2 -o hobc3 hobc.hob")
    put("    cmp hobc2 hobc3")
    put("")

    # The programs.
    programs = make_variable("HOB_PROGS")
    asm_programs = make_variable("ASM_PROGS")
    put("# --- The programs -----------------------------------------------------")
    put("")
    put("programs: " + " ".join(programs + asm_programs))
    put("")
    for p in programs:
        put(f"{p}: " + " ".join(imports(p + ".hob")))
        put(f"    hobc {p}.hob")
        put("")
    for p in asm_programs:
        put(f"{p}: lib.s {p}.s user.ld")
        put(f"    asm {p} lib.s {p}.s")
        put("")
    return "\n".join(out).rstrip("\n") + "\n"


def main():
    text = mkfile()
    if sys.argv[1:] == ["--check"]:
        if not os.path.exists(OUT) or open(OUT).read() != text:
            sys.exit("disk/Mkfile isn't what the Makefile says: python3 tools/mkfile.py")
        print("disk/Mkfile is up to date")
        return
    open(OUT, "w").write(text)
    print(f"wrote {os.path.relpath(OUT, ROOT)}")


if __name__ == "__main__":
    main()
