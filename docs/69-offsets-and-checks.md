# Step 69: structures for the assembly, and checks at compile time

**Goal:** the kernel's assembly gets the sizes and offsets of the Hob
structures from the compiler, instead of copies kept by hand. And a
program can ask the compiler to check something: `static_assert`.

## Two copies of the same number

Since step 30, parts of the kernel are written in Hob. Their state lives
in the assembly's `.bss`, because a part of the kernel has no globals of
its own: `disk.s` keeps `cache.hob`'s block cache, `fs.s` the journal,
`network.s` the sockets. So the assembly needs each structure's size:

```
.equ CACHE_BYTES,       71728   # size_of(Cache), cache.hob: cache_init checks
...
block_cache:    .space CACHE_BYTES
```

Add a field to `Cache` and `71728` is wrong: the cache writes past its
room, over whatever comes next. Nothing would say so, so each pair got a
check at boot:

```
fn cache_init(c: *Cache, bytes: i64) -> bool {
    return bytes == size_of(Cache);
}
```

and a panic in the assembly if it's false. Nine structures were shared
this way. Seven had such a check, each in its own style: some wanted the
size exactly, some only enough room; four stopped the kernel, three went
on without a screen, a keyboard or a network. Two had no check at all:
the GPU's (`GPU_ROOM`, 512 bytes) and the command line's (`CL_ROOM`,
4096). And the room was usually generous, just in case: 26 544 bytes of
the kernel's memory went to "just in case".

Two copies of a number, and code to check that they agree, when the
compiler knows the number. Better: let the compiler write it.

## hobc -k writes NAME.inc

`hobc -k cache.hob` writes `cache.s`, as before, and now `cache.inc`
too (`write_inc`, in `hobc.hob`):

```
# cache.inc - written by hobc -k from cache.hob: change that file, not this one.
# Its structures' sizes and their fields' offsets, for the assembly
# (docs/69-offsets-and-checks.md).

.equ Cache.SIZE, 71728
.equ Cache.sector, 0
.equ Cache.chain, 16384
...
.equ Cache.hits, 71704
```

For each structure that the file itself declares (not one from a file it
imports, not a union), its size and each field's offset. The assembly
includes it like `riscv.inc`:

```
.include "cache.inc"            # Cache.SIZE: hobc -k writes it (step 69)
...
block_cache:    .space Cache.SIZE   # The block cache: cache.hob's Cache
```

`Cache.SIZE` is one name for asm: a `.` can be in a name (`.Lloop`
starts with one). It reads like Hob, `c.hits` is `Cache.hits(a0)`.

It's what Linux does with `asm-offsets.c`: a C file that the build
compiles only to extract `sizeof` and `offsetof` values from it, written
into a header for the assembly. hobc doesn't need the trick: it's our
compiler, it can just write them.

### What it removes

| | before | now | |
|---|---|---|---|
| `disk.s` | `CACHE_BYTES` 71 728 | `Cache.SIZE` 71 728 | `cache_init` and its panic: gone |
| `fs.s` | `JOURNAL_BYTES` 33 832 | `Journal.SIZE` 33 832 | `journal_init`'s `bytes`, its check and panic |
| `files.s` | `FILES_ROOM` 24 576 | `Files.SIZE` 21 328 | `files_setup`'s check and panic |
| `display.s` | `GPU_ROOM` 512 | `Gpu.SIZE` 152 | (was never checked) |
| `display.s` | `SCREEN_ROOM` 12 288 | `Screen.SIZE` 8 384 | `screen_init`'s `room` |
| `keyboard.s` | `KBD_ROOM` 1 024 | `Keyboard.SIZE` 512 | `kbd_init`'s `room` |
| `network.s` | `CARD_ROOM` 40 960 | `NetCard.SIZE` 34 904 | `netcard_init`'s `room` |
| `network.s` | `NET_ROOM` 49 152 | `Net.SIZE` 38 560 | `net_setup`'s check and panic |
| `shell.s` | `CL_ROOM` 4 096 | `CommandLine.SIZE` 2 224 | (was never checked) |

Nine constants, seven checks (`cache_init` was nothing else), four
messages, and a parameter in six functions are gone. The kernel's `.bss` is 26 544 bytes smaller. (The
functions lost a parameter, so their callers' registers moved: `a2` became
`a1`, and so on. That's the kind of change a mistake hides in. Both test
suites run the kernel through each of these paths at boot.)

### The build

The `.inc` file is made by the same command as the `.s` file: in the
Makefile, one rule with two targets (`$(BUILD)/%.s $(BUILD)/%.inc`), which
make runs once for both. `hobbuild.py -k` copies the `.inc` out of the
disk with the `.s`; `asmbuild.py` puts each part's `.inc` next to its `.s`
on the kernel's disk. Inside hobby_os, nothing to do: `hobc -k cache.hob`
writes `cache.inc` in the same folder as `cache.s`, where `asm
@kernel.args` looks for it (`tests/boot.py` builds the kernel that way).

## static_assert

