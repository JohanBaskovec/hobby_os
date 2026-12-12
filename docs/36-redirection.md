# Step 36: redirection

**Goal:** the shell connects a command's input and output to files:

```
hobby> ls > list.txt            its output into a new file
hobby> echo more >> list.txt    at the end of a file
hobby> wc < list.txt            a file as its input
```

The program doesn't know. It reads descriptor 0 and writes descriptor 1,
as in step 35; the shell decided, before it started, what they are.

**Code:** [`src/cmdline.hob`](../src/cmdline.hob) (the command line, in
Hob), [`src/shell.s`](../src/shell.s) (`execute_line`, `shell_find`),
[`src/file.hob`](../src/file.hob) (`file_spawn`),
[`src/files.s`](../src/files.s) and [`src/uart.s`](../src/uart.s) (the
capture), [`user/wc.hob`](../user/wc.hob),
[`tests/shell.py`](../tests/shell.py)

## What you'll see

```
hobby> ls > list.txt
hobby> cat list.txt
  calc.hob                454 bytes   (first block 25)
  gfx.hob                 6931 bytes   (first block 26)
  ...
  list.txt                0 bytes   (first block 0)
89 files, 0 folders, 785 KiB free
hobby> wc < list.txt
90 lines, 541 words, 5161 bytes
hobby> wc < hello.txt > count.txt
hobby> hello >> count.txt
hobby> cat count.txt
1 lines, 10 words, 67 bytes
Hello from Hob!
hobby> echo '<b> & </b>'
<b> & </b>
```

`list.txt` is in its own list, empty: the shell made it before `ls` ran.
That's what Unix shells do too.

## The command line, in Hob

Until now, `execute_line` in `shell.s` cut a line in two: the command's
name, then the rest, its arguments, as they were typed. A line now has
more in it: `<`, `>`, `>>`, `&`, quotes, and soon `|`. Cutting that up in
assembly would be long and easy to get wrong, so it's a new part of the
kernel in Hob, like `file.hob` (step 35): `cmdline.hob`.

```
"wc < notes.txt > count.txt &"
        cl_parse
           |
           v
CommandLine: 1 command, in the background
  command 0: name "wc", args "", input "notes.txt", output "count.txt"
```

`execute_line` is now just this:

```
    la      a0, cl_state
    la      a1, line_buf
    call    cl_parse            # a0, a1 = what's wrong ("" if nothing)
    beqz    a1, 1f
    call    console_write       # Say what's wrong.
    ...
1:  la      a0, cl_state
    la      a1, file_table
    call    cl_run
```

`cl_parse` returns a slice, a pointer and a length in `a0` and `a1`
(step 14): an empty one if the line is right, else what's wrong, which
`console_write` prints as it is. `cl_state` is 4 KiB of `.bss` in
`shell.s`, for the `CommandLine`: kernel parts have no globals.

`cl_parse` goes through the line once. Spaces separate; `<`, `>`, `>>`,
`|` and `&` are signs, with or without spaces around them (`wc<a.txt`);
anything else is a word. A word is a file name if it follows `<` or `>`,
else the command's name if it doesn't have one yet, else an argument.
So the redirections can go anywhere: `> count.txt wc < hello.txt` is
the same line.

The arguments are the words, joined with one space. `echo a    b` used to
print the spaces as typed; it prints `a b` now, as Unix shells do.

## Quotes

Now `echo 1 < 2` means "echo's input is the file 2". To print the signs,
put them between quotes, which also keep the spaces:

```
hobby> echo 'a  <b> | c'
a  <b> | c
hobby> echo "it's"
it's
hobby> cat 'my notes'
```

A quote starts a part of the word that ends at the same quote. In it,
everything is an ordinary character, even the other quote. The quotes
themselves aren't kept, and a word can be made of several parts:
`a'b c'd` is the word `ab cd`.

## A program's descriptors

In Unix, a shell starts a program with `fork` then `exec`: the child,
still running the shell, opens the files and moves them to 0 and 1
(`dup2`), then becomes the program, which keeps its descriptors. Our
kernel has no `fork`: `proc_spawn` makes a process from a file. Step 35
already gave it its descriptors from `t.spawn`, a list of 8 that was
always the console. So `cl_run`:

1. opens the files, with `file_open_file`, the function `open` uses,
   without a descriptor: `MODE_READ` for `<`, `MODE_WRITE` (a new, empty
   file) for `>`, `MODE_APPEND` for `>>`;
2. puts them in `t.spawn[0]` and `t.spawn[1]` (`file_spawn`);
3. starts the program: `proc_spawn` copies `t.spawn`, and counts the
   references (`refs` += 1, in `file_inherit`);
