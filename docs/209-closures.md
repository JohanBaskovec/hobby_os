# Step 209: Closures

Since step 63 a function can be a value: `op: fn(i64, i64) -> i64 =
add;`. But only a function with a name, written at the top of a file.
To sort by some rule, or to say what a button does, you had to write a
function somewhere else, give it a name, and pass any data it needed
through globals.

Now a function can be written where it's used, without a name:

```
sort(xs, fn(a: i64, b: i64) -> bool { return a < b; });
```

That's a **fn literal**. Its body may use the locals around it:

```
fn adder(n: i64) -> fn(i64) -> i64 {
    return fn(x: i64) -> i64 { return x + n; };
}

add5: fn(i64) -> i64 = adder(5);
print_int(add5(1));                 // 6
```

`adder` has returned, its frame is gone, and yet `add5` still knows its
`n`. The literal took a copy of it when it was reached. A function
together with the values it took is a **closure**.

## Where the copies live

A function's code is the same for every call of `adder`: one `fn(x)`
body, compiled once. What differs between `adder(5)` and `adder(10)` is
the `n`. So each time the literal is reached, the program builds a small
record on the heap:

```
 0   the code's address
 8   n                   (a slice: two words)
 ...
```

and the literal's value is that record's address. The locals the body
uses from around it are its **captures**; hobc finds them by looking
through the body for names that are locals of the enclosing function,
and gives each a place in the record.

They're copies. Changing `n` after the literal doesn't change the
closure's `n`:

```
n: i64 = 3;
times_n: fn(i64) -> i64 = fn(x: i64) -> i64 { return x * n; };
n = 100;
print_int(times_n(4));              // 12
```

To share a variable between a closure and its function, capture a
pointer to it:

```
sum: i64 = 0;
total: *i64 = &sum;
each(xs, fn(x: i64) { *total += x; });
```

A structure or an array can't be captured (the copy would be big, and
surprising): hobc asks for a pointer instead.

The record is made with `alloc`, and nothing frees it: a closure lives
until the program ends. A program that makes closures in a loop, for
ever, will run out of heap; one that makes a few, to pass to `sort` or
to keep in a table, won't notice.

## One way to call

A call through a function value used to be one instruction:

```
jalr ra, 0(t3)          t3: the function's address
```

But now a value may be a closure, whose code needs its record to find
its captures. Two kinds of values, two ways to call, and the caller
can't tell which it has: a `fn(i64) -> i64` is a `fn(i64) -> i64`.

So every function value is now the same shape: the address of a record
whose first word is the code's address. A closure's record has
captures after it. A named function's has nothing after it: it's 8
bytes just before the function's code, its **cell**, which
`compile_function` writes:

```
    if !kernel_part {                       // Its cell (step 209): 8 bytes
        if code_pos % 8 != 0 {              // before its code, which hold
            emit_nop();                     // its address. A value of a
        }                                   // function type points to a
        address: i64 = USER_BASE + code_pos + 8;    // cell: calls through
        emit_word(address & 0xffffffff);    // it load the code's address
        emit_word(address >> 32);           // from there.
    }
```

`add` as a value is now its cell's address, and a call through any value
is the same three instructions:

```
mv   t6, t3             t6 = the record
ld   t5, 0(t6)          its first word: the code
jalr ra, 0(t5)
```

A named function never looks at `t6`. A closure's prologue keeps it,
and copies each capture from the record into a local of the same name:
the body uses them like any other local, in a register if it chose one.

(The kernel's parts, `hobc -k`, keep the old way: no cells, no fn
literals. Their functions are called by name from the assembly.)

A cell costs 8 bytes per function, and a call through a value one
instruction more. Calls by name, `add(1, 2)`, are unchanged: a `jal`
straight to the code.

## Compiled later

When hobc reaches a fn literal it's in the middle of the enclosing
function: its frame, its registers, its pending jumps. The literal's
body can't be compiled there, inside it. So hobc does what it does for
a generic function's instances (step 78): it notes where the literal
is, skips its body, and compiles it at the end:

```
fn compile_instances() {
    i: i64 = 0;
    k: i64 = 0;                             // (And the fn literals: 209.)
    while i < instances_count || k < closures_count {
        if i == instances_count {
            compile_closure_body(&closures[k]);
            k += 1;
            continue;
        }
        ...
```

Each `Closure` keeps the lexer's state at its `fn`, its captures (names,
types, places in the record) and the generic's types if it's inside an
instance. Its code calls `alloc`, stores the code's address (from the
literal's own cell) and copies each capture:

```
li    a0, 16            the record's size
call  alloc
mv    t0, a0
auipc a1, ...           the literal's cell...
ld    a1, 0(a1)         ...holds its code's address
sd    a1, 0(t0)
ld    a0, -24(s0)       n
sd    a0, 8(t0)
mv    a0, t0            the value
```

At the end, its body is compiled as a function whose entry hobc made
up, named after where it is, `adder.fn@16`, for its errors and the
debugger.

That entry isn't in hobc's table of names, `globals`, and the stack
trace's table (step 68) numbers functions by their place there. So the
calls inside a fn literal are left out of it, as when the table is full:
a panic's trace skips that frame, and goes on with its caller.

## Trying it

`tests/programs/closures.hob` makes adders, a counter sharing a pointer,
a closure of a closure (`twice(add5)`), sorts with a literal, captures a
slice and an f64, and checks that a named function as a value still
compares equal to itself.

The one program that used a function value as an address, the debugger
test of step 153 that puts a breakpoint at a function's first
instruction, now reads the code's address from the cell:

```
address: i64 = *((at as i64) as *i64);  // (its cell: step 209)
```

## A slow desk, found on the way

With this step, a screen test failed: Rally's window, after Esc, stayed
on the screen for 2 to 5 seconds. Rally had ended at once (the kernel
said so); desk took that long to notice.

Desk painted each REQUEST_SHOW as it read it: the window's part of the
screen, every window over it composed again. Rally sends 50 a second,
and desk could only just paint 50 a second. A few more instructions per
call through a function value (desk's windows paint through one) were
enough for it to fall behind: Rally's pipe filled up, 128 frames
waiting, and when Rally ended, desk went on painting them, old frame
after old frame, before reading the end of the pipe.

The fix is in desk, not hobc: a REQUEST_SHOW only notes the part of the
window that changed (`stale_add`, the union of what was drawn), and
each of desk's frames paints those parts once (`paint_stale`). However
fast a program draws, desk paints its window at most once a frame, and
its requests never pile up.

## What's next

Step 210 gives Hob interfaces: values that carry, with an object, the
functions that work on it.