The other half: checks that the compiler makes, when the program is
compiled, rather than when it runs.

```
static_assert(names.len == values.len, "a name without its value");
```

A keyword, followed by a condition and a message. The condition must be
a constant: what step 61's constant expressions accept (numbers,
constants, `size_of`, an enumeration's values, operators), plus, new, an
array's `.len`, which the compiler always knows. True: nothing happens,
not one instruction is emitted. False: an error, with the message.

```
assert_false.hob:11:1: error: static_assert: a kind without its name
static_assert(kinds.len == kind_names.len, "a kind without its name");
^
```

It can stand between the declarations, or as a statement in a function
(`static_assert(buffer.len >= 64, "too small for a line");`). C has had
it since C11 (`_Static_assert`), C++ since C++11, Zig writes `comptime
assert(...)`.

### How

`const_expr` already compiles an expression in "constant mode", where a
variable is an error, and throws its code away (step 61). An array's
`.len` was already a constant when the array is a variable that nothing
was emitted for: constant mode now lets an array variable through, only
for that. Anything else done with it isn't constant, and is reported as
such.

The first pass skips a `static_assert` (to its `;`); the second pass,
when every array's length and every structure's size is known, checks
it. A failed check is noted (step 67), not fatal: the others are checked
too.

### In asm

`user/asm.hob` has two parallel tables:

```
csr_names: [_][]const u8 = { "sstatus", "sie", "stvec", ... };
csr_numbers: [_]i64 = { 0x100, 0x104, 0x105, ... };
```

and a comment that promised this step: "(as many: step 69 checks it)".
Now:

```
static_assert(csr_numbers.len == csr_names.len, "a CSR without its number, or a number without its CSR");
```

asm's four hash tables follow the rule of step 22: at most half full,
and a size that's a power of 2 (`table_slot` finds a slot with a mask).
So, four more checks:

```
static_assert(reg_slots.len >= 2 * reg_names.len, "reg_slots: too small");
...
```

Three of them failed. 65 register names in 128 slots, 136 instructions
in 256, 34 directives in 64: each table had grown, a name at a time, past
half full, and nobody noticed, because a hash table with linear probing
still works when it's fuller, only slower. They're twice as big now. A
rule written down as a check is kept; a rule in a comment, sooner or
later, isn't.

## Testing

New: `static_assert` (between declarations, in a function, with a
`[_]` array's `.len` and a structure's `size_of`), `assert_false`
(three false ones: three errors), `assert_not_const` (a number instead
of a bool; a variable), `kernel_inc` (a part of the kernel with a
structure inside another, alignment, and a union that isn't written),
`tok_static` (the keyword). The `hobc -k` tests show the `.inc` file
too now. The kernel is assembled with the sizes from the `.inc` files,
and builds itself into the same bytes.

| | |
|---|---|
| `hobc.hob` | `write_inc`: NAME.inc |
| `lexer.hob` | the keyword `static_assert` |
| `stmt.hob` | `compile_static_assert`, between declarations or as a statement |
| `expr.hob` | an array's `.len` in a constant |
| `decl.hob` | the first pass skips it |
| `asm.hob` | its checks; three tables twice as big |
| `src/*.s`, `src/*.hob` | the sizes from the `.inc` files; the checks at boot removed |
| `Makefile`, `tools/`, `tests/asm.py` | the `.inc` files, made and put on the disks (and found by GNU as) |

## Try it

```
make run
hobby> hobc -k screen.hob
hobc: wrote screen.s (38982 bytes)
hobc: wrote screen.inc (761 bytes)
hobby> cat screen.inc
```

Then a program:

```
hobby> edit t.hob
```

```
import "std";

const ROWS: i64 = 4;
const COLS: i64 = 8;

grid: [ROWS * COLS]u8;
labels: [_][]const u8 = { "north", "east", "south" };

static_assert(grid.len == ROWS * COLS, "the grid is ROWS * COLS");
static_assert(labels.len == 4, "a label for each direction");

fn main() -> i64 {
    print(labels[0]);
    print("\n");
    return 0;
}
```

```
hobby> hobc t.hob
t.hob:10:1: error: static_assert: a label for each direction
static_assert(labels.len == 4, "a label for each direction");
^
```

Add `"west"`, and it compiles.

### Exercises

- **Constants too**: `file.hob`'s `FD_COUNT` (8 descriptors) is also in
  `proc.s`'s `P_FILES` comment and size. Write the main file's integer
  constants into the `.inc` as well. What name clashes could that make
  with the assembly's own `.equ`s?
- **The other way**: `proc.s` defines a process's slot (`P_STATE`,
  `P_PID`... `PROC_SIZE`) by hand. Declare it as a Hob structure in a
  part of the kernel, and let the assembly use `Proc.pid`.
- **Offsets in a check**: a structure written to the disk must keep its
  layout. `static_assert(offset_of(Entry, size) == 24, ...)` needs a new
  built-in, `offset_of`. Add it.

## Next

Step 70: the control registers, and the trap entry, in Hob.
