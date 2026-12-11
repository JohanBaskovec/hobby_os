# Step 16: The OS's programs, in Hob

**Goal:** the programs that come with hobby_os, written in assembly in
steps 7 to 9, are rewritten in Hob: `hello`, `upper`, `wc`, `cp`, `spin`,
`ticker`, and the biggest one, the text editor. And they're **compiled
inside hobby_os**: when you type `make`, hobby_os boots in QEMU and compiles
them with hobc. The OS now builds part of itself.

**Code:**
[`user/edit.hob`](../user/edit.hob) (the editor, 611 lines instead of
1314), [`user/hello.hob`](../user/hello.hob),
[`upper.hob`](../user/upper.hob), [`wc.hob`](../user/wc.hob),
[`cp.hob`](../user/cp.hob), [`spin.hob`](../user/spin.hob),
[`ticker.hob`](../user/ticker.hob),
[`tools/hobbuild.py`](../tools/hobbuild.py) (compiling a program inside
hobby_os), [`tools/machine.py`](../tools/machine.py) (driving hobby_os in
QEMU, shared with the tests), [`Makefile`](../Makefile),
[`disk/std.hob`](../disk/std.hob) (a few new functions)

## What you'll see

```
$ make
...
python3 tools/hobbuild.py user/edit.hob build/user/edit
    hobc: wrote edit (18400 bytes)
...
```

Then, in hobby_os, everything works as before: `edit`, `wc hello.txt`,
`spin &`, `ticker &`. But the programs' sources are on the disk too, so the
editor can now change **itself**, and be rebuilt without leaving the OS:

```
hobby> edit edit.hob          (change the help line, line 82; Ctrl-S, Ctrl-Q)
hobby> hobc edit.hob
hobc: wrote edit (18400 bytes)
hobby> edit notes.txt         (the new editor, with your help line)
```

## Compiling inside the OS

There's no Hob compiler for your computer: the only one is hobc, a
hobby_os program. So to build `edit`, `make` runs
[`tools/hobbuild.py`](../tools/hobbuild.py), which does what you would do
by hand:

```
user/edit.hob ─┐
disk/std.hob ──┼─ mkfs.py ─> a small disk ─> QEMU: hobby_os boots
build/user/hobc┘                                   hobby> hobc edit.hob
                                                   hobc: wrote edit
                    build/user/edit <─ mkfs.py --get ─┘
```

1. It makes a disk with just hobc, `std.hob` and the source on it.
2. It boots hobby_os in QEMU and types `hobc edit.hob` into the shell,
   exactly as the tests do (the code for that moved from `tests/run.py` to
   [`tools/machine.py`](../tools/machine.py), for both to use).
3. If hobc reports an error, it shows it, and `make` stops:
   ```
   edit.hob:195:5: error: unknown name
   make: *** [Makefile:132: build/user/edit] Error 1
   ```
4. Otherwise it copies the program out of the disk (`mkfs.py --get`) to
   `build/user/edit`, and `make` puts it on `disk.img` with the others.

It takes less than half a second per program, booting included. And it
always gives exactly the same bytes for the same source: hobc doesn't put
dates or random numbers in its output. That's called a **reproducible
build**, and it'll matter in step 19.

In the [`Makefile`](../Makefile), a program in Hob depends on its source,
on `hobc` and on `std.hob`: change any of them, and it's compiled again.

```
$(HOB_BINS): $(BUILD)/user/%: user/%.hob $(BUILD)/user/hobc disk/std.hob | $(KERNEL)
	python3 tools/hobbuild.py $< $@
```

The kernel comes after a `|`: an **order-only** prerequisite. It must be
built first, but changing it doesn't mean compiling every program again.

### Generations

This is how compilers have always come into the world:

```
generation 0   GNU as, on your computer    builds  hobc (assembly), the kernel
generation 1   hobc, inside hobby_os       builds  edit, wc, cp... (Hob)
```

