# Step 184: variables, $?, && and ||

A line can now hold several commands, and remember things between them:

```
sh> name=world
sh> echo hello $name
hello world
sh> grep x notes.txt; echo $?
[exited with code 1]
1
sh> mkdir out && cd out
sh:/out> cat nope || echo "no such file"
cat: nope: no such file or folder
[exited with code 1]
no such file
```

## Several commands on a line

Three signs join commands:

| | the next command runs... |
|---|---|
| `a ; b` | whatever happened to a |
| `a && b` | if a worked: its exit code is 0 |
| `a \|\| b` | if a didn't |

They chain from left to right, the way other shells do it. In `a && b
|| c`, if a fails, b doesn't run, and c does, because the last code (a's)
isn't 0.

`run_line` takes the line apart, one piece at a time:

```
fn run_line(text: []const u8) -> i64 {
    l: Line;
    rest: []const u8 = text;
    go: bool = true;
    while true {
        part, joint, rest = next_part(rest);
        ...
        if go && !blank(part) {
            err: []const u8 = parse(&l, part);
            ...  last_code = run(&l);
        }
        if joint == 0 {
            return last_code;
        }
        go = joint == ';' || joint == '&' && last_code == 0 || joint == '|' && last_code != 0;
    }
}
```

`next_part` finds the first `&&`, `||` or `;` outside quotes. It gives
the part before it, which sign it was, and the rest. `|` alone is still a
pipe, and `&` alone at the end is still "in the background": only the
doubled signs join commands.

Each part is parsed just before it runs, not all of them first. That
matters for variables: in `dir=out && mkdir $dir`, `$dir` must be read
after the first part has set it.

`sh -c` goes through `run_line` too, so `on beta "make && ls"` (step 174)
works.

## $?

`last_code` keeps the exit code of the last command that ran. `$?` is
that number, as text. An empty line leaves it alone. sh's own commands
have codes as well: `cd nope` gives 1, so `cd nope || mkdir nope` does
what it says.

## Variables

`name=value` sets a variable. The name is letters, digits and `_`, not
starting with a digit, and the value is everything after the `=`:

```
greeting='hello there'
```

The quotes are taken off as for any word, so the value is `hello there`.
`$name` in a word is replaced by the value. A variable that isn't set
gives nothing. Between `' '`, a `$` is just a `$`; between `" "`, it's
replaced:

```
sh> echo '$name' "$name"
$name world
```

`set` lists the variables, and `unset name` removes one. There are 32 of
them at most, in a table:

```
struct Var {
    name: [VAR_NAME]u8,
    name_len: i64,                      // 0: a free slot
    value: [TEXT]u8,
    value_len: i64,
}
```

The replacing is done in `parse`'s word loop, next to the quotes. On a
`$`, outside `' '`, followed by a letter, `_` or `?`, it reads the name
and puts the value's characters into the word:

```
} else if quote != '\'' && d == '$' && i + 1 < text.len
          && (text[i + 1] == '?' || name_char(text[i + 1], true)) {
    ...
    for v: u8 in get_var(text[i + 1..j]) {
        word[n] = v;
        n += 1;
    }
    i = j - 1;
}
```

The value goes in after the quotes have been decided, so a `*` in a
value doesn't make a pattern, and a space in one doesn't split the word.
That's simpler than other shells, which split values at spaces unless
they're in `" "`.

`run` recognises `name=value` before it looks for sh's own commands: if
the first word is a name, then `=`, the line sets a variable.

The variables are sh's own. hobby_os has no environment that a program
inherits from its parent, so `name=x` then `hello` doesn't give `hello`
a `name`.

## Tab

A command's first word now also comes after `&&`, `||` and `;`, so Tab
offers programs there too (step 182).

## Tests

`tests/shell.py`:

- `name=world`, then `echo hello $name!`, then `'$name'` and `"$name"`;
- a variable that isn't set;
- a value with a space, in quotes;
- `set`, then `unset`;
- `;` with `$?` after a failure, and `$?` after a success;
- `&&` and `||`, after a success and after a failure;
- `cd nope || echo no; echo end`;
- `dir=sub3 && mkdir $dir && cd $dir && pwd`: a variable set by one
  part and used by the next;
- `echo a &&`, which is refused;
- the signs in quotes, which are just text;
- `sh -c 'grep zzz hello.txt || echo $?'`.

## Exercises

- **${name}**: `$name.txt` works, because `.` can't be in a name. But
  `$namex` reads the variable `namex`. Add `${name}x`.
- **An environment**: give each process a block of `name=value` lines
  that spawn copies from its parent, with a system call to read it. Then
  `export name` passes a variable on to the programs sh starts.
- **if**: `if grep -q x notes.txt; then echo found; fi`. Where would it
  go: in `run_line`, or as a part that can hold parts?
