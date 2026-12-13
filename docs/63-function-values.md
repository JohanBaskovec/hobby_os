# Step 63: functions as values

**Goal:** a function can be kept in a variable, a field or a table, and
called through it.

The shell's own commands were a chain of `if`s:

```
if equal(name, "cd") {
    return cd(rest);
} else if equal(name, "exit") {
    ...
} else if equal(name, "kill") {
    return kill_all(rest);
}
```

Now they're a table, and one loop:

```
struct Builtin {
    name: []const u8,
    run: fn([]const u8) -> i64,
}

builtins: [_]Builtin = {
    { "cd", cd },
    { "exit", exit_shell },
    { "kill", kill_all },
};

for b: Builtin in builtins {
    if equal(name, b.name) {
        return b.run(rest);
    }
}
```

A new command is a function and a line in the table. The kernel's
system calls work the same way: a table of addresses, `syscall_table` in
assembly since step 7, indexed by the call's number.

## The rules

```
fn add(a: i64, b: i64) -> i64 { return a + b; }
fn mul(a: i64, b: i64) -> i64 { return a * b; }

fn apply(op: fn(i64, i64) -> i64, a: i64, b: i64) -> i64 {
    return op(a, b);
}

apply(add, 3, 4);                   // 7
op: fn(i64, i64) -> i64 = mul;
op(6, 7);                           // 42
ops: [_]fn(i64, i64) -> i64 = { add, mul };
ops[1](2, 3);                       // 6
t: fn() = tick;
t();                                // no result: a statement
q: i64, r: i64 = dm(17, 5);         // several: assigned
```

- A **function type** is `fn(T, ...)`, then `-> R` or `-> (R, S)` if it
  gives results. Two function types are the same if their parameters'
  and results' types are.
- A function's **name without `(`** is its address, a value of its type.
- A value of a function type **followed by `(`** is a call through it,
  whatever the value is: a variable, an element, a field, a call's result
  (`pick('*')(6, 7)`). Its results follow the same rules as a function's:
  one in an expression, none as a statement (`f();`), several assigned
  (`a, b = f(x);`), or dropped with `_ =`.
- It can be **`null`** (zeros, in a global or a local), compared with
  `==` and `!=`; calling a `null` one is a panic ("null pointer"), not a
  jump to address 0.
- Functions can be **globals' values**, so tables cost nothing when the
  program starts.
- A function in assembly (`fn name(...);` in the kernel) can't be a value:
  hobc doesn't know where it is.

C has function pointers too, with a famously hard syntax:
`int (*op)(int, int)`, and `int (*pick(char c))(int, int)` for a function
returning one. Hob writes the type like any other, after the name:
`pick(c: u8) -> fn(i64, i64) -> i64`.

## The code

A function's address is computed like a string's (step 14): `auipc`
gives the address of the instruction itself, plus a distance, and the
distance is patched at the end, when every function's place is known:

```
    auipc   a0, 0               # add's address: the distance from here,
    addi    a0, a0, -188        # patched by resolve_calls
```

Calls already wrote `jal ra, 0` and remembered it, to patch at the end;
a function's address is one more kind of `Call` (`address: true`),
patched by `patch_auipc_addi`. In a global's value it's a `Fixup` of a
new kind, `FIX_FUNC`: the address `0x40000000 + its place`, like a
string's.

A call through a value uses `jalr` ("jump and link register"): the same
as `jal`, to the address in a register:

```
fn apply(op: fn(i64, i64) -> i64, x: i64) -> i64 {
    return op(x, 1);
}
```

```
    mv      s1, a0              # op: in a register
    mv      s2, a1              # x
    li      a1, 1               # the arguments
    mv      a0, s2
    bnez    s1, ok              # not null?
    li      a0, 3               # (the panic, line 3)
    jal     rt_null
ok:
    jalr    s1                  # jalr ra, 0(s1): the call
```

`compile_call` does it all, now `compile_call_any(g, through)`: the
address is computed first and kept as a temporary (here, `op` is already
in `s1`: no copy), then the arguments as for any call, then the address
is taken back for the `jalr`. The arguments' and results' checks are the
same: a function type's signature is kept in a `Global` entry, like a
function's (`sigs`, in `types.hob`), so `compile_call` doesn't see the
difference.

## Who's calling?

`f(x);` as a statement used to mean "the function f". Now `f` can be a
variable: `compile_call_statement` checks (`is_function_name`), and a
variable goes the way of `compile_assign`, which notices that what it
read is a call (`value_call_end`) followed by `;`. `call_any` tells the
first call through a value that it can give any number of results (a
statement, `_ =`, `a, b =`), not exactly one, as in an expression.

## Functions first

A global's value can be a function declared further down. `decl_pass`
read the functions and the globals in one round, in order: now it reads
every function first, then the globals.

## Using it

`user/sh.hob`: its commands, as above. `exit`'s code moved into a function
of its own, `exit_shell`.

## Testing

`tests/programs/func_values.hob`: functions as arguments and results,
in a variable, in an array and a structure in the data (with a `null`),
called as an element, a field, a call's result; no results as a
statement, several assigned, a structure passed and returned through one;
`==` and `!=`. `func_null.hob`: the panic. Errors: `func_type`,
`func_no_value`, `func_dropped`, `func_args`, `func_not_func`,
`func_table_bad`, `func_compare`, `func_type_array`, `func_type_paren`,
`func_value_multi`.

## The cost

| | |
|---|---|
| `types.hob` | `TypeKind.function`, `sigs`, `sig_type`, `parse_func_type`; `null` for them |
| `expr.hob` | `compile_func_value`, `compile_value_call`; `compile_call_any` with `jalr` |
| `stmt.hob` | calls through values as statements, `_ =`, `a, b =` |
| `decl.hob`, `data.hob` | functions in globals' values; the functions first |
| `sh.hob` | its commands' table |

## Try it

```
make run
hobby> edit t.hob
```

```
import "std";
fn double(x: i64) -> i64 { return 2 * x; }
fn square(x: i64) -> i64 { return x * x; }
fn map(f: fn(i64) -> i64, values: []i64) {
    for v: *i64 in values {
        *v = f(*v);
    }
}
numbers: [_]i64 = { 1, 2, 3, 4 };
fn main() -> i64 {
    map(square, numbers[..]);
    map(double, numbers[..]);
    for n: i64 in numbers {
        print_int(n);
        print_char(' ');
    }
    print_char('\n');
    return 0;
}
```

```
hobby> hobc t.hob
hobby> t
```

### Exercises

- **The kernel's system calls**: `syscall_table` is in assembly. With
  function values, could it be a Hob table? What stops it today (look at
  what a function in assembly can't be)?
- **Closures**: `map` can't take a function that "remembers" a number
  (multiply by `k`): a function value is only an address. Languages with
  closures pass the address and the remembered values together. How
  would you do it here, with a structure?
- **No check**: the `bnez` costs a branch per call. When can the compiler
  know a function value isn't `null`? (Step 66 brings pointers that can't
  be.)

## Next

Step 64: methods, `p.move_by(1, 2)` for `move_by(&p, 1, 2)`.