4. puts the console back in `t.spawn`, and releases its own references.

The program now has the only references. When it ends, `proc_exit`
closes its descriptors (step 35): the last close writes the file's block
and its folder entry. The shell has nothing to clean up, even for a
program in the background.

If the program doesn't exist, the file was made all the same: the shell
opens the files first. Unix does the same (`nothere > y.txt` makes an
empty `y.txt` in bash too).

`wc` changed a little: without a file's name, it counts its standard
input, a piece at a time, so `wc < list.txt` works. And `wc` alone counts
what you type, until Ctrl-D.

## The shell's own commands

`ls`, `echo`, `cat` and the others aren't programs: they're functions of
the kernel, in `shell.s` and `fs.s`. They print with `uart_putc`, one
character at a time, and they have no descriptors.

We could change them all to write to a `File`. Instead, `uart_putc`
itself is redirected while one of them runs:

```
uart_putc:
    la      t0, shell_capture   # Step 36: the shell's command prints into a
    ld      t0, 0(t0)           # file ("ls > list.txt"), not here.
    bnez    t0, capture_putc
    ...
```

`cl_run` sets `shell_capture` to the `File` (`capture_set`), calls the
command, and sets it back to 0. `capture_putc` leaves out the `\r`s (on
the terminal, a line ends with `\r\n`; in a file, with `\n`) and hands
each character to `file_put_char`, in `file.hob`. It saves every register
it may change but `t0` and `t1`, because `uart_putc`'s callers count on
it.

Is anything else printing while the capture is on? The kernel's code is
never interrupted by another process (step 8): the timer only switches
programs that run in user mode, and `ls` runs in the kernel. Interrupts
don't print. That leaves `panic`, which turns the capture off first: a
kernel's last words go on the terminal.

Two differences with a program:

- `<` makes no sense for them: they don't read an input. The shell says
  so.
- Their error messages go into the file too: `cat nothere > x.txt` puts
  "No such file or folder." in `x.txt`. A program has a separate error
  output, descriptor 2, which stays on the console; the shell's own
  commands have only one.

## The mistakes

Each with its message, and nothing is run:

```
hobby> ls >
a file name is missing after < or >
hobby> echo a > b > c
one > per command
hobby> echo a & b
& goes at the end of the line
hobby> > x.txt
< and > need a command
hobby> echo 'abc
a quote is missing its end
hobby> wc < nothere.txt
nothere.txt: No such file or folder.
```

The last one comes from `cl_run`, after `cl_parse` found the line right:
it uses the file system's own messages (`fs_print_error`).

## Testing

`tests/shell.py` boots a disk with `wc` and `hello`, and types lines:
`ls`, `echo` and `help` into files (`help` gives 1,200 bytes, more than a
block, and the file must hold what `help` prints on the terminal);
`>` again to start a file again; `>>` to a file, and to one that isn't
there yet; `wc` with `<`, then with `<` and `>` at once; a program with
`>>`; redirections at the start of a line and without spaces; in the
background; quotes; and every mistake above.

`tests/screen.py` printed every character of the font with `echo`: now
it puts them between quotes (`'` itself goes between double quotes:
`'it'"'"'s'`).

## The cost

| | |
|---|---|
| `cmdline.hob` | 348 lines |
| the kernel | 53,280 → 61,472 bytes |
| `execute_line` | 130 lines of assembly → 20 |

## Try it

```
hobby> ls > list.txt
hobby> cat list.txt
hobby> wc < list.txt
hobby> echo first > notes.txt
hobby> echo second >> notes.txt
hobby> cat notes.txt
hobby> wc < notes.txt > count.txt
hobby> cat count.txt
hobby> help > help.txt
hobby> wc help.txt
hobby> echo '1 < 2 & 3 > 2'
```

### Exercises

- **`2>`**: give `cmdline.hob` a third redirection, for a program's
  error output. What must `file_spawn` do?
- **`<` for the shell**: make `ls < x` an error in `cl_parse` instead of
  `cl_run`. What does `cl_parse` need to know?
- **Escapes**: `echo a\ b` in Unix is `echo 'a b'`. Add `\` to
  `cl_parse`.
- **Variables**: `set name=world`, then `echo hello $name`. Where would
  you keep them, and where does `$name` become `world`?
- **Overwriting**: `cat a.txt > a.txt` empties `a.txt` before `cat`
  reads it, in Unix as here. Make the shell refuse it.

## Next

Pipes: `ls | wc`. The output of one program becomes the input of
another, through a buffer in the kernel instead of a file. Both run at
the same time: the reader sleeps until there's something to read, the
writer until there's room.
