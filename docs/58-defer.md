# Step 58: `defer`

**Goal:** undo things once, where they're done, instead of before every
`return`. The network code turns interrupts off while it looks at its
sockets, and must turn them back on however it leaves:

```
old: i64 = interrupts_off();
if ip == 0 {
    for i: i64 in 0..SOCKETS {
        ...
        if ... {
            interrupts_restore(old);
            return -ERR_PORT_TAKEN;
        }
    }
}
id: i64 = socket_new(n);
if id < 0 {
    interrupts_restore(old);
    return -ERR_TOO_MANY;
}
...
interrupts_restore(old);
return result;
```

Three copies of the same line, and a `return` added later without it
leaves the interrupts off for good: a kernel that hangs, much later,
somewhere else. In C, the usual cure is `goto fail`, one cleanup at the
end that every error jumps to. Hob has no `goto`. It has, now:

```
old: i64 = interrupts_off();
defer interrupts_restore(old);      // on every way out
if ip == 0 {
    for i: i64 in 0..SOCKETS {
        ...
        if ... {
            return -ERR_PORT_TAKEN;
        }
    }
}
...
```

## What it does

```
{
    defer print("a\n");
    defer print("b ");
    print("c ");
}                                   // c b a
```

`defer` takes a statement and runs it when its **block** ends, however
it ends: at its `}`, at a `return`, at a `break` or a `continue` that
leaves the block. Several run in the opposite order to how they're
written, the last one first: things are undone in the opposite order to
how they were done (open a file, then lock it; unlock it, then close
it).

- The statement is a simple one (a call, an assignment) or a block,
  `defer { ... }`, which can hold anything: an `if`, a loop, a `switch`.
- It runs at the end, so it sees the variables **as they are then**:
  `defer print_int(n); n = 42;` prints 42.
- A `return`'s values are computed **before** the defers run: in
  `defer a = 0; return a * 2;`, the function returns `a * 2` with the old
  `a`.
- A `break` runs the defers of the loop's body (and of the blocks inside
  it that it leaves); `break outer` (step 57) those of both loops, the
  inner one's first. A `continue` too: the body's block ends.
- The statement can't leave on its own: no `return` in it, no `break` out
  of it (a loop inside it can have its own `break`), no `defer` in it.
  It's already on the way out.

```
defer_return.hob:2:13: error: a return can't be in a defer's statement: it runs on the way out already
defer_break.hob:3:17: error: break and continue can't leave a defer's statement
defer_in_defer.hob:3:13: error: a defer can't be in a defer's statement
defer_if.hob:3:11: error: defer takes a simple statement or a block: defer close(f);  defer { ... }
defer_later.hob:3:16: error: unknown name
```

The last one: `defer show(y); y: i64 = 3;`. The statement runs at the
end, where `y` exists, but it's written before `y`: it only sees the
names there were where it's written.

Go has `defer` too, but runs it when the **function** returns, keeping a
list at run time (a defer in a loop runs once per turn, all at the end).
Zig's is per block, decided while compiling, like ours: nothing happens
at run time but the statement itself.

## Compiling it: a copy at each way out

There's no code to jump to and come back from: each way out gets its own
copy of the statement. hobc doesn't keep the statement compiled anywhere;
it keeps **where it is in the source**, the lexer's state, and compiles
it again at each way out:

```
fn half(x: i64) -> i64 {
    lock();
    defer unlock();
    if x < 0 {
        return -1;
    }
    return x / 2;
}
```

```
    mv      s1, a0              # x
    call    lock
    bgez    s1, 1f
    li      a0, -1              # return -1:
    sd      a0, -16(s0)         #   the value waits in the frame
    call    unlock              #   the defer
    ld      a0, -16(s0)
    j       epilogue
1:  li      t0, 2               # return x / 2:
    div     a0, s1, t0
    sd      a0, -16(s0)
    call    unlock
    ld      a0, -16(s0)
epilogue:
    ...
```

Two `unlock`s, one for each `return`. The end of the body can't be
reached (it ends with a `return`), so no third one.

### Reading a statement again

At `defer`, hobc saves the lexer's state (its position in the source, its
line, the current token and the one it peeked at) in a list, with the
block's depth, then skips the statement: to its `;`, or to the `}` that
ends its block. The lexer could already go back to one place (step 23:
`compile_function_twice` compiles a function again with long branches);
now it can save as many places as wanted:

```
struct LexState {
    pos: i64,
    line: i64,
    line_start: i64,
    strings: i64,
    tok: Token,
    peeked: Token,
    peek_valid: bool,
}

fn lex_save(s: *LexState) { ... }
fn lex_restore(s: *LexState) { ... }
```

At a way out, `emit_defer` saves where the lexer is, restores the
statement's place, compiles one statement, and restores the place it
saved. The statement's strings are decoded again into the same bytes of
the file's area of strings (`strings`): the same text gives the same
bytes, so nothing decoded later is overwritten by anything different.

### The names it sees

Compiled at the end of the block, the statement would see the locals
declared after the defer, and `defer show(y); y: i64 = 3;` would
compile. So while it's compiled, those locals are hidden: the defer
remembers how many locals there were, and `find_local` skips the ones
from that number to the current count:

```
if equal(locals[i].name, name) && (i < hide_from || i >= hide_to) {
```

Hob doesn't let a name hide another (step 12), so a hidden local never
hides a name the statement should see instead.

### The ways out

- **The end of a block**: `compile_block` counts the blocks it's in
  (`block_depth`); at the `}`, `defers_leave` compiles the defers of
  this depth, the last one first, and forgets them. Unless the code can't
  get there (the block ends with a `return`, a `break`...): then they've
  run already, at those. (A defer that never ran anywhere, as in a block
  that ends in an endless loop, is compiled all the same, for its
  errors.)
- **A return**: every defer of the function, the innermost first. The
  return's values are in `a0`, `a1`...; the defers' code would overwrite
  them, so they wait in the frame (`return_defers`, with a slot from
  `slot_alloc`, given back right after).
- **A break or a continue**: the defers of the blocks inside the loop it
  leaves. `loop_enter` notes the depth of the loop's body, and
  `compile_break` compiles the defers of that depth or deeper, then
  emits its jump. With `break outer`, the depth of the outer loop's body.

### The cost of copies

Each way out is a copy: a long deferred block and many `return`s make
the code bigger. A jump to a shared copy would need a way back to each
caller: a `jal` and a `ret` with a register, or code to tell where to go
on. For the usual statement, a call, the copy is smaller.

## Using it

- `net.hob`: `net_socket_open` (3 restores become 1), `net_socket_accept`
  and `net_socket_read`. The kernel is compiled by the new hobc, so it
  can use it right away.
- `get.hob`: `defer _ = close(fd);` after connecting. It closed its
  connection on two ways out, not on the third (a failed `write`): the
  program ended just after, which closes it anyway, but now there's
  nothing to forget.

## Testing

`tests/programs/defer.hob`: the order of several; a `return` in a loop,
its value computed before; a function with two results, one of them a
slice, kept while the defers run; a function with a frame of 2400 bytes
(the slot that keeps the result is too far from `s0` for 12 bits);
`defer { ... }` in a function that returns nothing, from its `return` and
from its end; defers in a loop's body at `continue` and `break`; `break
outer` running two bodies' defers; a loop and a `switch` inside a defer's
block; a variable as it is at the end. And 6 errors (the 5 above, and a
missing `;`), and `tok_defer`: the new keyword.

## The cost

| | |
|---|---|
| `lexer.hob` | `defer`; `LexState`, `lex_save`, `lex_restore` |
| `symbols.hob` | `hide_from`, `hide_to` in `find_local` |
| `stmt.hob` | `compile_defer`, `emit_defer`, `defers_leave`, `return_defers`; the depth of blocks; `break` and `return` run the defers |
| `net.hob`, `get.hob` | using it |

## Try it

```
make run
hobby> edit d.hob
```

```
import "std";
fn show(name: []const u8) -> i64 {
    print("in ");
    print(name);
    defer print(" out\n");
    if name.len == 0 {
        return 1;
    }
    for c: u8 in name {
        defer print_char('.');
        if c == '!' {
            return 2;
        }
    }
    return 0;
}
fn main() -> i64 {
    _ = show("hob");
    _ = show("hi!");
    _ = show("");
    return 0;
}
```

```
hobby> hobc d.hob
hobby> d
```

### Exercises

- **Shared copies**: compile a defer's statement once, at the end of its
  block, and make each way out jump to it, with its way back in a
  register. When is it smaller? When is it slower?
- **errdefer**: Zig has `errdefer`, which runs only when the function
  returns an error. Hob's errors are negative numbers or an empty "why"
  (std.hob): what would decide that a return is an error?
- **Go's way**: a defer in a loop that runs at the function's end, once
  per turn. What would it need at run time?

## Next

Step 59: `try`, to pass an error up in one word.
