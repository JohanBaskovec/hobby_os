# Step 68: stack traces

**Goal:** a panic shows the calls that led to it: each function, its file,
and the line it was on, from the panic back to `main`.

Until now, a panic said what and where:

```
panic: division by zero, line 11
```

Line 11 is in `Point.ratio`, which is called from three places. Which call
was it, with which point? Now:

```
panic: division by zero, line 11
  at Point.ratio, trace.hob:11
  at total, trace.hob:17
  at main, trace.hob:29
```

`total`, line 17, called it; `main`, line 29, called `total`. That's a
**stack trace** (or a backtrace): what Python, Java or Go print when a
program dies, and what a debugger's `bt` shows.

## The frames are already a chain

Each function starts by building its frame (`compile_function`, in
`stmt.hob`):

```
addi sp, sp, -16
sd   ra, 8(sp)            the return address
sd   s0, 0(sp)            the caller's frame pointer
addi s0, sp, 0            s0 = this frame
```

So at `0(s0)` there's the caller's `s0`, and at `8(s0)` where to return in
the caller. Follow `0(s0)` and you're in the caller's frame, which starts
the same way: the frames make a **linked list**, from the function running
now back to `main`. Walking it is two loads a frame:

```
ld   s5, 8(s0)            where the caller called from
ld   s0, 0(s0)            the caller's frame
```

That's why compilers keep a frame pointer when you ask for one (`gcc
-fno-omit-frame-pointer`): profilers and debuggers walk the frames this
way. Without one, a frame's size has to be found in tables the compiler
writes (DWARF's `.eh_frame`, for C++ exceptions): more work, for one free
register. Every Hob function has its frame pointer, so we get the chain
for nothing.

The list needs an end. The runtime's start sets `s0 = 0` before calling
`main`: `main`'s frame says its caller's frame is 0, and the walk stops
there.

## From an address to a line

The walk gives return addresses: `0x400013a4`. To print `total,
trace.hob:17`, something must know that the call just before `0x400013a4`
is on line 17, in `total`. The processor doesn't, the kernel doesn't:
only the compiler did, when it wrote the call. So it writes it down.

Each time it emits a call (`jal ra, f`, a `jalr ra` through a function
value, or the `jal` to a panic routine), `call_site(line)` (`runtime.hob`)
notes the position right after it, which is the return address, the line,
and the function being compiled. At the end, after the strings,
`emit_trace_table` writes the notes into the program:

```
u32 how many calls      u32 (unused)
for each call:          u32 its return address, from the program's start
                        u16 the line; u16 the function's number
for each function:      u32 where its text is, from the table's start
the texts:              "total, trace.hob:" and a 0, for each function
```

and puts the table's position in a word of the runtime, which the trace
code reads. The functions get numbers (only those that make calls), so
an entry is 8 bytes, and the names are written once.

It's what C compilers do with `-g`, in a much bigger format: DWARF's
line table maps every instruction to a line (`addr2line` reads it), and
the symbol table maps addresses to functions. Ours has only the calls:
the only addresses a trace ever looks up.

### Code that goes away

Two places in hobc throw away code they've emitted:

- `compile_function_twice` (step 23) compiles a function again, with long
  branches, when a branch can't reach. Its calls were noted the first time:
  it saves `sites_count` and puts it back, like the list of calls to patch.
- A constant expression (`const_expr`, `a || b` with constants) compiles
  its code, then takes it back. It has no calls (a call isn't a
  constant), but to be safe whatever code is taken back, `call_site`
  first drops the notes at or after the current position: that code
  isn't there any more.

## The runtime's part

Every panic routine starts with `mv s5, ra`: where it was called from,
which is in the function that panicked. Then it prints its message as
before, and goes on to `L_TRACE`:

```
s6 = the program's start, s7 = the table, s8 = how many calls
s10 = 20
frame:
    look for s5 - s6 in the table (one entry after the other)
    not there: exit(255)
    print "  at ", the function's text, the line, "\n"
    if s0 == 0: exit(255)
    s5 = 8(s0), s0 = 0(s0)
    s10 -= 1; if s10 != 0: frame
