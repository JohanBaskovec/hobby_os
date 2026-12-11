# Step 26: hobby_os builds itself

**Goal:** the kernel that boots is the one hobby_os assembled. `make`
doesn't use GNU's tools any more: hobby_os builds its compiler, its
programs, its assembler and its kernel, inside itself, starting from two
files kept in the repository, `seed/hobc` and `seed/kernel`. That was the
end goal of the roadmap: a self-hosting OS.

**Code:** [`Makefile`](../Makefile), [`seed/kernel`](../seed/kernel),
[`tools/asmbuild.py`](../tools/asmbuild.py) (`@kernel.args`),
[`tools/seedcheck.py`](../tools/seedcheck.py)

## What you'll see

```
$ make
HOBBY_KERNEL=seed/kernel python3 tools/hobbuild.py --hobc seed/hobc user/hobc.hob build/stage1/hobc ...
    hobc: wrote hobc (93668 bytes)
...
    hobc compiled itself into the same bytes.
HOBBY_KERNEL=seed/kernel python3 tools/hobbuild.py user/asm.hob build/user/asm
    hobc: wrote asm (51188 bytes)
HOBBY_KERNEL=seed/kernel python3 tools/asmbuild.py build/kernel @src/kernel.args
    asm: wrote kernel (21234 bytes)
HOBBY_KERNEL=build/kernel python3 tools/asmbuild.py build/stage2/kernel @src/kernel.args
    asm: wrote kernel (21234 bytes)
cmp build/kernel build/stage2/kernel
    the kernel assembled itself into the same bytes.
...
```

From nothing to everything built: about 9 seconds. Every line runs in
hobby_os, in QEMU. `make run` boots `build/kernel`, and `make test` runs
the tests on it.

To be sure no GNU tool is used, replace them with ones that fail loudly:

```bash
mkdir -p /tmp/nognu
for t in as ld objcopy objdump; do printf '#!/bin/sh\necho "GNU $0 CALLED"; exit 1\n' > /tmp/nognu/riscv64-unknown-elf-$t; chmod +x /tmp/nognu/riscv64-unknown-elf-$t; done
```

```bash
make clean && PATH=/tmp/nognu:$PATH make
```

It builds, and nothing says "CALLED".

## The chicken and the egg

asm runs inside hobby_os. So to assemble the kernel, you need a kernel
that runs. Step 19 met the same problem with the compiler: hobc is written
in Hob, so compiling it takes a Hob compiler. The answer is the same: a
**seed**, a binary kept in the repository, used to build the real thing.

`seed/kernel` is the kernel of step 25, assembled by asm: 21,234 bytes.
Every build runs on it. `tools/machine.py`, which boots hobby_os for the
build scripts, boots the kernel the variable `HOBBY_KERNEL` names, and the
Makefile sets it:

```
SEED_KERNEL := seed/kernel
ON_SEED     := HOBBY_KERNEL=$(SEED_KERNEL)

$(BUILD)/stage1/hobc: $(HOBC_SRCS) seed/hobc | $(SEED_KERNEL)
	$(ON_SEED) python3 tools/hobbuild.py --hobc seed/hobc user/hobc.hob $@ ...
```

The whole build, in order:

```
seed/kernel boots, and runs:
    seed/hobc      compiles hobc          -> build/stage1/hobc
    stage 1        compiles hobc          -> build/user/hobc
    build/user/hobc compiles hobc         -> build/stage3/hobc   (cmp: the same)
    build/user/hobc compiles asm and the other programs
    asm            assembles the kernel   -> build/kernel
build/kernel boots, and runs:
    asm            assembles the kernel   -> build/stage2/kernel (cmp: the same)
```

## Why the second stage

What asm writes depends on asm and on the source files, not on the kernel
it runs on. So when stage 2 isn't the same as stage 1, it's not because the
two kernels differ: it's because the new one is broken. Stage 2 is a test
of the new kernel, a demanding one: it boots, reads 21 files from the disk,
gives asm memory, runs 50 KB of code for a quarter of a second with the
timer interrupting it, writes a file, and gives back exactly the bytes it
should.

It's not a proof. A kernel that fails only on Tuesdays, or only with two
programs at once, passes. That's what `make test` is for, which runs every
test on `build/kernel`.

Why build the programs on the seed, and not on the new kernel? So that a
mistake in the kernel you're changing can't stop you from building the
tools you need to find it. The seed is a kernel that worked.

## When the seed changes

