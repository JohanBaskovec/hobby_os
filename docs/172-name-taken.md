# Step 172: what took a name

**Goal:** when a name can't be declared, the error says what has it
already, and where.

```
total.hob:8:5: error: total is already a function of this file, line 3: Hob doesn't let a name hide another
    total: i64 = 0;
    ^
```

## Before

Hob has no shadowing (step 12): a variable can't have the name of
another variable, a parameter or a global of its file. The error said
so, and no more: "this name is already used (Hob doesn't let a name
hide another)". In a long function, or for a global 400 lines up, the
reader had to go and look for it. Two functions of the same name: "this
name is already declared", with the second one shown, not the first.

## Where each name was declared

Each global's entry (`Global`) and each local's (`Local`) keeps the
line it was declared on, `line`, and a local whether it's a parameter.
`taken_error(name, then)` builds the message:

| the name is... | the message says |
|---|---|
| a parameter | `a is already a parameter of this function` |
| a variable | `y is already a variable of this function, line 2` |
| a global of this file | `x is already a global of this file, line 1` |
| a function, constant, structure... | `f is already a function of this file, line 1` (`kind_name`: a function, a method, a constant, a structure, a union, an enumeration, a generic function or structure) |
| built in | `syscall is built in` |

then what to do: for a new local, "Hob doesn't let a name hide
another"; for a global declared twice, "give one of them another
name"; for a built-in's name, "it can't be declared". The same name
twice in one declaration (`a: i64, a: i64 = ...`): "a is twice in this
declaration".

A global of *another* file isn't in the way (step 76): a local can be
called `name` even if the program has a global `name`; a library's
parameter keeps working. Only this file's names are.

## The test

`tests/errors`: the seven that were "already used" or "already
declared" have their new messages (`same_local`, `same_param`,
`same_in_multi`, `shadow_global`, `same_function`, `method_twice`,
`redefine_builtin`), and two more: a local named like a function of the
file (`local_hides_function`), a constant named like a structure
(`same_struct`).

## What's next

Steps 173 to 176: more machines. Step 173: their names wherever an
address goes.
