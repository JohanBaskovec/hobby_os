# Step 114: Build from the Editor

**Goal:** write a program in the Editor, build it, see its errors, fix
them, and run it, all without leaving the desktop. The Editor gets a
third menu:

| Build | key | what it does |
|---|---|---|
| Build | Ctrl-B | save the file, run `hobc` on it, list its errors |
| Run | Ctrl-R | build, then run the program in a Terminal |
| Next Error | F8 | go to the next error in the list |

```
  ┌ hi.hob - Editor ──────────────────────────┐
  │ File  Edit  Build                         │
  │ import "std";                             │
  │ fn main(args: []u8) -> i64 {              │
  │     print(|greeting);                     │
  │ ...                                       │
  │───────────────────────────────────────────│
  │ hi.hob:3:11: error: unknown name          │  ← the errors
  │───────────────────────────────────────────│
  │ Error 1 of 1: error: unknown name  Ln 3, Col 11
  └───────────────────────────────────────────┘
```

Nothing new is needed in the kernel or in hobc: the Editor runs hobc as
the shell does, with `spawn`, and reads what it prints through a pipe.
The work is in putting the pieces together.

## hobc, as a child

`build` saves the file if it changed (hobc reads the disk, not the
Editor's memory), then:

```
pid: i64 = spawn_job(command, nothing[0], out[1], out[1], NEW_GROUP, false, true);
```

- `command` is `hobc hi.hob`;
- its output and its errors go to `out[1]`, a pipe whose other end the
  Editor keeps;
- its input is `nothing[0]`: a pipe nobody writes to. The Editor's own
  fd 0 is desk's pipe, with the Editor's events on it: hobc must not
  have that. (hobc never reads its input; a program that did would see
  the end at once.)
- `NEW_GROUP`: a group of its own, like what sh starts.

Then the Editor closes the ends that are hobc's now (`out[1]`,
`nothing[0]` and `nothing[1]`). That matters: the read end sees the end
of the output only when every write end is closed, and the Editor's own
copy would keep it open for ever.

## Two things to wait for

hobc takes a moment: it compiles std.hob too. The Editor mustn't freeze
meanwhile: it should still redraw when it's uncovered, scroll, show the
menu. So while hobc runs, main waits for **two** descriptors with `poll`
(step 85), as the Terminal does with sh:

```
if building > 0 {
    fds[0] = STDIN;                 // desk's messages
    fds[1] = from_build;            // what hobc writes
    ready: i64 = poll(fds[..], -1);
    if ready & 2 != 0 {
        take_output();
    }
    if ready & 1 == 0 {
        continue;
    }
}
m: Message = window_next();
```

`take_output` keeps what it reads (8 KiB at most). When `read` returns 0,
hobc's output has ended: the Editor closes its end, `wait`s for hobc's
exit code, and looks at what it said (`built`).

## Errors, read back

hobc's errors (step 67) look like this:

```
hi.hob:3:11: error: unknown name
    print(greeting);
          ^
```

The first line has all the Editor needs. `find_errors` looks at each line
of the output, and `error_from` keeps those of the form
`name:line:column:`, a name, two numbers between colons. For each:

- its line and column (hobc counts from 1, text.hob from 0);
- whether it's in this file: hobc names the file where the error is,
  which could be std.hob, imported;
- where its line is in the output, to show it.

The list goes under the text, as high as up to 4 errors (`error_list`):
`text_box` is that much shorter, so the scroll bar and the rest of the
Editor's layout follow without being told.

`go_to_error` puts the cursor at the error (`doc.move_to`) if it's in
this file, scrolls it into sight, marks it in the list, and says it on
the status bar: `Error 1 of 1: error: unknown name`. A click on a line of
the list goes to that one; F8, to the next.

hobc stops at the first error in a function's code, so there's usually
one; `static_assert`s (step 69) are all reported at once. So the usual way is the cycle: Build, fix, Build
again. The Editor saves each time: Ctrl-B is all it takes.

## Run

If hobc's exit code is 0, it wrote the program: its last line is on the
status bar (`hobc: wrote hi (... bytes)`). With Run, `run_program` asks
desk to start a Terminal (`window_start_program`, step 107) with the
program's name:

```
terminal ./hi
```

Since step 107, the Terminal types what it's given at sh's first prompt:
`./hi` runs, in its own window, its output in the Terminal. (`./`: sh
looks in its folder first, then in the root, which has programs of its
own; a path says which.)

## Tests

`tests/screen.py`, `test_build`: in the Editor, a program with two
mistakes, in two functions.

1. Ctrl-B with no name yet: the Save As dialog, and "Save it first".
   `hi.hob`, Enter.
2. Ctrl-B: hobc runs; `Error 1 of 1: error: unknown name` at Ln 3, Col
   11, and the error in the list.
3. Up, then a click on the error: Ln 3, Col 11 again.
4. The mistake fixed, Ctrl-B: saved, built again, the next error, at
   Ln 7, Col 12. Up, F8: there again.
5. Fixed, Ctrl-R: a Terminal, which runs `./hi`: `built here`. Its last
   line on the Editor's status bar: `hobc: wrote hi (`.
6. In the shell, after desk: `hi` is a program like any other.

## Exercises

- **More errors at once**: hobc stops at the first error in a
  function's code. Make it go on to the next function instead: a function with an error is skipped, its errors
  noted, and `errors_stop` ends it after pass 2.
- **Errors in other files**: a click on an error in std.hob says
  nothing. Open that file instead (`load`), then go to the line.
- **Build in the background**: hobc in its own group can be stopped:
  Esc while it builds, `kill(building)`.
- **Run in place**: run the program with its output to a second list
  under the text, without a Terminal. What about a program that reads
  keys?
