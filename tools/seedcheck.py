#!/usr/bin/env python3
"""seedcheck.py - check where seed/hobc and seed/kernel come from.

    python3 tools/seedcheck.py

seed/hobc is a compiler, and seed/kernel a kernel, kept in the repository
as bytes: you can't read them. This checks that they are what their history
says, by building that history again, from the GNU assembler:

  1. At step 18, the compiler was still written in assembly. Check out that
     commit (in a separate folder), and build hobc1 there: the GNU assembler
     builds the assembly compiler, which compiles the Hob one. Those bytes
     are where the compiler's chain starts.
  2. At step 25, the kernel was still assembled by GNU's tools, for the
     last time. Build it there: that's where the kernel's chain starts.
  3. Then, for every commit that changed a seed, in order: check it out,
     put the previous seeds in, and build its compiler (and, from step 26,
     its kernel) with make, which checks that each one rebuilds itself into
     itself. Each seed must be the previous one, unchanged, or exactly what
     was just built.

If every step matches, the seeds are what the sources say, and nothing else.
(Nothing else, as long as you trust the GNU assembler, QEMU, and your
computer: see "Reflections on Trusting Trust", in docs/19-self-hosting.md.)

Your working folder isn't touched: everything happens in a temporary one.
It takes GNU's tools for RISC-V, for steps 1 and 2.
"""

import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
START = "1e6140a"           # step 18: the last commit with the assembly compiler
KERNEL_START = "c697e20"    # step 25: the last kernel GNU's tools assembled


def git(*args):
    return subprocess.check_output(["git", "-C", ROOT] + list(args), text=True).strip()


def kept(commit, path):
    """The file path at commit, or None if it has none."""
    r = subprocess.run(["git", "-C", ROOT, "show", f"{commit}:{path}"],
                       stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    return r.stdout if r.returncode == 0 else None


def build(commit, targets, seeds, tmp):
    """Check out commit in tmp, put the seeds in, make the targets -> their
    bytes."""
    folder = os.path.join(tmp, commit)
    git("worktree", "add", "--detach", "-q", folder, commit)
    try:
        for path, data in seeds.items():
            open(os.path.join(folder, path), "wb").write(data)
        r = subprocess.run(["make", "-C", folder] + targets, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True)
        if r.returncode != 0:
            sys.stdout.write(r.stdout)
            sys.exit(f"{commit}: make {' '.join(targets)} failed")
        return [open(os.path.join(folder, t), "rb").read() for t in targets]
    finally:
        git("worktree", "remove", "--force", folder)


def check(what, previous, built, commit):
    """A commit's seed: the previous one, or what was just built."""
    seed = kept(commit, what)
    if seed == previous:
        print(f"    {what}: the previous one, unchanged; it builds this commit")
    elif seed == built:
        print(f"    {what}: what the previous seeds built here ({len(built)} bytes)")
    else:
        sys.exit(f"    {what} is NOT what the previous seeds build from this commit!")
    return seed


def main():
    tmp = tempfile.mkdtemp(prefix="seedcheck_")
    try:
        print(f"{START}: the assembly compiler builds hobc1 ... ", end="", flush=True)
        hobc = build(START, ["build/user/hobc1"], {}, tmp)[0]
        print(f"{len(hobc)} bytes")
        kernel = None
        commits = git("log", "--reverse", "--format=%h", f"{START}..HEAD", "--",
                      "seed/hobc", "seed/kernel").split()
        for c in commits:
            with_kernel = kept(c, "seed/kernel") is not None
            if with_kernel and kernel is None:
                print(f"{KERNEL_START}: GNU's tools assemble the kernel ... ", end="", flush=True)
                kernel = build(KERNEL_START, ["build/kernel.elf"], {}, tmp)[0]
                print(f"{len(kernel)} bytes")
            print(f"{c}: {git('log', '-1', '--format=%s', c)}")
            if with_kernel:
                built = build(c, ["build/user/hobc", "build/kernel"],
                              {"seed/hobc": hobc, "seed/kernel": kernel}, tmp)
                hobc = check("seed/hobc", hobc, built[0], c)
                kernel = check("seed/kernel", kernel, built[1], c)
            else:
                built = build(c, ["build/user/hobc"], {"seed/hobc": hobc}, tmp)
                hobc = check("seed/hobc", hobc, built[0], c)
        for path, seed in (("seed/hobc", hobc), ("seed/kernel", kernel)):
            current = os.path.join(ROOT, path)
            if seed is not None and open(current, "rb").read() != seed:
                print(f"({path} in your folder differs from the last commit's: not checked)")
        print("The seeds come from the sources, all the way from the GNU assembler.")
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    main()