print "  ...\n"; exit(255)
```

It uses `s` registers freely: a panic never returns, nobody needs them
back. But not `s0`: the old panic code used it as a scratch register
(for the line number), which broke the chain. Those uses moved to `s4`.

The first line repeats the panic's: the panic is a call too, from
`Point.ratio`, line 11. That way the first `at` says which function
panicked.

A deep recursion would print thousands of lines: 20 at most, then `...`
(`trace_deep`).

A call that isn't in the table ends the trace. That's the runtime's own
call of `main`. (The kernel's parts, `hobc -k` from step 30, get no table:
the kernel has its own panic.)

## The cost

Nothing when the program runs: the table is only read by a panic. In the
file, 8 bytes a call, 4 a function, and its name:

| | calls | functions | table | of the program |
|---|---|---|---|---|
| `hello` | 72 | 17 | 983 bytes | 9% |
| `sh` | 263 | 26 | 2 683 bytes | 13% |
| `edit` | 224 | 44 | 2 897 bytes | 15% |
| `hobc` | 3 447 | 352 | 37 245 bytes | 21% |

hobc grows from 172 072 bytes to 213 461. That's close to what it could
make (256 KiB), so that limit, `CODE_MAX`, is now 512 KiB.

| | |
|---|---|
| `runtime.hob` | `L_BASE`: `s0 = 0`; `mv s5, ra` in each panic, `s4` instead of `s0`; `L_TRACE`, the walk; `call_site`, `emit_trace_table` |
| `expr.hob` | `call_site` after each call and each panic's `jal` |
| `stmt.hob` | the same for "the function ended without a return"; `compile_function_twice` takes its notes back |
| `emit.hob` | `s4`-`s11`; `CODE_MAX` 512 KiB |
| `hobc.hob` | `emit_trace_table()`, last |

## Testing

The 13 tests that panic print their trace now: their `.expect` files
were made again, and compared with the old ones: the same, plus the `at`
lines. New: `trace` (a method, a function, `main`), `trace_std` (a panic
in `copy`, in `std.hob`), `trace_deep` (a recursion 30 calls deep: 20
lines, then `...`).

## Try it

```
make run
hobby> edit t.hob
```

```
import "std";

fn average(values: []i64) -> i64 {
    sum: i64 = 0;
    for v: i64 in values {
        sum += v;
    }
    return sum / values.len;
}

fn main() -> i64 {
    numbers: [3]i64;
    numbers[0] = 4;
    numbers[1] = 6;
    numbers[2] = 8;
    print_int(average(numbers[..]));
    print("\n");
    print_int(average(numbers[..0]));
    return 0;
}
```

```
hobby> hobc t.hob
hobby> t
6
panic: division by zero, line 8
  at average, t.hob:8
  at main, t.hob:18
[exited with code 255]
```

### Exercises

- **Faster**: the calls are noted in the order of the code, so the table
  is sorted by address. Look them up with a binary search.
- **The arguments**: the parameters are the first locals, at `-8(s0)`,
  `-16(s0)`... (or in `s` registers). Print each function's first
  argument as a number: `at average(0x7fffe0), t.hob:8`. Why is it wrong
  for a parameter kept in a register?
- **Faults too**: a program that reads address 8 isn't stopped by a
  panic, but by the kernel (a page fault): `[exited with code ...]`, no
  line. The kernel has the program's registers: how could it print a
  trace? (It needs the table's position, and its own walk, with loads
  that can fault.)
- **addr2line**: write a host tool, in Python, that reads a program's
  table and turns an address into a function and a line.

## Next

Step 69: the structures' offsets for the assembly, and checks at compile
time.
