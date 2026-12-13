# Step 65: more than 8 registers

**Goal:** a function can take more than 8 registers' worth of arguments,
and give more than 8 registers' worth of results. The words past `a7` go
through memory.

Since step 18, a call's arguments go in `a0`...`a7`, and so do its
results (a slice takes two registers). Nine was a compile error:

```
too many parameters: 8 registers' worth at most (a slice takes 2; use a structure)
```

Eight is a lot, and a structure is often the better answer (`TcpHead`,
in the kernel's TCP, holds a segment's seven numbers). But the limit was
the compiler's, not the program's: a function drawing text with a
position, a color, a scale and a slice of text is at 6 words already,
and 5 slices are 10.

## The rules

```
fn sum10(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64,
         i: i64, j: i64) -> i64 { ... }

fn twelve(base: i64) -> (i64, i64, i64, i64, i64, i64, i64, i64,
                         i64, i64, i64, i64) { ... }

a, b, _, _, _, _, _, _, i, j, k, l = twelve(10);
```

- A function takes **16 parameters at most**, and gives **16 results at
  most**, whatever they are: 16 slices are 32 words.
- The first 8 words go in `a0`-`a7`, as before; the others **through
  memory**. Nothing changes for a function that fits in registers.
- A **function in assembly** (`fn name(...);` in the kernel) still takes
  and gives 8 registers' worth at most: the assembly only knows `a0`-`a7`.
- **`try`** works with results in registers only: the function it calls,
  and the one it's in, give 8 registers' worth at most.

## Where do the others go?

The RISC-V calling convention, the one C compilers follow, puts the
arguments past `a7` on the stack: the caller makes room below `sp`, stores
them there, and the function finds them just above its own frame.

hobc can't do that easily. Its temporaries (step 20) are in `t3`-`t6`,
then on the stack, found from `sp`: the fifth is at `0(sp)`, the sixth at
`8(sp)`... Room made below `sp` in the middle of a call's arguments would
move them all. So hobc uses its own convention, the way it already passes
a structure's result (step 60):

| | |
|---|---|
| the arguments past `a7` | in a slot of the **caller's frame**, found from `s0`, which doesn't move; `t1` = its address |
| the results past `a7` | in another slot of the caller's frame; `t2` = its address, as for a structure |

```
fn test(x: i64) -> i64 {
    return sum10(1, 2, 3, 4, 5, 6, 7, 8, x, 10);
}
```

```
    li      t3, 1               # the arguments: temporaries
    ...
    mv      a0, s1              # x: the 9th, a temporary on the stack
    addi    sp, sp, -8
    sd      a0, 0(sp)
    li      a0, 10              # the 10th, the last: in a0
    ld      t0, 0(sp)           # past a7: x...
    sd      t0, -24(s0)         # ...in the slot
    sd      a0, -16(s0)         # and 10
    mv      a0, t3              # a0-a7: the first 8
    ...
    ld      a7, 8(sp)
    addi    sp, sp, 40          # (the temporaries: gone)
    addi    t1, s0, -24         # the slot's address
    jal     ra, sum10
```

The function saves `t1` first thing in its prologue (copying a structure
argument could change it), then stores each parameter as before: from
its register, or, past `a7`, from memory (`param_from_memory`):

```
    addi    t0, s0, -88         # t1, saved
    sd      t1, 0(t0)
    mv      s1, a0              # a: in a register (step 21)
    ...
    mv      s9, a7              # h
    addi    t0, s0, -88         # i: the address back...
    ld      t0, 0(t0)
    ld      s10, 0(t0)          # ...and i
```

Results are the same in the other direction. The caller sets `t2` to a
slot of its frame; the function keeps `t2` (in `ret_slot`, like a
structure's address), and its `return` stores the words past `a7` there;
back in the caller, `result_reg` loads each result from there as it's
stored in its variable:

```
    li      a0, 5
    addi    t2, s0, -24         # where results 8... go
    jal     ra, two
    mv      s1, a0              # a: from a0
    ld      s2, -24(s0)         # b, the 9th: from the slot
```

A slice can straddle the line: its pointer in `a7`, its length in memory.
`param_from_memory` and `result_reg` bring both words together in `a0`
and `a1`, which are free by then (the values before it are stored
already).

Since the slots are in the caller's frame, a call inside the arguments of
another, or a recursive one, has its own: nothing is shared.

## Using it

Nothing in the OS needed it: its code has stayed under the limit since
step 18, without strain. `TcpHead` and the `Url` of `get.hob` are
structures because they're things, not to fit in registers. So this step
is the compiler's: a limit goes, tested by `many_args.hob`.

## Testing

`tests/programs/many_args.hob`: 10 arguments, with temporaries around and
one call inside another; slices across `a7` and past it; a structure
past `a7`, as a copy and as a pointer; 12 results, assigned and declared;
5 slices as results; a recursive function with many of both; calls
through a function value and a method. Errors: `too_many_params` (17
now), `too_many_results`, `func_type_params`, `outside_many_args` (an
assembly function with 9), `try_many_results`.

## The cost

| | |
|---|---|
| `symbols.hob` | 16 parameters and results in a `Global` |
| `decl.hob`, `types.hob` | the limits: 16 of each; 8 words for assembly |
| `expr.hob` | `compile_call_any`: the arguments' slot, `t1` and `t2`; `result_reg` |
| `stmt.hob` | the prologue's `param_from_memory`; `return` past `a7`; the results stored from memory |

## Try it

```
make run
hobby> edit t.hob
```

```
import "std";
fn show(a: []const u8, b: []const u8, c: []const u8, d: []const u8,
        e: []const u8) {
    print(e);
    print(d);
    print(c);
    print(b);
    print(a);
    print_char('\n');
}
fn main() -> i64 {
    show("1", "2", "3", "4", "5");
    return 0;
}
```

```
hobby> hobc t.hob
hobby> t
54321
```

Five slices are ten words: `e` goes entirely through memory.

### Exercises

- **One load less**: `param_from_memory` loads the slot's address again
  for each parameter. When could it keep it in `t0`?
- **The standard way**: to call C's functions (or be called by them),
  hobc would have to put the arguments past `a7` on the stack. What
  would the temporaries need to know?
- **Bigger structures as results**: a structure is a function's only
  result, through `t2`. Could a function give two structures now?

## Next

Step 66: pointers that can't be `null`.