As with `seed/hobc`: rarely. The seed only has to run the build: hobc,
asm, and the files they read and write. It doesn't need to be the newest
kernel. If you change the kernel's scheduler, the seed can stay; the new
scheduler runs in `build/kernel`, and `make test` tries it.

It must change when the build needs something only the new kernel has. Say
you add a system call, and use it in `std.hob`. hobc imports `std.hob`, so
hobc now makes that call, and the seed kernel doesn't know it. Then, as in
step 19:

1. build the new kernel with the old seed (the build's programs don't use
   the new call yet);
2. `make seed`: the kernel and the compiler just built become the seeds;
3. now the build's programs can use the new call.

## Can we trust it?

`seed/kernel` is 21 KB of bytes nobody can read. Step 19's answer was
[`tools/seedcheck.py`](../tools/seedcheck.py): it rebuilds the history of
the seed, from the GNU assembler. It now checks the kernel's chain too:

```
1e6140a: the assembly compiler builds hobc1 ... 121140 bytes
4de0bc5: Step 19 (part 1): hobc compiles itself, from a seed
    seed/hobc: the previous one, unchanged; it builds this commit
8cf491e: Step 19 (part 2): constants' names in globals' values
    seed/hobc: what the previous seeds built here (122008 bytes)
2edd8a4: Step 19: the compiler compiles itself
    seed/hobc: what the previous seeds built here (122008 bytes)
c697e20: GNU's tools assemble the kernel ... 45136 bytes
(step 26): Step 26: hobby_os builds itself
    seed/hobc: the previous one, unchanged; it builds this commit
    seed/kernel: what the previous seeds built here (21234 bytes)
The seeds come from the sources, all the way from the GNU assembler.
```

(18 seconds. In the output, "(step 26)" is this step's commit hash.)

At step 25 (c697e20), GNU's tools assemble the kernel, for the last time.
At step 26, that kernel boots, the build runs on it, and the kernel it
builds must be `seed/kernel`, byte for byte. From then on, each new seed
must be what the previous seeds build.

So GNU's tools are still at the root of the chain, as they built the first
compiler. Who checks GNU's tools? See "Reflections on Trusting Trust" in
[step 19](19-self-hosting.md): at some point, you trust something. What
hobby_os gives you is a short list: QEMU, Python, your computer, and the
GNU assembler (for seedcheck only).

## What went away

The Makefile lost its rules for GNU's `as` and `ld`, `ASFLAGS`, and the
ELF file `build/kernel.elf`. The kernel is now a flat binary, as the
programs are; QEMU loads it at 0x80200000 all the same (step 25).

It's 21,234 bytes, where GNU's was 17,138 in a flat file: no compressed
instructions (step 24). And without an ELF file, `make dump` has no labels
to show: it disassembles the bytes (and the read-only data after the code,
as if it were instructions). An exercise below fixes that.

GNU's tools are still useful, and optional:

- the assembler's tests compare asm with them (without them, only the
  error tests run);
- `make dump` and `make disasm` use their `objdump`;
- `tools/seedcheck.py` starts from them.

## Try it

```bash
make clean && make
```

```bash
make test
```

```bash
make run
```

```
hobby> asm @kernel.args
hobby> shutdown
```

```bash
make kernel-out && cmp build/disk-kernel build/kernel
```

The kernel you just assembled by hand, in the running kernel, is the
running kernel.

### Exercises

- **A symbol map**: make asm write, with `-m kernel.map`, each label and
  its address. Then `make dump` can name the functions (objdump can't read
  it, but a few lines of Python can: see how `tools/profile.py` finds
  function names).
- **A boot loader**: QEMU still loads the kernel from a file on your
  computer. Write a small loader, a kernel of its own, that reads the file
  `kernel` from HobbyFS and jumps to it. Then `asm @kernel.args`,
  `shutdown`, and the next boot runs the kernel you just made, with no
  file copied out of the disk.
- **Compressed instructions** in asm: the kernel would get about 20%
  smaller. The tests would compare with GNU's default flags again.
- **The seeds' size**: `seed/hobc` is step 19's compiler, 122 KB. `make
  seed` would make it 94 KB. What does seedcheck say after that?

## Next

The roadmap is done: hobby_os rebuilds itself from its own sources, with
nothing but itself. What could come next: parts of the kernel written in
Hob (hobc would have to write code the kernel can link with: assembly text
for asm, perhaps), a boot loader, folders in HobbyFS, more than one
processor...
