# Step 25: The kernel, assembled inside hobby_os

**Goal:** hobby_os assembles its own kernel. Its 17 source files are on the
disk, and one command in the shell turns them into the kernel, the same
bytes as GNU's tools make from them. That kernel boots, and passes every
test.

**Code:** [`user/asm.hob`](../user/asm.hob) (the end: ".include", "The
linker script", "main"), [`src/kernel.args`](../src/kernel.args),
[`src/fs.s`](../src/fs.s) and [`tools/mkfs.py`](../tools/mkfs.py) (128
files), [`tests/asm/script.s`](../tests/asm/script.s) and
[`script.ld`](../tests/asm/script.ld), [`tests/asm.py`](../tests/asm.py)

## What you'll see

```
hobby> asm @kernel.args
asm: wrote kernel (21234 bytes)
```

Under a quarter of a second for 5,700 lines. Then, on your computer, copy
it out of the disk and boot it:

```bash
make kernel-out
```

```bash
make run BOOT=build/kernel
```

```
hobby_os 0.11 - booted on hart 0
...
hobby>
```

It's the kernel you were just in, rebuilt by itself. `make test` checks
that it's the same, byte for byte, as GNU's assembler and linker make from
the same files (without compressed instructions, as in step 24), and all
the compiler's tests pass on it:

```bash
HOBBY_KERNEL=build/kernel python3 tests/run.py
```

## What the kernel needs

Step 24's asm could assemble any of the kernel's lines. Three things were
missing around them:

1. **`.include "riscv.inc"`**: 9 of the kernel's files start with it, for
   the constants every file needs (CSR bits, page sizes).
2. **Its own layout**: the kernel isn't a program at 0x40000000. Its
   linker script, [`src/linker.ld`](../src/linker.ld), puts it at
   0x80200000, each part on its own pages, and defines names the code
   uses.
3. **A long command**: `asm -T linker.ld kernel kernel.s trap.s ...` is
   about 150 characters. The shell takes 127.

## .include

`.include` reads another file as if its lines were written there. That's
all it is: no scope of its own. The constants of `riscv.inc` belong to the
file that includes it, so 9 files each get their own copy of them, as with
GNU's assembler.

In asm, it's a recursion. `do_include` saves where it is (the text, the
line, the position, the file name for the error messages), reads the
included file's lines with the same `assemble_lines` as any file, and comes
back:

```
kernel.s, line 21: .include "riscv.inc"
    riscv.inc, lines 1 to 33
kernel.s, line 22...
```

Each included file is read from the disk once, then kept for pass 2. A
file that includes itself would recurse forever: asm stops at 8 levels.

An error in an included file names it:

```
broken.inc:3:19: error: expected ( and a register: 8(sp)
```

## Linker scripts

In step 24, asm put the pieces of the files where `user/user.ld` says,
but the rules were written in asm's code. Now asm reads the script itself,
as GNU's linker does: `user.ld` unless `-T` names another one. That's a
small language of its own:

```
SECTIONS
{
    . = 0x80200000;                 "." is the current address
    __kernel_start = .;             a name, for the code: an address

    __text_start = .;
    .text : {                       an OUTPUT SECTION, made of:
        *(.text.entry)                the .text.entry of each file
        *(.text .text.*)              then their .text
    }
    . = ALIGN(4096);                the next page
    __text_end = .;
    ...
    .bss : {
        . = ALIGN(8);
        __bss_start = .;
        *(.bss .bss.*)
        . = ALIGN(8);
        __bss_end = .;
    }
    . = ALIGN(4096);
    __kernel_end = .;
}
```

The names it defines are used by the kernel's code:

- `__bss_start` and `__bss_end`: at start-up, `kernel.s` writes zeros
  there (`.bss` takes no room in the kernel file, so nobody else does);
- `__text_start`, `__text_end`, `__rodata_start`...: `vm.s` maps the
  code's pages read and execute, the read-only data's pages read only, the
  rest read and write (step 5);
- `__kernel_end`: where the free memory starts, for the page allocator.

asm reads the script once, after pass 1, and does what it says as it reads
it, like a calculator. The size and the alignment of every piece are known
by then. `dot` is "."; an assignment changes it or defines a name;
`*(.text .text.*)` places, in the order of the files, each piece whose
section matches one of the patterns and isn't placed yet (`*` matches any
text: `glob`, a few lines, recursive).

One difficulty: an output section starts at a multiple of the largest
alignment of the pieces it takes. That's known only after reading its
`{ ... }`. So asm reads each output section twice: a **dry run**, which
only notes the alignments, then back to the `{`, for real. hobc's
`compile_function_twice` (step 23) does the same with a function.

The names the script defines go into the table of global names, like
`.global` labels. Pass 2 then finds `__bss_start` as it finds `print`.

## What goes in the file

The file holds the bytes, from the first address to the last, with zeros
in the gaps: what `objcopy -O binary` writes. But what is "the last"?
`.bss` is all zeros. In the kernel, the `.bss` output section comes last,
and isn't in the file: 32 KiB of zeros saved, which `kernel.s` writes into
memory itself. In a program, `user.ld` puts `.bss` *inside* the output
section `.data`, so its zeros *are* in the file, since the kernel loads a
program's file as it is.