In steps 17 to 19, hobc itself is rewritten in Hob. Generation 0 builds the
assembly hobc, which compiles `hobc.hob` inside hobby_os; that new hobc
then compiles `hobc.hob` again, and should produce the very same bytes. When
it does, the compiler compiles itself, and the reproducible build is what
lets us check it.

## The rewrite

| Program | Assembly | Hob |
|---------|----------|-----|
| hello | 34 lines, 302 bytes | 16 lines, 5668 bytes |
| upper | 47 lines, 349 bytes | 31 lines, 5864 bytes |
| wc | 115 lines, 556 bytes | 38 lines, 6224 bytes |
| cp | 97 lines, 550 bytes | 29 lines, 6160 bytes |
| spin | 30 lines, 242 bytes | 26 lines, 5636 bytes |
| ticker | 43 lines, 285 bytes | 25 lines, 5732 bytes |
| edit | 1314 lines, 4336 bytes | 611 lines, 18400 bytes |

Half the lines, or a third, and each line says more: `buf[gap_end] =
buf[gap_start];` is one line instead of six. The editor's structure didn't
change: the same functions, with the same names, doing the same thing. Its
global variables, which were `.dword`s in the `.bss`, are Hob globals now.
A few things did change:

- **A structure for output.** The assembly kept the screen being built as
  two variables, `outbuf` and `outlen`, with functions `out_str`,
  `out_dec`, `out_char`. The status bar and the "Saved 123 bytes." message
  needed their own copies of the same idea. In Hob, it's one structure, and
  three functions that take a pointer to it:
  ```
  struct Out {
      bytes: []u8,
      len: i64,
  }

  fn put(o: *Out, text: []const u8) { ... }     // also put_char, put_int
  ```
  `screen`, `saved` and the status bar are each an `Out`. The status bar
  got simpler too: the assembly wrote it, then moved its right part to the
  right edge, byte by byte. Now the right part (`line 3/40, column 7`) is
  built first in its own `Out`, so the number of spaces in the middle is
  known before anything is written.
