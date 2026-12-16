# Step 199: while and for

With `if` (step 198), a script can choose. With loops, it can repeat:

```
i=1
while test $i -le 3
    echo line $i
    i=$((i + 1))
end

for f in *.txt
    echo $f: ; wc < $f
end
```

## while

`while` is `if` that goes back to the top: its command runs, and if it
worked (exit code 0), its lines run, then the command again, until it
doesn't work.

```
fn run_while(lines: [][]const u8, first: i64, start: i64, end: i64) {
    condition: []const u8 = after_first_word(lines[start]);
    ...
    loops += 1;
    while true {
        if check(condition) != 0 || stopped() {
            break;
        }
        code = run_lines(lines[start + 1..end], first + start + 1);
        if breaking { breaking = false; break; }
        continuing = false;
        if stopped() { break; }
    }
    loops -= 1;
    ...
}
```

`block_end` and `run_lines` are step 198's: `opens_block` now knows
`while` and `for` as well as `if`, so blocks of any kind nest in any
other.

`true` and `false` are new commands of sh's own, that work and don't:
`while true` loops until something inside it says `break`.

## for

`for name in words` runs its lines once for each word, the variable set
to it in turn:

```
for f in *.txt                  f is each of the names, in order
for n in 1 2 3                  1, then 2, then 3
for a in $@                     a script's arguments
```

The words go through `parse`, as a command's do, so `$` and wildcards
work in them: `*.txt` is the names that match, sorted (step 183). A
word that comes out empty is no word (step 197), so `for a in $@` with
no arguments doesn't run at all. Each word is set with `assign`, as if
`f=a.txt` had been typed.

## break and continue

`break` leaves the loop it's in; `continue` skips the rest of this turn
and goes on with the next. Both can be deep inside the loop's lines, in
an `if` inside an `if`. Each of those is a `run_lines` call, nested,
and all of them have to stop, up to the loop.

There's no exception to throw here; a flag does it:

```
loops: i64;                             // loops we're in: break needs one
breaking: bool;
continuing: bool;
```

`break` sets `breaking` and returns. Every `run_lines` checks
`stopping()` before each line, so each one on the way out returns at
once, and `run_if` returns after its branch. The loop is the one that
takes the flag down: `breaking` ends it, `continuing` just goes on.
`break` outside any loop (`loops` is 0) is a mistake, said with its
line.

## Ctrl-C in a loop

`while true` with a program in it, `sleep 1` say, used to be a problem
for shells: Ctrl-C stops the program, not sh (step 45), so the loop
would just start the next one. sh can see it, though: a program Ctrl-C
stopped ends with code 255. `stopped()` checks for it after the
condition and after the lines, and the loop ends.

Ctrl-C at the `> ` prompt, while a loop (or an `if`) is still being
typed, used to drop only the line: the block went on asking. It now
drops the whole block. `edit_line` returns an empty line for Ctrl-C, as
before, and sets `ctrl_c`, which `run_typed_block` checks.

A `for` whose name isn't one, `for 1x in a b`, says so:
`sh: for: not a name: 1x`.

## Arithmetic

A counter needs adding: `i=$((i + 1))`. `$(( ... ))` in a word is the
number its inside works out to:

```
echo $((2 + 3 * 4))             14: * / % before + -
echo $(( (2 + 3) * 4 ))         20
echo $((17 % 5)) $((-7 / 2))    2 -3: whole numbers, as Hob's i64
n=$((n * 2))                    variables by name: n, or $n
```

`parse` finds the `))` that closes it (counting the parentheses inside),
and `arithmetic` works it out, a small recursive descent like hobc's
own: `terms` is a sum of `factors`, `factors` a product of `one`s, and
`one` is a number, a variable, a `-`, or a `( ... )` that starts over at
`terms`. That order is what puts `*` before `+`:

```
fn Sum.terms(s: *Sum) -> i64 {
    v: i64 = s.factors();
    while s.wrong.len == 0 {
        ... '+' or '-', then another s.factors() ...
    }
    return v;
}
```

A variable that's empty or unset is 0; one that isn't a number, a
division by zero, a `)` missing: the line isn't run, and sh says why:
`sh: division by zero`.

## Trying it

```
sh> for n in 1 2 3
> echo $((n * n))
> end
1
4
9
```

## What's next

Step 200: jobs in the background, `jobs`, `fg` and `wait`.