So asm marks each output section: does it hold bytes, or only `.bss`? A
section with only `.bss` at the end isn't written. That was the plan, and
two tests failed:

```
FAIL pseudo
     3255 bytes, GNU's 7351 bytes
```

`pseudo.s` has a 4,096-byte `.bss`, and no `.data`. In asm's view, the
output section `.data` had only `.bss` in it, so it was left out. GNU wrote
it. Why? GNU's assembler gives every object file a `.text`, a `.data` and a
`.bss`, even empty. The empty `.data` of `pseudo.o` goes into the output
`.data`, and makes it a section "with contents". And the kernel's `.data`,
where all the pieces are empty? GNU's linker drops an empty output section
altogether. So the rule, in `ld_inputs`:

- an output section has bytes in the file if one of its pieces isn't
  `.bss`, **even an empty one**, and it isn't empty itself;
- a file has a `.text`, a `.data` and a `.bss` (the `exists` field), and
  any other section it names.

A reference implementation is the best documentation: none of this is
written in GNU's manuals, and the two tests found it in a minute.

QEMU loads such a file, a "flat binary", at 0x80200000, where OpenSBI
jumps, as it loads the ELF file `make` builds. An ELF file says where each
part goes; a flat file is one block, and the kernel was written to start
at its first byte (`.text.entry`).

## The arguments in a file

The command is too long for the shell. Instead of making the shell's
lines longer, asm takes its arguments from a file: `@kernel.args` is
replaced by the words of `kernel.args`. GNU's tools and many compilers
do the same (they call it a **response file**), for the same reason:
command lines have limits.

```
# kernel.args - the arguments for asm, to assemble the kernel inside
# hobby_os: "asm @kernel.args". (They don't fit on a line of the shell.)
# The Makefile reads the list of files from here too.

-T linker.ld kernel
kernel.s trap.s dtb.s page.s vm.s timer.s plic.s uart.s console.s disk.s
fs.s proc.s syscall.s shell.s string.s print.s sbi.s
```

The order of the files matters: it's the order of the pieces in each
output section, so another order would give another kernel. The Makefile
takes the list from this file, so GNU's build and asm's can't disagree.

## 128 files

The disk now holds the kernel's 21 files (17 `.s`, 2 `.inc`, `linker.ld`,
`kernel.args`) and `user.ld`: 65 files. HobbyFS had room for 64 (step
6): 4 blocks of directory, 16 entries each. Now 8 blocks, 128 entries.
Two numbers changed: `DIR_BLOCKS` in `tools/mkfs.py`, which makes disks,
and `MAX_DIR_BLOCKS` in `fs.s`, the room the kernel keeps for its copy of
the directory. The kernel reads the directory's size from the superblock,
so old disks, with 4 blocks, still work.

## Tests

`tests/asm.py` has three more kinds of tests:

- **the kernel**: asm's kernel must be GNU's, byte for byte (GNU with
  `-I src`, `-T src/linker.ld`, and the files of `kernel.args`);
- **`script.s`**, laid out by [`script.ld`](../tests/asm/script.ld), a
  script that uses what the kernel's doesn't: sections in another order,
  `ALIGN` inside an output section, a name defined as `. + 0x20`, an
  empty output section, a pattern that matches pieces placed already, `*`
  in an expression, and an `.include`;
- **errors** in scripts and includes: a file that isn't on the disk, a
  file that includes itself, an unknown name in a script, a section the
  script doesn't place, a missing `;`, a name defined twice.

```
Running 39 assembler tests...
39/39 passed
```

As in step 24, deliberate bugs (mutants) checked the tests: no dry run,
empty output sections kept, `.data` not always there, `ALIGN` doing
nothing, the dry run counting pieces placed already. The last one passed
every test: no test had a pattern matching a piece placed already. Now
`script.ld` has one.

## Try it

```
hobby> asm @kernel.args
hobby> ls
```

Change the kernel from inside itself: `edit shell.s`, change the message
of `help`, `asm @kernel.args`, `shutdown`. Then:

```bash
make kernel-out
```

```bash
make run BOOT=build/kernel
```

(`make run` alone boots GNU's kernel again, and replaces the disk's files
that changed on your computer, not `shell.s`.)

### Exercises

- **`PROVIDE`**: GNU's scripts can say `PROVIDE(end = .);`, a name defined
  only if no file defines it. Add it to `ld_assign`.
- **A path for `.include`**: GNU's assembler searches the folders given
  with `-I`. HobbyFS has no folders, but asm could take a prefix:
  `-I kernel/` would read `kernel/riscv.inc`.
- **`.incbin "file"`**: put a file's bytes in the program as they are. A
  program could carry its own picture, or the kernel a small disk.
- **Comments in `@` files**: asm skips `#` to the end of the line. What
  happens with a file named `a#b.s`?

## Next

hobby_os can now build every part of itself: the compiler, the programs,
the kernel. But the kernel that runs is still GNU's, built on your
computer by `make`. Step 26 turns it around: the kernel that boots is the
one hobby_os built, and that kernel rebuilds itself into the same bytes.
