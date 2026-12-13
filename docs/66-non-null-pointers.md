# Step 66: pointers that can't be null

**Goal:** a `*T` is never `null`. A pointer that can be `null` is a
different type, `?*T`, and the compiler refuses to follow one until the
code has checked it.

Since step 13, any pointer could be `null`, and using a null one stops
the program:

```
panic: null pointer, line 46
```

That's better than C, where it's undefined behavior. But it happens when
the program runs, perhaps months later, on the path nobody tested: the
error case of an error case. The kernel's `file_get` returned
`0 as *File` for a bad descriptor, and each of its seven calls had to
remember to test it. Nothing said so but a comment.

Tony Hoare, who added null references to ALGOL W in 1965, called them his
"billion-dollar mistake": not because `null` is useless (a list has to end
somewhere), but because every pointer gets it, whether it needs it or not.
Kotlin, Swift, Zig and Rust split the two, and so does Hob now.

## The rules

```
struct Node {
    value: i64,
    next: ?*Node,               // can be null: the end of the list
}

fn sum(list: ?*Node) -> i64 {
    total: i64 = 0;
    n: ?*Node = list;
    while n != null {
        total += n.value;       // fine: n isn't null in here
        n = n.next;
    }
    return total;
}
```

- **`*T` is never null.** `null` doesn't convert to it, and neither does
  `0 as *T`:

  ```
  null can't be a *Node: only a ?*T can be null
  ```

- **`?*T` can be null**, and following it is an error: `*p`, `p.x`,
  `p.method()`:

  ```
  this pointer can be null (?*Node): check it first (if p != null { ... }) or convert it (p as *T)
  ```

- A `*T` converts to a `?*T` by itself (a pointer that's never null can go
  where one might be).
- A `?*T` becomes a `*T` in two ways: **checked** by the code (below), or
  **converted**: `p as *Node`, which checks when the program runs, a panic
  if `p` is null. The panic says where the program assumed, which is the
  line to look at.
- Both compare with `null`. (A `*T` compared with `null` is always
  different, but the test stays allowed: see "What it doesn't catch".)
- Functions (step 63) keep their `null`: a function's type is "can be
  null", and calling a null one is a panic. That could become
  `?fn(...)` the same way.

## Where the compiler knows

A local variable (or a parameter) of type `?*T` is a `*T` wherever the
code has made sure it isn't null. That's called **narrowing**: its type
narrows from "maybe" to "sure".

```
if p != null { here }                   p is a *T here
if p == null { ... } else { here }
if p == null { return; }                after the if: return, break,
here                                    continue, or a call to a -> !
                                        function (below)
while p != null { here }
p != null && here                       the right side of && ...
p == null || here                       ... and of ||
p = &x; here                            given a *T
q: ?*T = &x; here
if p == null { p = &spare; } here       null, then made sure: sure
```

And where it stops:

- **`p` is given a `?*T`**, or `null`: it may be null again.
- **`&p` is taken**: `p` can change through that pointer, without the
  compiler seeing it. (`&p` is a `*?*T`, of course: a pointer to the
  variable as declared.)
- **A loop assigns `p`**: the loop body is run again, after the
  assignment. So at a loop's start the compiler reads the loop ahead (as
  `lex_save`/`lex_restore` allow since step 58), looking for `p = `,
  `p += `, `a, p = ` and `&p`, and forgets what it knew about those.
  Before:

  ```
  if p != null {
      while true {
          total += p.x;     // the second time round, p may be null
          p = p.next;
      }
  }
  ```

  is an error at `p.x`.

Only local variables are narrowed, not fields (`e.local`) or globals: a
call in between could change those, or another hart could. The answer is
a local copy:

```
l: ?*Local = e.local;
if l != null && l.reg != 0 { ... }
```

## Functions that never return

`if g == null { tok_error("unknown name"); }` doesn't return: `tok_error`
exits. For the compiler to know `g` isn't null after it, it has to know
that `tok_error` never comes back. So functions can say so:

```
fn exit(code: i64) -> ! {
    _ = syscall(SYS_EXIT, code, 0, 0, 0);
    while true {}                       // (It never comes back.)
}

fn tok_error(message: []const u8) -> ! {
    report_error(message, tok.line, tok.col);
}
```

