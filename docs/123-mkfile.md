# Step 123: hobby_os's Mkfile

**Goal:** hobby_os makes itself. One command, inside hobby_os, rebuilds
the kernel from its sources, the compiler from its own, and every
program; and each comes out the same bytes as the one the Makefile made
outside.

```
hobby> mk
hobc -k traps.hob
hobc: wrote traps.s (5566 bytes)
hobc: wrote traps.inc (311 bytes)
...
asm @kernel.args
asm: wrote kernel (151584 bytes)
hobc -o hobc2 hobc.hob
hobc: wrote hobc2 (281450 bytes)
hobc2 -o hobc3 hobc.hob
hobc: wrote hobc3 (281450 bytes)
cmp hobc2 hobc3
the same (281450 bytes)
hobc hello.hob
hobc: wrote hello (1397 bytes)
...
hobby> mk
mk: nothing to do
```

68 commands, about 16 seconds in QEMU on the computer the tests run on.

## Everything was already there

Since step 25, the disk has the kernel's sources and `asm` can assemble
them (`asm @kernel.args`). Since step 19, it has the compiler's, and hobc
compiles itself. Every program's source is there too, so you can change
one and run `hobc` on it. What was missing is what the Makefile knows:
which file is made from which, with what command, in what order. Step 121
gave hobby_os `mk`; this step writes its `Mkfile`.

## Written from the Makefile

The Makefile already says all of it, in its own words: `HOB_PROGS`, the
programs written in Hob; `ASM_PROGS`, those in assembly; `src/kernel.args`,
the kernel's files, in order. Copying that into a Mkfile by hand would
work until the first program added to the Makefile and not to the Mkfile.

So `tools/mkfile.py` writes it, from those:

```
$ python3 tools/mkfile.py
wrote disk/Mkfile
```

and `tests/rebuild.py` checks that `disk/Mkfile` is what mkfile.py would
write now. Change the Makefile, forget the Mkfile, and the test says so.

The disk is flat, every file in the root: `user/hob/lexer.hob` is
`lexer.hob` there. So the Mkfile's names are bare file names, and a
program's prerequisites are its source and what it imports, and what
*that* imports. mkfile.py reads the `import "..."` lines and follows
them:

```
desk: desk.hob std.hob gfx.hob window.hob widgets.hob
    hobc desk.hob
```

Change `widgets.hob` and mk makes desk again, and the calculator, and
every other program that imports it, and nothing else.

## The kernel

```
kernel: kernel.args linker.ld kernel.s trap.s traps.s traps.inc fault.s ...
    asm @kernel.args

traps.s: traps.hob
    hobc -k traps.hob
```

The kernel is assembled from the files `kernel.args` lists, in order.
Thirteen of them are written in Hob (step 30): `traps.s` comes from
`traps.hob`, by `hobc -k`, which also writes `traps.inc`, the structures'
offsets for the assembly (step 69). mk has no rules with two targets, so
`traps.inc` is a prerequisite of the kernel with no rule of its own: a
file that's there, because making `traps.s` wrote it.

`mk` puts each part's `hobc -k` first: the kernel's rule lists them, and
prerequisites are made first.

Early cutoff (step 121) works here as it should. A comment in a part
doesn't reach the assembly:

```
hobby> echo // a comment >> spawn.hob
hobby> mk
hobc -k spawn.hob
hobc: wrote spawn.s (6166 bytes)
hobc: wrote spawn.inc (384 bytes)
hobby>
```

`spawn.s` is the same bytes as before, so its fingerprint in the kernel's
rule hasn't changed, and the kernel isn't assembled again. make, which
compares dates, would have: `spawn.s` is newer than `kernel` now.

## The compiler: hobc2 and hobc3

```
compiler: hobc3

hobc2: hobc.hob std.hob lexer.hob emit.hob runtime.hob ...
    hobc -o hobc2 hobc.hob

hobc3: hobc2 hobc.hob std.hob lexer.hob ...
    hobc2 -o hobc3 hobc.hob
    cmp hobc2 hobc3
```

This is what the Makefile does to the compiler outside (stage 1, hobc,
stage 3), and what step 19 did by hand: the compiler on the disk compiles
the sources into hobc2; hobc2 compiles the same sources into hobc3. If
hobc2 is right, hobc3 is the same bytes: `cmp` says so, or returns 1, and
mk stops: "mk: hobc3: the command failed (exit code 1)".

hobc itself is never written over. It's running while hobc2 is made, and
step 74 would keep its old blocks for it anyway, but a compiler that
replaced itself with a broken one would have nothing left to compile the
fix with. `cp hobc2 hobc`, once you trust it.

`hobc -o` (step 121) exists for exactly this.

## The programs

Everything else is made in place: `hobc hello.hob` writes `hello`.
Including `mk`, while mk runs: step 74 again. The running mk keeps the
blocks it was loaded from; the next `mk` is the new one.

## The same bytes

`tests/rebuild.py` makes a disk like `make newdisk` does (the Makefile
now names its files once, `NEWDISK_FILES`, and passes them to the test),
runs `mk -n`, then `mk`, then takes the results off the disk with
`mkfs.py --get`:

- the kernel made inside is `build/kernel`;
- hobc2 and hobc3 are `build/user/hobc`;
- each of the 51 programs is `build/user/`'s.

That's no surprise, once you know how the Makefile works: it builds
everything *inside hobby_os too*, in a QEMU it starts for each
(`tools/hobbuild.py`, `tools/asmbuild.py`). Same compiler, same sources,
same bytes. What's new is that nothing outside is needed: no Python, no
Makefile, no QEMU started for each file. One hobby_os, one disk.

## Tests

`tests/rebuild.py`: disk/Mkfile up to date; `mk -n` on a new disk lists
the 13 parts first, then the kernel, 68 commands in all; `mk` makes
everything, hobc3 the same as hobc2; then nothing to do; a comment in
`spawn.hob` makes `spawn.s` again and nothing more; and every file made
inside is the one made outside.

## Exercises

- `mk boot` makes the boot loader too. QEMU doesn't load it from the
  disk, though: it loads `build/boot`. Why can't the loader load itself?
- Give mk rules with two targets (`traps.s traps.inc: traps.hob`) so the
  `.inc` files have a rule.
- The Mkfile says `programs` are made by `hobc`, the old compiler. Make
  them depend on the compiler too: what happens to "nothing to do" after
  `cp hobc2 hobc`?
