#!/usr/bin/env python3
"""seedcheck.py - check where seed/hobc comes from.

    python3 tools/seedcheck.py

seed/hobc is a compiler kept in the repository as bytes: you can't read
it. This checks that it's the compiler its history says, by building that
history again, from the GNU assembler:

  1. At step 18, the compiler was still written in assembly. Check out that
     commit (in a separate folder), and build hobc1 there: the GNU assembler
     builds the assembly compiler, which compiles the Hob one. Those bytes
     are where the chain starts.
  2. Then, for every commit that changed seed/hobc, in order: check it out,
     put the previous seed in, and build its compiler with make (which
     checks that it compiles itself into itself). Its seed must be the
     previous one, unchanged, or exactly the compiler just built.

If every step matches, seed/hobc is what the sources say, and nothing else.
(Nothing else, as long as you trust the GNU assembler, QEMU, and your
computer: see "Reflections on Trusting Trust", in docs/19-self-hosting.md.)

Your working folder isn't touched: everything happens in a temporary one.
"""

import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
START = "1e6140a"       # step 18: the last commit with the assembly compiler


def git(*args):
    return subprocess.check_output(["git", "-C", ROOT] + list(args), text=True).strip()


def build(commit, target, seed, tmp):
    """Check out commit in tmp, put seed in, make target -> its bytes."""
    folder = os.path.join(tmp, commit)
    git("worktree", "add", "--detach", "-q", folder, commit)
    try:
        if seed is not None:
            open(os.path.join(folder, "seed", "hobc"), "wb").write(seed)
        r = subprocess.run(["make", "-C", folder, target], stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True)
        if r.returncode != 0:
            sys.stdout.write(r.stdout)
            sys.exit(f"{commit}: make {target} failed")
        return open(os.path.join(folder, target), "rb").read()
    finally:
        git("worktree", "remove", "--force", folder)


def main():
    tmp = tempfile.mkdtemp(prefix="seedcheck_")
    try:
        print(f"{START}: the assembly compiler builds hobc1 ... ", end="", flush=True)
        seed = build(START, "build/user/hobc1", None, tmp)
        print(f"{len(seed)} bytes")
        commits = git("log", "--reverse", "--format=%h", f"{START}..HEAD", "--", "seed/hobc").split()
        for c in commits:
            title = git("log", "-1", "--format=%s", c)
            print(f"{c}: {title}")
            built = build(c, "build/user/hobc", seed, tmp)
            kept = subprocess.check_output(["git", "-C", ROOT, "show", f"{c}:seed/hobc"])
            if kept == seed:
                print("    its seed: the previous one, unchanged; it builds this commit's hobc")
            elif kept == built:
                print(f"    its seed: the hobc the previous seed built here ({len(built)} bytes)")
            else:
                sys.exit("    its seed is NOT what the previous seed builds from this commit!")
            seed = kept
        current = open(os.path.join(ROOT, "seed", "hobc"), "rb").read()
        if current != seed:
            print("(seed/hobc in your folder differs from the last commit's: not checked)")
        print("seed/hobc comes from the sources, all the way from the GNU assembler.")
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    main()
