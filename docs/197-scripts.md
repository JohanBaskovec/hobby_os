# Step 197: scripts, with arguments

Until now, every line sh ran was typed. A **script** is a file of lines,
run one after another as if they were typed:

```
sh> cat greet.sh
echo hello $1 and $2  # a greeting
echo $# arguments: $@, from $0
sh> sh greet.sh ada grace
hello ada and grace
2 arguments: ada grace, from greet.sh
sh> greet.sh one
hello one and
1 arguments: one, from greet.sh
```

`sh greet.sh ada grace` runs it. So does `greet.sh ada grace`: a command
whose name ends in `.sh` is a script, and sh runs it with a sh of its
own. Steps 198 and 199 add `if` and loops; this step is the file, its
arguments, and comments.

## A sh that runs a file

sh already took one kind of argument: `sh -c "ls | wc"`, one line and
then the end (step 174). Any other argument is now a script's name,
followed by its arguments:

```
fn main(args: []u8) -> i64 {
    ...
    if args.len >= 3 && equal(args[0..3], "-c ") {
        return run_line(args[3..]);
    }
    if args.len > 0 {                   // sh greet.sh ada: a script (197).
        return run_script(args);
    }
    ...
```

`run_script` reads the whole file with std's `read_file`, cuts it into
lines (a `List` of slices of it, step 187: a `"\r\n"` loses its `\r`),
and runs them:

```
fn run_lines(lines: [][]const u8, first: i64) -> i64 {
    for i: i64 in 0..lines.len {
        script_line = first + i + 1;
        _ = run_line(lines[i]);
    }
    return last_code;
}
```

`run_line` is what a typed line goes through (step 184): `&&`, `||` and
`;`, then `parse` and `run` for each part. Nothing about running a
command changed. When the lines are done, sh ends, and its exit code is
the last line's, as with `-c`. `exit 3` in a script ends it early, with
that code: `exit` ends the sh it's in, and that sh is the script's.

Reading the whole file first, rather than a line at a time as sh reads
what's typed, is for the next two steps: `if` has to find its `end`,
and a loop has to go back to its first line.

## $1 to $9, $# and $@

The arguments are words of sh's own `args`:

```
script_args: [ARGS][]const u8;          // $0 to $9
arg_count: i64;                         // $#
all_args: []const u8;                   // $@
```

`$0` is the script's name, as it was given; `$1` to `$9` are the first
nine arguments; `$#` is how many there are (all of them, even past
nine); `$@` is all of them, as one text. They're variables of a new kind:
their names are one character, so `$1x` is `$1` then `x`, where `$ax` is
the variable `ax`:

```
fn one_char_var(c: u8) -> bool {
    return c == '?' || c == '#' || c == '@' || c >= '0' && c <= '9';
}
```

`$?` was already one of them (step 184); `get_var` now knows the others.
An argument that isn't there is nothing, as an unset variable is.

### No word at all

`echo hello $1 and $2` with one argument used to say `hello one and `,
with a space at the end: `$2` made an empty word, and echo put a space
before it. Other shells drop such a word, and now sh does too: a word
that comes out empty is no word, unless it had quotes. `echo "$2"`
still gives echo an empty argument, on purpose.

## Comments

A `#` that starts a word, outside quotes, starts a comment: the rest of
the line is left out.

```
echo hello   # says hello          echo hello
echo a#b                           a#b: # inside a word
echo $#                            $# is a variable
echo '# not a comment'             in quotes, text
```

`without_comment` cuts it off before `run_line` looks for `&&` and `;`,
so `echo a # b; c` runs only `echo a`. A line that is all comment is an
empty line, and an empty line does nothing (and leaves `$?` alone).

## When something goes wrong

A mistake in a script says where it is, the script's name and the line:

```
sh> sh bad.sh
sh: bad.sh:1: a quote is missing its end
[exited with code 2]
```

`where()` prints `bad.sh:1: ` before the message, when sh is running a
script. A script that isn't there is said as a file that isn't there:
`sh: nope.sh: no such file or folder`.

Inside a script, a command that fails doesn't print `[exited with code
1]`, as it does at the prompt. A script that runs `grep` to find out
whether something is there shouldn't fill its output with notices, and
in `greet.sh | wc` they would be counted with the rest. The code is
still in `$?`. The sh you typed at says it once, for the whole script,
if its exit code isn't 0.

## A name that ends in .sh

```
fn is_script(words: []const u8) -> bool {
    name, rest = split_word(words);
    return name.len > 3 && equal(name[name.len - 3..], ".sh");
}
```

When `run` starts a command whose name ends in `.sh`, it puts `sh ` in
front: `greet.sh ada` becomes `sh greet.sh ada`. The kernel only starts
programs (it reads ELF files), so a script needs a program that reads
it, and sh is that program. Other systems mark a script with a first
line naming its interpreter (`#!/bin/sh`) and let the kernel find it;
the name is simpler, and enough while sh is the only language for
scripts.

The script's sh is a new process, so variables set in the script don't
come back to the sh that ran it, and its `cd` doesn't move it. That's
how other shells behave too.

## Trying it

```
sh> echo 'echo hello $1' > hi.sh
sh> hi.sh world
hello world
```

## What's next

Step 198: `if`, `else` and `end`, on a command's exit code.
