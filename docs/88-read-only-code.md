# Step 88: read-only code

**Goal:** a program's code, and its constants, can't be written: not by
the program, not by mistake, not through a pointer gone wild. A store
there stops the program, and says so:

```
*** poke (pid 5) killed: write to read-only code at 0x40001b0c, address 0x40001000 ***
```

And every copy of a program shares its code for good. Until now, the
code was shared only until someone wrote to its page.

## Pages are the unit

Step 75 mapped a program's file without W, and marked COW: a store there
gave the writer a copy of the page. That was right for the program's
data, its globals with a value (`count: i64 = 5;`), which live in the
file, and which a program writes. It was wrong for its code. A store
over the code was a bug that went unnoticed: the program got its own
copy, and went on running whatever was now there.

Why not map the code without W, and without COW? Because the processor
decides by page, and the data and the code shared pages. hobc wrote:

```
[ runtime ][ data ][ code ............ ][ strings ]
```

The data, in the middle, started on the runtime's page and ended on the
code's. No page boundary separated what's written from what's run.

## The header

Now hobc writes:

```
0x40000000  [ header ][ data ]...zeros...[ runtime ][ code ...... ][ strings ]
                                        ^ a page boundary: 0x40001000, for
                                          a program with less than 4 KiB
                                          of data
```

The runtime used to be first because the kernel starts a program at its
first byte. Now the first bytes are a **header**, 16 bytes:

| offset | what |
|---|---|
| 0 | `jal zero, runtime`: the program starts here, and jumps over the data |
| 4 | `"HOB!"`: this is hobc's header, not code |
| 8 | where the code starts: a multiple of 4096. From there on, everything is code and constants |
| 12 | 0 |

Most programs have no data at all: std.hob has no global with a value,
nor do most programs. Then there's nothing to pad: the runtime follows
the header, the code starts at 0, and all of the file is read-only, the
header too. Seven programs of /bin have data (hobc, asm, sh, edit,
sketch, sort, tokens): they pay for the zeros between their data and the
next page, 21,621 bytes for the seven. Real systems pay the same: an ELF
file's parts are placed so that each starts at a page boundary in
memory.

In hobc: `data_header` (data.hob) writes the header, the data and the
zeros; `emit_runtime` comes after them, no longer first; the runtime's
positions (`rt_null_offset`...) are positions in the program, no longer
in the runtime; `data_start` is 16, the header's size. A part of the
kernel (`hobc -k`) is laid out as before: it has no data, and nobody
starts it.

## The kernel

The program's first page tells the kernel where its code starts. The
first page is always the first one a program touches: its first
instruction is there. So `file_page` (fault.hob), mapping it, reads the
header (`read_header`) and notes the address in the program's slot,
`P_CODE`. Every page of the file at that address or above is mapped
R X, not COW. Every page below it, R X COW as in step 75.

A program without the header still works as before, all of it COW:
programs written in assembly (`user/*.s`), and the seed hobc that starts
the build (step 19), which knows nothing of this step.

Then, for each part of the kernel that dealt with a page without W:

- **page_fault**: a store to a page that's mapped, without W and without
  COW, is a store to the code: `FAULT_READ_ONLY`, and `crash` says
  "write to read-only code".
- **user_range_write**: the kernel's own stores into the program's
  memory (`read(fd, buffer)`) are checked first (step 75). A buffer in
  the code is refused: -6, "bad memory address". Without this check, the
  kernel's store would fault in the kernel, and that's a panic.
- **fork_pages** (step 87) marked every page COW. A code page stays code
  in both: only the writable pages become COW.
- **vm_free_user**, **user_memory**, **shared_page** asked "COW?" to
  mean "perhaps someone else has it". Now they ask "not W?": COW, or code.
  `ps` divides a code page between the copies that run it, as it did for
  an unwritten COW page.

## A bug found on the way

The test reads the header:

```
header: []u32 = (0x40000000 as *u32)[0..4];
```

and got zeros. A slice of a pointer that's a constant: hobc kept the
constant (`e.constant`: known while compiling, not in a register yet), and the slice
used whatever `a0` held. `compile_index` now puts the constant in a0
first (`materialize`). A slice of a pointer variable always worked.

## Tests

- `programs/read_only`, a program with data (one global with a value),
  so its code starts at 0x40001000, with its runtime. It checks that the
  header says so, that a string is above that, that its global can be
  written. Then copies of itself: one writes to 0x40001000 and is killed
  ("write to read-only code"); one reads into a string, which is an
  error, not a crash; one forks a child that writes there, and is killed
  too.
- `programs/read_only_all`, a program without data: the code starts at
  0, and a store to its header (0x40000004) kills it.
- All the others: every program on the disk now runs with read-only
  code. A program that wrote to its own code or to a string would have
  shown up. None did.

## Try it

In hobby_os, `edit poke.hob`:

```
import "std";

fn main() -> i64 {
    s: []const u8 = "hello";
    p: *u8 = s.ptr as *u8;      // A cast: hobc lets us. The kernel won't.
    *p = 'j';
    print(s);
    return 0;
}
```

then `hobc poke.hob` and `poke`. Before this step, it printed `jello`.

### Exercises

- **No X for the data**: page 0 holds the header's `jal`, so it must be
  X. Put the runtime's address in the header instead, and have the
  kernel start the program there (`F_SEPC`, proc_spawn): then the data's
  pages can be R W, and never run. (W^X: no page both writable and
  runnable. Then an attacker who writes into a program can't run what
  they wrote.)
- **Read-only data**: a constant table, `primes: [_]i64 = { 2, 3, 5 }`,
  that the program never writes, could go with the strings, after the
  code. What would hobc need to know? (A `const` global?)
- **A null page**: a null pointer is 0, far from 0x40000000, and the
  program has nothing at 0: `*p` faults. But `p[1000000]` from null could land anywhere.
  Linux refuses to map the first 64 KiB of a program's memory. Where
  are ours?

## Next

Step 89: a chat server, with `poll` (step 85): one program, several
connections, each line sent to all.