`-> !` (Rust's spelling, and Zig's `noreturn`) is checked: a `return` in
it is an error, and so is an end it can reach. `exit`'s `while true {}`
is there for that: the system call never returns, but the compiler can't
know what a system call does.

A call to a `-> !` function ends a branch like a `return`.

## How hobc does it

**The type.** A pointer type is an entry in hobc's table of types:
`TypeKind.pointer` and the type pointed to. Its `count` was unused (it's
an array's length): `count = 1` makes it a `?*T`. `maybe_to(t)` makes
one, `is_maybe(t)` tests it, `sure_type(t)` gives the `*T`.

**The narrowing.** A `Local` has its declared type in `wide`, and its
current one in `type`:

```
narrow(l)           l.type = *T, if it was a ?*T; remembered on a stack
narrow_back(mark)   undo the narrow()s since mark: a block ends
unnarrow(l)         l.type = l.wide: it may be null again
```

Every block remembers where the stack was when it started, and undoes the
rest when it ends. So what an `if` learns stays inside it, and what a
function learns after an early `return` lasts until its end. Nothing
else changes: everything that reads a variable reads `l.type`, so
`p.x` works on a narrowed `p` without anything new in `compile_field`.

**The conditions.** `compile_cmp` notices `name == null` and
`name != null`, and records which local and which test (`null_test`).
`compile_condition` puts together what a whole condition says, in two
small sets: the locals known not to be null when it's true
(`known_true`), and when it's false (`known_false`). `a != null && b !=
null` is true only if both aren't null; `a == null || b == null` is false
only if neither is.

**"Can't go on from here".** After the `if` of `if p == null { return; }`,
`p` is known only if the block can't reach its end. hobc nearly knew
that (`ends_with_jump`, step 56: a case ending in a `return` needs no
jump to the switch's end): the last instruction is a `jal zero`
(`break`, `continue`, or a `return`'s jump to the epilogue) or a `ret`,
and no jump lands at the current position. A call to a `-> !` function
counts now too (`ends_in_jump`).

## Moving everything to `?*T`

The compiler is written in Hob. When `null` stopped converting to
`*Global`, hobc stopped compiling itself.

So this step comes in two parts, like step 56:

1. **The compiler** learns `?*T`, narrowing, `as *T`'s check and `-> !`,
   but still lets `null` be a `*T`. It becomes the seed (`make seed`).
2. **Everything moves**: hobc, `std.hob`, the kernel, the programs and
   the tests. Then `null` → `*T` becomes an error.

Moving one error at a time would have meant a hundred builds. For the
time of the move, the two new errors (`null` as a `*T`, a `?*T` followed)
were printed without stopping, so one build listed them all: 60 at
the first one. Once a build had none, that went, and the errors stop
the compilation again.

What moved, in hobc:

- **The lookups** return `?*T`: `find_global`, `find_local`,
  `find_field`, `find_method`. A test after each was already there
  (`if g == null || g.kind != Sym.function { tok_error(...); }`):
  that's what the narrowing reads.
- **A local or a global**: `var_access(l, g, ...)` takes one of the two,
  the other `null`. They became `?*Local` and `?*Global`, and the global
  branch says what it knows: `g as *Global`.
- **`find_name`**, which gave a kind and both pointers, gave way in
  `compile_name` to `find_local`, then `find_global`: each tested once,
  each narrowed.
- **`tok_error`, `report_error`, `type_error`** and four helpers became
  `-> !`, and `std.hob`'s `exit`.
- **11 `as *Global` (and `*Field`)**, where hobc knows something the
  compiler can't see: a structure's name read in `decl_layout` was
  entered by `decl_first`, the pass before.

70 `?*` in hobc's code. It compiles itself into the same bytes, as
always: the build checks it.

The kernel had 23 `0 as *File` and `0 as *ArpEntry`: `file_get`,
`file_free`, `arp_find`, `tcp_find` return `?*T` now, and their callers
were already testing; they test `== null`. Its code hardly changes:
`null` is 0, like `0 as *File` was. (`file_pipe` had a variable `none`
for it, gone now: 3 instructions more, as the registers fell differently.)

## What it doesn't catch

**Memory that was never set.** A global `p: *Node;` without a value is
0, and so is a local without one, a structure's `*T` field before it's
given one, and memory fresh from `alloc`. Hob has no "must be given a
value before use" rule, as Rust and Java have for their variables. So
the check that came with step 13 stays, one instruction per use of a
`*T`:
`tests/programs/panic_null.hob` reads a global `*i64` that was never set,
and still panics.

**What can't be narrowed**, fields and globals: a copy in a local, or
`as`.

**The kernel's integers.** The kernel keeps pointers in `i64`s in many
places (a descriptor's `File`, in `fds`): `x as *File` from an integer
isn't checked, as before. That's the raw tool (see `language.md`).

## Testing

`tests/programs/maybe_ptrs.hob`: a list summed with `while n != null`;
an early return; the else branch; `&&` and `||`; a `*T` given to a
`?*T` in an `if p == null`; `as *Node`; a `-> !` function, and a
narrowing after a call to it. `maybe_as_null.hob`: `as` on a null `?*T`,
a panic. `panic_null`, `method_null`: a `*T` never set, still caught.
Errors: `maybe_field`, `maybe_deref`, `maybe_method` (following a
`?*T`), `maybe_to_sure`, `maybe_argument` (a `?*T` where a `*T` goes),
`maybe_after_if`, `maybe_assigned`, `maybe_in_loop`, `maybe_address`,
`maybe_or` (where narrowing ends, or doesn't apply), `null_to_sure`,
`null_returned`, `zero_as_pointer`, `never_returns`, `never_end`,
`never_in_type`. `tok_question`: the `?` token.

## The cost

At run time, nothing for a `*T`: the same code as before. A `?*T`
converted with `as *T` costs the null check of step 13 (one branch,
normally), where the code says so.

hobc: 168 372 bytes for the compiler of part 1, 170 168 once moved to
`?*T`: the 11 checked `as`, and the narrowing of part 2 (a `*T` given
to a `?*T`, and `if p == null { p = ... }`).

| | |
|---|---|
| `lexer.hob` | the `?` token |
| `types.hob` | `?*T` (`count = 1`), `maybe_to`, `is_maybe`; `null` and `?*T` → `*T` refused |
| `expr.hob` | `not_maybe` where a pointer is followed; `as *T`'s check; `null_test` |
| `stmt.hob` | `narrow`, `narrow_back`, `unnarrow`; the conditions' sets; `unnarrow_in_loop`; `-> !` checked |
| `decl.hob` | `-> !` |

## Try it

```
make run
hobby> edit t.hob
```

```
import "std";
struct Node {
    value: i64,
    next: ?*Node,
}
fn last(n: *Node) -> i64 {
    while n.next != null {
        n = n.next;
    }
    return n.value;
}
fn main() -> i64 {
    b: Node = Node { value: 2, next: null };
    a: Node = Node { value: 1, next: &b };
    print_int(last(&a));
    print_char('\n');
    return 0;
}
```

```
hobby> hobc t.hob
t.hob:8:13: error: this pointer can be null (?*Node): check it first (if p != null { ... }) or convert it (p as *T)
```

`n.next != null` tests a field, not a local: nothing is narrowed. And
`n` is a `*Node`, which can't be given a `?*Node`. A local fixes both:

```
fn last(n: *Node) -> i64 {
    next: ?*Node = n.next;
    while next != null {
        n = next;
        next = n.next;
    }
    return n.value;
}
```

```
hobby> hobc t.hob
hobby> t
2
```

### Exercises

- **Narrowing fields**: what would hobc need to narrow `e.local`?
  (Think about what can change it between the test and the use: a call,
  a store through a pointer of the same type.)
- **`?i64`**: an integer that may be missing, like Rust's `Option<i64>`.
  Since step 62, a union can do it. What would `?T` add?
- **"Given before used"**: make `p: *Node;` without a value an error.
  What else would have to change? (A structure with a `*T` field, an
  array of them, `alloc`.)

## Next

Step 67: error messages that show the line.