- **The gap grows differently.** The assembly asked `sbrk` for 4 KiB more,
  counting on the buffer being the last thing allocated, so that the new
  memory came right after it. `alloc` in Hob doesn't promise that. So
  [`grow`](../user/edit.hob) moves the text to a new buffer **twice as
  big**. The old one is never given back, but the buffers add up to twice
  the last one at most, and each character is moved only a few times on
  average: doubling is what most growing arrays do (C++'s `vector`,
  Python's lists).
- **Every index is checked.** `buf[gap_end]` is checked against `buf.len`.
  A mistake in the assembly editor would have silently written over other
  memory; in Hob, it stops the program with `panic: index 4100 out of
  bounds (length 4100), line 197`. The same mistake, found at once, with
  its line.
- **The library grew** with what the programs needed:
  [`std.hob`](../disk/std.hob) has `getc_timeout`, `split_word` (the
  arguments' first word, and the rest), `format_int` (a number's digits
  into a buffer: `print_int` uses it), and `try_alloc` (like `alloc`, but
  out of memory, it returns no bytes instead of stopping the program: the
  editor says "Out of memory" and keeps your text).

`wc` and `hello` already had Hob versions on the disk, since step 10; they
moved to `user/`, next to the others. And `hello` says "Hello from Hob!"
now.

### The price: size and speed

Every Hob program is at least 5.6 KB. Where do the bytes go?

- **The runtime**, about 900 bytes: the panic messages, and the code that
  prints them. A program that doesn't import `std` is 908 bytes in all.
- **All of `std`**, about 4.7 KB: its 16 functions are compiled into every
  program that imports it, used or not. `hello` calls one of them.
- **The code itself** is longer. Here's the editor's `move_left`: 18
  instructions, hand-written in assembly, and about 70 from hobc. A piece
  of it, `gap_start -= 1;`:
  ```
  ld    a0, 16(gp)          gap_start
  addi  t0, zero, 1         the 1
  sub   a0, a0, t0
  sd    a0, 16(gp)
  ```
  The assembly did it in one `addi t1, t1, -1`, keeping `gap_start` in a
  register for the whole function. hobc loads it, stores it, and loads it
  again on the next line, and `buf[gap_end] = buf[gap_start]` checks both
  indexes: the slice's pointer and length are pushed on the stack, the
  index compared with the length, the address computed... Each step on its
  own, as in [step 11](11-expressions.md).

Neither matters here: 18 KB on a 2 MiB disk, and redrawing the editor's
screen after a key takes much less time than the key takes to arrive. Code
that's written in an hour and can't overflow a buffer is worth a few
instructions. For the compiler, speed will matter more: that's for step
17, where improving the code generator will itself be Hob code.

## What stays in assembly, and why

- **The kernel.** It reads and writes control registers (`csrw satp`,
  `csrr scause`), its trap entry saves every register before any code can
  run, and it returns with `sret`. Hob has no way to say any of that yet:
  it's in the [language's "later" list](language.md#later). The shell is
  part of the kernel, so it stays too.
- **`evil`**, the badly-behaved program of step 7: it runs a privileged
  instruction and jumps into the kernel's code, which Hob can't express
  either. (It can do the third thing evil does: `*(0x80200000 as *u8)`
  reads the kernel's memory, and the processor refuses, just the same:
  `killed: load page fault ... address 0x0000000080200000`.)
- **hobc and `tokens`**: rewriting the compiler is steps 17 to 19.
- **`user/lib.s`**, the assembly programs' library: only those three use it
  now. Hob programs have their own runtime and `std`.

## Checking it

`make` compiles every program in Hob with the current hobc: a change to the
compiler that breaks one of them stops `make`. And the compiler's tests
still pass:

```bash
make test
```

```
Running 251 tests...
251/251 passed
```

I also tested each program in hobby_os, against what the assembly one did:
the same output for `hello`, `wc`, `cp` (and their mistakes: a missing
argument, a missing file), `upper` (and Ctrl-C), `ticker`, `spin &` with
`ps` and `kill`. For the editor, a script typed keys into it and fed its
output to a terminal emulator, to see the screen: typing, saving, the
arrows, Home, End, Page Up and Down, Delete, Backspace joining two lines,
Ctrl-Q twice with unsaved changes, scrolling down and sideways, a terminal
that doesn't say its size (24 x 80), `edit x &` (refused), and a build with
a 4-byte gap, to make `grow` run again and again.

## Try it

```bash
make run
```

```
hobby> edit notes.txt
hobby> edit edit.hob
hobby> hobc edit.hob
```

- Change the editor from inside the editor: the help line (line 82), or the
  `~` drawn past the end of the text. Save, `hobc edit.hob`, and try it.
- `make` then `make run` brings back the editor from `user/edit.hob`: what
  you change on the disk stays on the disk, until `make` replaces the
  program.

### Exercises

- **Line numbers**: show each line's number in a margin on the left. What
  has to change in `refresh`, and in where the cursor goes?
- **Faster redrawing**: `refresh` calls `count_lines`, which reads the
  whole text, after every key. Keep the number of lines in a variable
  instead, updated when a `\n` is inserted or deleted.
- **Only what's used**: `hello` carries all of `std`. hobc could compile
  only the functions that are called. Why is that hard for a compiler that
  writes code while it reads, and when could it know which functions are
  called?
- **New programs**: `cat`, `rev` (each line backwards), `grep` (the lines
  of a file that contain a word). Add them to `HOB_PROGS` in the Makefile.

## Next

Step 17: **the compiler in Hob**, starting with its lexer. hobc's 9,500
lines of assembly become Hob, compiled first by the assembly hobc inside
hobby_os, then, in step 19, by itself.
