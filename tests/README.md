# Tests for the Hob compiler, the assembler, the boot loader, the file system, the block cache, the disk that sleeps, power cuts, the screen, the keyboard, open files, the shell, the network, the harts and the sound card

```bash
make test
```

`make test` boots hobby_os in QEMU and, in its shell, compiles and runs
each test, as you would by hand. Since step 48, every test machine has 4
harts (processor cores): the programs spread over them, the kernel lock
between them. `make test TEST_SMP=1` runs them on one, and
`HOBBY_SMP=2 python3 tests/shell.py` one suite on two (`tools/machine.py`). It checks that the output is exactly what
was expected. It runs several QEMUs at once and takes a few seconds. Then
it tests the assembler, asm (see [below](#the-assembler)), the boot
loader (see [further](#the-boot-loader)), the file system's folders (see
[folders](#folders)), the screen and the keyboard (see
[below](#the-screen-and-the-keyboard)), and open files (see
[the end](#open-files)).

```
Running 531 tests...
531/531 passed
python3 tests/asm.py
Running 68 assembler tests...
68/68 passed
python3 tests/boot.py
ok   loads the kernel
...
All the boot loader tests passed
python3 tests/fs.py
ok   mkdir work
...
All the file system tests passed
python3 tests/cache.py
-- the cache
ok     cache: its three lines
...
all passed
python3 tests/sleeps.py
-- 1 hart: the disk and a program that computes
ok     bench cmp big1 big2: the same
...
all passed
python3 tests/crash.py
-- check and powercut
ok     check on a new disk: 3 files, no problems
...
all passed
python3 tests/screen.py
ok   the boot messages, printed before the screen was set up
...
All the screen and keyboard tests passed
python3 tests/files.py
ok   console: a line, when Enter is pressed
...
All the file tests passed
python3 tests/shell.py
ok   ls > list.txt: nothing on the screen
...
All the shell tests passed
python3 tests/net.py
ok   the card, found at boot
...
All the network tests passed
python3 tests/harts.py
-- 1 hart
ok   boots
...
all passed
```

The tests use the compiler `make` built, `build/user/hobc`. Two options of
`run.py` help to compare compilers:

- `--hobc FILE` puts FILE on the test disks under the name `hobc`, so the
  tests run with another compiler: `--hobc seed/hobc`.
- `--save DIR` copies every program the tests compiled out of the disks,
  into DIR. `diff -r` compares two such folders.

Until step 19, `make test` used them to run every test with both the
assembly compiler and the one in Hob, and checked that they wrote the same
programs, byte for byte.

## The four kinds of tests

| Where | What it checks |
|-------|----------------|
| `programs/` | Programs that must compile, and print exactly their `.expect` file |
| `errors/` | Programs with one mistake: hobc must report it with the right message, line and column |
| `tokens/` | Files for the lexer: `tokens NAME.hob` must print exactly their `.expect` file (made by the assembly lexer, which the Hob one replaced in step 17) |
| `exprs.py` | 63 expressions, most of them compiled twice: computed by the compiler, and computed by the program at run time. Both must give the value written next to the expression |

The `.expect` file of a test holds what the shell printed:

- what `hobc NAME.hob` printed, without its `hobc: wrote NAME (N bytes)`
  line, since sizes change each time the code generator improves;
- then, if it compiled, what `NAME` printed, including the shell's
  `[exited with code N]` (shown when the code isn't 0).

Every test disk also has [`disk/std.hob`](../disk/std.hob), so a test can
`import "std";` for `print`, `print_int`...

So for an error test, the `.expect` file is the error (with its line and
a `^` under the column, since step 67) and hobc's exit code:

```
mixed_types.hob:4:16: error: mismatched types: u8 and i64
    c: i64 = a + b;
               ^
[exited with code 1]
```

A test whose first line is `// hobc -k` is a part of the kernel (step 30,
[docs/30-kernel-in-hob.md](../docs/30-kernel-in-hob.md)). It's compiled
with `hobc -k NAME.hob`, which writes `NAME.s`, and nothing runs. Its
`.expect` file holds `NAME.s` without the `.word` and `.byte` lines: the
labels and the calls of the kernel's functions, which don't change when
the code generator does.

A test that ends in a panic shows it in its `.expect` file, with the
exit code 255: `programs/switch.hob` ends with a value no case has,
`panic: no case for 9 in this switch, line 7` (step 56,
[docs/56-enum-and-switch.md](../docs/56-enum-and-switch.md)).
`programs/enums.hob` tests enumerations, and the `errors/enum_*` and
`errors/switch_*` tests what hobc refuses. `programs/for_each.hob` and
`programs/loop_names.hob` test step 57's loops
([docs/57-for-each-and-loop-names.md](../docs/57-for-each-and-loop-names.md)),
`programs/defer.hob` and `errors/defer_*` step 58's `defer`, and
`programs/try.hob` and `errors/try_*` step 59's `try`.
`programs/struct_values.hob` and `errors/lit_*` test step 60's
structures as values
([docs/60-struct-values.md](../docs/60-struct-values.md)).
`programs/const_expr.hob`, `errors/const_*` and `errors/table_*` test
step 61's constant expressions and tables
([docs/61-constant-expressions.md](../docs/61-constant-expressions.md)).
`programs/unions.hob`, `errors/union_*`, `errors/match_*` and
`errors/variant_*` test step 62's unions and `match`
([docs/62-unions-and-match.md](../docs/62-unions-and-match.md)).
`programs/func_values.hob`, `programs/func_null.hob` and `errors/func_*`
test step 63's functions as values
([docs/63-function-values.md](../docs/63-function-values.md)).
`programs/methods.hob`, `programs/method_null.hob` and `errors/method_*`
test step 64's methods
([docs/64-methods.md](../docs/64-methods.md)).
`programs/many_args.hob`, `errors/too_many_params`,
`errors/too_many_results`, `errors/func_type_params`,
`errors/outside_many_args` and `errors/try_many_results` test step 65's
arguments and results past `a7`
([docs/65-many-args.md](../docs/65-many-args.md)).
`programs/maybe_ptrs.hob`, `programs/maybe_as_null.hob`,
`errors/maybe_*`, `errors/null_to_sure`, `errors/null_returned`,
`errors/zero_as_pointer`, `errors/never_*` and `tokens/tok_question` test
step 66's pointers that can't be null
([docs/66-non-null-pointers.md](../docs/66-non-null-pointers.md));
`programs/panic_null.hob` and `programs/method_null.hob` the null check
that stays, for memory never set.
`errors/several_errors`, `errors/caret_tab` and `errors/too_many_errors`
test step 67's error messages
([docs/67-error-messages.md](../docs/67-error-messages.md)).
`programs/trace`, `programs/trace_std` and `programs/trace_deep` test
step 68's stack traces ([docs/68-stack-traces.md](../docs/68-stack-traces.md)),
and every test that panics shows its trace.
`programs/static_assert`, `errors/assert_false`, `errors/assert_not_const`
and `tokens/tok_static` test step 69's `static_assert`, and
`programs/kernel_inc` the structures a part of the kernel writes for the
assembly ([docs/69-offsets-and-checks.md](../docs/69-offsets-and-checks.md));
the `hobc -k` tests show the `.inc` file too.
`programs/csr_counters`, `programs/csr_kernel`, `errors/csr_variable`,
`errors/csr_range` and `errors/csr_dropped` test step 70's control
registers ([docs/70-control-registers.md](../docs/70-control-registers.md)),
and `tests/shell.py` its trap handler, with the shell's `ebreak`.
`programs/tests`, `programs/tests_pick`, `programs/tests_panic`,
`programs/tests_none`, `programs/tests_skipped`, the five `errors/test_*`
and `tokens/tok_test` test step 71's `test` blocks
([docs/71-tests.md](../docs/71-tests.md)): a test whose first line is
`// hobc -t` is compiled with `hobc -t`, then `NAME_test` runs its tests.
`disk/words.hob`'s own tests run too, expected in
`programs/disk_words.expect`.
`programs/float_basic`, `programs/float_values`, `programs/float_math`, the
nine `errors/float_*` and `tokens/tok_float` test step 72's floats
([docs/72-floats.md](../docs/72-floats.md)), and `disk/mandel.hob` runs,
expected in `programs/disk_mandel.expect`; `math.hob` is on every test
disk.
`programs/stack_deep` and `programs/stack_overflow` test step 73's stacks
that grow ([docs/73-stacks-that-grow.md](../docs/73-stacks-that-grow.md)):
3 MiB deep, a buffer the kernel writes in before the program touched it,
and a recursion that never ends; `errors/frame_too_big` is now over 1
MiB; `shell.py` checks `ps`'s MEMORY column.
`programs/exe_rewrite` tests step 74's programs read as they run
([docs/74-programs-on-demand.md](../docs/74-programs-on-demand.md)): it
replaces its own file, then reads a page of it for the first time (its
stack trace's names, at a panic), from the old blocks, kept for it.
`programs/cow_share` tests step 75's copy on write
([docs/75-copy-on-write.md](../docs/75-copy-on-write.md)): a copy of
itself shares its pages, writes to them, and the kernel too, and ends;
the parent's are as they were. `shell.py` checks that 3 `spin`s share
their pages (`ps`).
`programs/namespaces` tests step 76's namespaces
([docs/76-namespaces.md](../docs/76-namespaces.md)), with
`programs/lib_left.hob` and `programs/lib_right.hob`, which declare the
same names: `lib_left.name`, each file's own inside it, std's `print`
hidden by the program's; `errors/ambiguous_name`, `errors/not_in_file`
and `errors/new_name_qualified` are the mistakes.
`programs/float32` tests step 77's `f32`
([docs/77-f32.md](../docs/77-f32.md)): each result's bits, conversions,
constants rounded to f32 by the compiler; `errors/f32_too_big` and
`errors/f32_from_f64` are the mistakes.
`programs/generics` tests step 78's generic functions
([docs/78-generics.md](../docs/78-generics.md)): `max`, `swap`,
`reverse`, `sort` with a comparator (on numbers, strings and
structures), two type parameters, a generic calling a generic, an
instance as a value; `programs/generic_panic` uses one from another
file (`lib_generic.hob`), and panics in it: the trace says `at[u8]`.
`errors/generic_*` are the mistakes: a type nothing tells, a structure
compared (the error says which instance), no types, too many.
`programs/generic_structs` tests step 81's generic structures
([docs/81-generic-structures.md](../docs/81-generic-structures.md)):
`List[T]` and its methods for numbers, slices, structures and floats,
`Pair[A, B]` and its sizes, a `Node[T]` that points to its own kind, a
structure holding instances, and generic functions whose `T` is found
from a `List[T]`; `programs/generic_struct_trap` panics in a method (the
trace says `Stack[u8].push`), and `errors/generic_struct_*`,
`generic_type_count`, `generic_method_*` and `generic_union` are the
mistakes.
`programs/private_names` (with `lib_private.hob`) and
`programs/import_as` test step 82
([docs/82-private-names.md](../docs/82-private-names.md)): a library's
`_helper`, `_Box` and `Counter._bump` working in it, a program's own
`_helper`, and three files imported as `l`, `r` and `p`;
`errors/private_*` and `errors/import_as_*` are the mistakes.
`programs/unused_code` (with `lib_shadow.hob`) tests step 83
([docs/83-unused-code.md](../docs/83-unused-code.md)): the functions
kept although only a method call, a global, a local, a generic or a
`defer` reaches them, and a local named like an imported file (its
method was once left out); `errors/unused_error` checks that a function
nothing calls is still checked.
`programs/float_regs` tests step 84
([docs/84-float-registers.md](../docs/84-float-registers.md)): float
variables in `fs` registers across calls and recursion, more floats than
registers, a name that is an f64 in one block and an i64 in another,
float temporaries deeper than four and across a call, and the built-in
`sqrt` on f64s and f32s; `errors/sqrt_int` is `sqrt` of an integer.
`programs/poll_pipe` tests step 85 ([docs/85-poll.md](../docs/85-poll.md)):
`poll` on two pipes, with and without a time limit, a pipe's end, a pipe
written by another program (the test itself, run as `poll_pipe late`)
while it waits, bad descriptors and a file. `tests/net.py` tests nc, now
built on `poll`, and a line left half typed when nc ends.
`programs/shutdown_bad` tests step 86
([docs/86-half-close.md](../docs/86-half-close.md)): `shutdown` of what
isn't a TCP connection; `tests/net.py` checks that nc's input ending
reaches the other end (FIN), whose answer nc still prints.
`programs/fork` tests step 87 ([docs/87-fork.md](../docs/87-fork.md)):
what a child sees and writes of its parent's memory (globals, heap, stack,
a float), a pipe between them, a grandchild, 200 children each writing
1 MiB (a page lost each time would show), a new copy of the program
that mustn't get the pages the parent wrote, and forks until no slot is
left.
`programs/read_only` and `programs/read_only_all` test step 88
([docs/88-read-only-code.md](../docs/88-read-only-code.md)): the header
hobc writes, with and without data; stores to the code, from the program
and from a forked child, kill it; `read` into a string is refused.
`tests/net.py` tests `chat` (step 89,
[docs/89-chat.md](../docs/89-chat.md)) with five connections at once: names,
lines in pieces, the console's lines, a fifth client let in when one
leaves, and Ctrl-D.
`tests/shell.py` tests step 90's tools
([docs/90-uniq.md](../docs/90-uniq.md)): `sort -k` (as bytes, as numbers,
reversed, a missing field), `uniq` and its `-c`, `-d`, `-u`, in pipes, and
`wc -l`, `-w`, `-c`.
`tests/screen.py` tests the mouse (step 91,
[docs/91-mouse.md](../docs/91-mouse.md)), moved and clicked from QMP:
found at boot, ignored by the console, and in `sketch` its pointer, what
the pointer covered coming back, a drag that draws, the right button and
the wheel, a click; `programs/no_screen`, the mouse without the screen.
`programs/font` tests step 92's fonts
([docs/92-fonts.md](../docs/92-fonts.md)): a font of its own, loaded and
drawn on a screen of 12 x 3 pixels in memory, cut at the edges, its
widths, and seven files that aren't fonts; `tests/screen.py` checks
`sketch`'s bar, written with the real fonts, pixel for pixel.
`tests/screen.py` tests the desktop (step 93,
[docs/93-desktop.md](../docs/93-desktop.md)): `date` against the host's
clock; `desk`'s windows, their titles and insides pixel for pixel, a
click that raises one, a drag by the title, the X, the start button, the
clock. `disk/calendar.hob`'s own tests run as `words`' do, expected in
`programs/disk_calendar.expect`: dates from 1969 to 2100, leap days.
And step 94's windows ([docs/94-windows.md](../docs/94-windows.md)):
minimized and back from the taskbar, maximized and restored by a double
click, resized by an edge and a corner and no smaller than 200 x 100,
the pointer's shape on an edge.
Step 95's start menu ([docs/95-start-menu.md](../docs/95-start-menu.md)):
its items and band, the item under the pointer lit and its submenu
open, an item that raises a window, a desktop colour from Settings, Esc
and a click elsewhere closing it, About, back to the shell, and power
off: QEMU stops.
Step 96's Calculator ([docs/96-calculator.md](../docs/96-calculator.md)):
from the Programs menu, its buttons clicked, a button held in and out as
the pointer leaves it, typed keys, dividing by zero, and its buttons
laid out again when maximized. `disk/calc.hob`'s own tests run as
`words`' do, expected in `programs/disk_calc.expect`: the arithmetic,
key by key, without a screen.
Step 97's Editor ([docs/97-editor.md](../docs/97-editor.md)): typing,
the cursor's keys, the title's `*`, the status bar, Save As with its
dialog, File's New, Open and Exit, a click that places the cursor, a
file that isn't there, Page Down, the scroll bar's arrow, the wheel and
its thumb, and what it saved, read back in the shell. `disk/text.hob`'s
own tests run as `words`' do, expected in `programs/disk_text.expect`.
`programs/share` tests step 98's shared memory
([docs/98-shared-memory.md](../docs/98-shared-memory.md)): a parent and
its child writing and reading the same region, a second key, `unshare`,
a region made again zeroed once nobody has it, and the errors;
`tests/shell.py` counts regions with `mem` (`shell/hold.hob` holds one):
one for two holders, freed when the last ends, by `kill` or Ctrl-C too.
`programs/many_fds` tests step 99's 16 descriptors
([docs/99-surfaces.md](../docs/99-surfaces.md)): 6 pipes and a file,
then none left, and `poll` on 16 of them (17 is refused);
`programs/surface` has a child draw with gfx.hob into memory it shares
with its parent (`gfx_surface`), and the parent count the pixels; then
two surfaces, one after the other. `programs/files` and `programs/folders`
now find 16 descriptors before they run out.
`programs/messages` tests step 100's messages between desk and its
programs ([docs/100-window-server.md](../docs/100-window-server.md)),
through a pipe: their size, three in a row, one written in two parts
read whole, a title cut to fit, the end; `programs/share` checks that a
region's room is used again, and that nobody gets more of a region than
it has. `tests/screen.py` starts `greeter` from desk's menu: its window,
drawn by its own process, clicks and keys sent to it, its title,
maximized and resized, closed.
`programs/buttons` tests step 101's widgets.hob
([docs/101-calculator.md](../docs/101-calculator.md)): a button pressed,
moved off and back on, let go on it and off it, another window's release
ignored; a raised box's pixels. `tests/screen.py` runs step 96's
Calculator tests on the Calculator as a program of its own, and checks
it's in Processes, started once.
Step 102 ([docs/102-editor-and-processes.md](../docs/102-editor-and-processes.md))
runs step 97's Editor tests on the Editor as a program, its menu bar
desk's, its dialog a second window; File, Exit ends its process;
Processes is in its own table.
`programs/try_write` tests step 103's `try_write`
([docs/103-crashes.md](../docs/103-crashes.md)): all or nothing into a
pipe, nothing once it's full, an error code for a pipe nobody reads,
and the program still running. `tests/screen.py` compiles two programs
that go wrong, `crash` and `hang`, and runs `desk crash hang`: the one
that crashes loses its window and desk carries on; the one that stops
reading its events is "Not Responding", and its close button ends it;
Ctrl-C on desk, and Back to the shell, end desk's programs too.
Step 104 ([docs/104-more-processes.md](../docs/104-more-processes.md))
raises the limits: `programs/spawning` starts 29 programs before the
table is full, `programs/fork` has room for 32 forks, `programs/many_fds`
fills 32 descriptors and polls 32 (33 refused), `programs/files` and
`programs/folders` open 28 files and 14 pipes; `tests/screen.py` runs
desk with 10 programs from the serial port, 8 of them greeters, checks
`ps` and `mem`, and kills desk: all 10 end.
`programs/kill_down` tests step 105's `kill`
([docs/105-terminal.md](../docs/105-terminal.md)): a grandchild, yes;
a sibling's child, or a PID that isn't there, no. `tests/screen.py`
opens a Terminal: sh's prompt, a line typed and changed, `spin` stopped
with Ctrl-C, a line dropped at the prompt, `escapes` drawn as on the
console, `ps`, a maximized grid, `exit`, and the close button with
`spin` running. desk catches Ctrl-C now: its tests leave by Shut Down.
Step 106's clipboard ([docs/106-clipboard.md](../docs/106-clipboard.md)):
`disk/text.hob` tests `remove` and `insert_text`; `tests/screen.py`
copies the Calculator's result into the Editor, a selected line from
the Editor into a Terminal, where it runs, the Terminal's selected
output back into the Editor, cuts with the Edit menu, and pastes `7*6=`
into the Calculator: `42`.
Step 107's file browser ([docs/107-files.md](../docs/107-files.md)):
`tests/screen.py` makes a folder with Files, opens a Terminal there that
writes a file, sees it appear, opens it in the Editor, deletes it and
the folder, and runs `date` (in a Terminal) and `greeter` (in its own
window) from the list. The Programs menu's items are found by name now
(`program_y`): each new one moves the others up.
Step 108 ([docs/108-games-in-windows.md](../docs/108-games-in-windows.md))
runs sketch and rally from desk's Programs menu, in windows: an arrow
held draws and stops when it's let go (`EVENT_KEY_UP`), Space, a drag,
a new page when maximized; rally's title, its paddles, S held and let
go; Esc ends both.
Step 109 ([docs/109-desk-polish.md](../docs/109-desk-polish.md)) adds
a third program to `desk crash hang`: `slow`, which sleeps 8 seconds
when clicked. The crash leaves a notice with its exit code; `hang` is
Not Responding only after desk's pings go unanswered; its close button
asks, Wait leaves it, End It ends it; `slow`, maximized while its pipe
is full, gets its new size once it reads again.
Step 110 ([docs/110-rename.md](../docs/110-rename.md)) renames in
Files: F2, a name typed in the row, Enter (and a name that's taken,
refused); Ctrl-C and Ctrl-V make `numbers-2.txt`; Ctrl-X, then Ctrl-V in
another folder, moves it; the path, pasted in a Terminal. `shell.py`
tries `mv` (`rename`, system call 39), and `crash.py` cuts the power
after each of its writes.
Step 111 ([docs/111-scrollback.md](../docs/111-scrollback.md)) runs
`ls box` in a Terminal (its folder in blue), `grep` (what it found in
red), `ls | cat` (no colours: not a Terminal's pipe), then 100 lines:
the wheel and Shift-Page Up scroll back to them, a selection there is
copied, typing comes back down. `tests/programs/terminal_mark.hob` tries
system call 40.
Step 112 ([docs/112-full-screen.md](../docs/112-full-screen.md)) runs
`edit` in a Terminal: it asks for the keys at once, types, moves with the
arrows, saves and quits, and `cat` shows the file. `shell.py`'s `echo hi
there | upper`: getc reads a pipe.
Step 113 ([docs/113-undo-and-find.md](../docs/113-undo-and-find.md)):
`disk/text.hob`'s new test blocks undo typing, Backspace and Delete runs,
a cut and a paste, a group at a time, forget the oldest changes when the
log is full, and find. `screen.py`'s `test_editor` undoes "one two three"
a word at a time, then finds "line 5" in `numbers.txt` from the cursor,
F3 the next one, and undoes typing over it.
Step 114 ([docs/114-build.md](../docs/114-build.md)): `screen.py`'s
`test_build` writes a program with two mistakes in the Editor, saves it
when Ctrl-B asks, and builds it: hobc's error is listed and gone to, by a
click and by F8; fixed, built again, the next one; fixed, Ctrl-R runs it
in a Terminal, and the shell runs it after desk.
Step 115 ([docs/115-settings.md](../docs/115-settings.md)): `screen.py`'s
`test_settings` changes the desktop's colour, keeps window places, moves
the Calculator, keeps the programs running, and opens the settings in
the Editor; `/desk.txt` says it all, and the next desk starts that way;
then the places are forgotten, and without the file desk is as before.
Step 116 ([docs/116-chat-window.md](../docs/116-chat-window.md)):
`net.py` pings 10.0.2.15, ourselves, through the loopback. `screen.py`'s
`test_chat_window` runs `chat` in a Terminal and joins it from the Chat
window: the welcome, lines both ways, `/nick`, the server's console, and
the server stopped.
Step 117 ([docs/117-page-viewer.md](../docs/117-page-viewer.md)):
`screen.py`'s `test_page_viewer` runs `serve &` in a Terminal and opens
`http://127.0.0.1/` in the Page Viewer: the heading, the title, a
paragraph, the links; a link followed, Back, a 404, and the page from the
disk.
Step 118 ([docs/118-min-max.md](../docs/118-min-max.md)):
`programs/min_max` uses std.hob's generic `min`, `max`, `clamp` (`low`
wins over `high`) and `abs` on `i64`s, `u8`s and `f64`s;
`errors/min_two_types` gives `min` an `i64` and an `f64`.
Step 119 ([docs/119-builder.md](../docs/119-builder.md)):
`programs/builder` puts texts together with std.hob's `Builder`: numbers
(the smallest `i64` too), padded numbers, a text too long for its room
(cut, never past it), and `clear`.
Step 120 ([docs/120-errors-in-copies.md](../docs/120-errors-in-copies.md)):
`errors/stops_in_functions` has errors that stop hobc in several
functions and in a generic's instance: each is reported, by a copy of
hobc that skips the functions the copies before stopped in;
`errors/stops_too_many` stops after 20. `screen.py`'s `test_build` lists
two errors from one Ctrl-B.
Step 121 ([docs/121-mk.md](../docs/121-mk.md)): `mk.py` runs mk on a
small Mkfile: everything made the first time, prerequisites first, then
nothing; `mk -n`; a comment changed, the program made again into the same
bytes, and what's made from it not (early cutoff); a target that's no
file; each mistake; and `hobc -o`.
Step 122 ([docs/122-bigger-disk.md](../docs/122-bigger-disk.md)): the
disk is 8 MiB. `fs.py` fills it with one file and deletes it, a change
of 65 blocks (the whole FAT and the root's), and reads, writes and
upgrades a disk of the 4 MiB layout; `crash.py` counts `cp k2 kernel`'s
change from where the copy landed.
Step 123 ([docs/123-mkfile.md](../docs/123-mkfile.md)): `rebuild.py`
checks that `disk/Mkfile` is what `tools/mkfile.py` writes, then runs
`mk` on a disk like `make newdisk`'s: the kernel, hobc (twice, compared)
and every program, each the same bytes as the Makefile's; then nothing to
do, and a comment in a part of the kernel makes only that part again.
Step 124 ([docs/124-make-and-restart.md](../docs/124-make-and-restart.md)):
then, on the screen and through the boot loader, the Editor changes
`kernel.s`'s banner; Make (F7) stops on an error put in `traps.hob`,
opened at its line; fixed, Make writes a new kernel; Start, Shut Down,
Restart boots it, and it prints the new banner.
Step 125 ([docs/125-dhcp.md](../docs/125-dhcp.md)): `net.py` runs `dhcp`
on a QEMU network of other addresses (192.168.76.x), and plays a DHCP
server on its own: the DISCOVER and REQUEST checked field by field, an
offer for someone else ignored, the ACK taken (ARP and DNS follow it), a
NAK, and no server at all.
Step 126 ([docs/126-tcp-loss.md](../docs/126-tcp-loss.md)): `net.py` puts
two hobby_os on a relay that loses 1 TCP frame in 10 (and answers their
`dhcp`), and 100,000 bytes from `serve` reach `get` whole; then it plays
serve's client: a SYN ACK and a FIN not acknowledged come again from the
timer, 3 duplicate ACKs bring the lost segment at once and alone, and
after a timeout (3 measured round trips) one segment comes again, not
the window.
Step 127
([docs/127-pages-from-outside.md](../docs/127-pages-from-outside.md)):
`net.py` adds `Outside`, a server that answers as servers on the
Internet do (HTTP/1.1, redirections, chunks, Content-Length with the
connection left open, lowercase headers), reached by a name from the
image's `/hosts`; `get` follows it, puts the chunks together, stops at
the length, says what it can't (https) and what went wrong (a loop, a
page cut short). `screen.py`'s Page Viewer shows a page in UTF-8 with
entities, accents taken off, and follows a relative link from a file on
the disk.
Step 128 ([docs/128-pictures.md](../docs/128-pictures.md)): `screen.py`
writes the same 4 coloured quarters as BMP of 24, 32 (top down), 8, 4, 1
and 16 bits, and Pictures shows each, its quarters' colours where they
belong; one in RLE, said unread; one of 1100 x 800, made to fit, then at
its real size, moved by an arrow; and Sketch's page, saved with S. The
Page Viewer shows a page's pictures, from the disk and from `serve`, one
in a link (followed), and a box with the alt text of one that isn't
there.
Step 129 ([docs/129-desktop-icons.md](../docs/129-desktop-icons.md)):
`screen.py` finds the desktop's icons in their column on the right, their
pictures twice the menus' size; a click lights an icon's name, a double
click starts the Terminal; Pictures, dragged elsewhere, stays there, in
`/desk.txt` and when desk starts again.
Step 130 ([docs/130-drag-and-drop.md](../docs/130-drag-and-drop.md)):
`screen.py` drags files out of Files: the pointer carries a page;
dropped on the Editor, the file opens, and on a changed text a second
Editor opens it; on the Editor's desktop icon, an Editor starts with it;
on a Terminal, its path is typed and runs; on Files in another folder,
it's copied there.
Step 131 ([docs/131-bigger-text.md](../docs/131-bigger-text.md)):
`screen.py` chooses Bigger text: the Editor's lines in the 15-pixel
font, 19 pixels apart, its status bar as before; Normal text, and the
open Editor changes at once; `/desk.txt` keeps it, and a new Editor is
bigger from the start.
Step 132 ([docs/132-about.md](../docs/132-about.md)): `screen.py`
opens About hobby_os: a row for each thing (processors, memory, disk,
programs, network, up for), the harts QEMU was given, the address
10.0.2.15, the memory and disk bars partly filled (system call 42), the
time up changing each second, and one process more with the Calculator.
Step 133 ([docs/133-free.md](../docs/133-free.md)): `programs/heap.hob`
gives memory back with std's `free` and takes it again: the same block,
zeroed; three blocks side by side joined into one a bigger block fits in;
`resize` smaller and bigger in place, then moved; 64 blocks taken and
given back three times without the heap growing; `heap_used()` back to
where it started after each part. `programs/heap_twice.hob` gives a block
back twice: `free` sees it and stops the program, with code 98. (`sort`
and `burn -m` counted on blocks one after the other: they no longer
do.)
Step 134 ([docs/134-giving-back.md](../docs/134-giving-back.md)):
`screen.py` opens a file of 3000 lines, about 180 KiB, in the Editor
(text.hob's bytes are on the heap: more than 64 KiB), finds its last
line, types at its end and saves it; `grep` finds the line. text.hob's
tests: a text of 280 KiB typed, a small one set in its place (most of the
room given back), then dropped: `heap_used()` as it was.
Step 135 ([docs/135-heap-shrinks.md](../docs/135-heap-shrinks.md)):
`programs/heap_shrink.hob` gives back 1 MiB, then 40 blocks in a mixed
order: `sbrk(0)` says the heap shrank to 64 KiB; taken again, the memory
is all zeros; `sbrk` below the heap's start is refused.
`programs/heap_gone.hob`: memory given back isn't the program's any more
(`write` from there: "bad memory address"). `programs/heap_fork.hob`: a
child gives back pages it shares with its parent, whose bytes stay.
`screen.py` opens a big file in the Editor, then a small one in its
place: `ps`, in a Terminal, says the Editor's memory went down.
Step 136 ([docs/136-memory-comes-back.md](../docs/136-memory-comes-back.md)):
`programs/heap_long.hob` does 4000 allocs, frees and resizes at random
(a fixed seed), each block with its own pattern, checked: none overlaps
another, resize keeps the bytes, new bytes are 0; at the end nothing is
used and the heap is small again. `screen.py` runs desk three times:
Pictures through big pictures then a small one (`ps`: its memory goes
down), the Editor with a big file then a small one, Files, the
Calculator; after each session, `mem` says as many pages are free.
Step 137 ([docs/137-longer-names.md](../docs/137-longer-names.md)):
`fs.py` takes a name of 47 characters and refuses one of 48, makes paths
of 127 characters from folders of 47, reads files and folders of long
names made by mkfs.py, writes one, and gets it back with `mkfs.py
--get`; a disk of the older format (names of 23 characters) is refused,
with a message at boot, then made again by mkfs.py with its files.
`crash.py` and `boot.py` find entries at their new offsets (64 bytes).
Step 138 ([docs/138-file-times.md](../docs/138-file-times.md)):
`shell.py` runs `ls -l`: a file from mkfs.py shows when its file here
was changed, what the test writes shows now (QEMU's clock is this
computer's: within 3 minutes), in a column; `mv` keeps the time.
`fs.py` reads the times on the disk with mkfs.py's `Disk`: the kernel's
`write`, now; an upgraded disk keeps them. Files shows a Changed column
(`screen.py`), and calendar.hob's tests check `format_minute`.
Step 139 ([docs/139-several-files.md](../docs/139-several-files.md)):
`screen.py`'s `test_several_files` chooses three rows with a click then
Shift and a click ("3 chosen, 14 bytes"), one less with Ctrl, copies
them, pastes them in a sub-folder ("Pasted 2 items", both chosen),
deletes them after Ctrl-A, and drags two rows to a Terminal: both paths
typed. `test_many` counts 13 regions of shared memory: desk's drag is
one.
Step 140 ([docs/140-trash.md](../docs/140-trash.md)): `screen.py`'s
`test_trash` checks the Trash's icon at the desktop's bottom, empty;
Delete in Files moves a file there with no dialog, and the icon fills;
a file dragged onto the icon leaves its folder; a double click opens
Files in /trash with both, and File, Empty Trash deletes them ("Emptied
the Trash: 2 deleted"), the icon empty again. `test_files` deletes with
Delete (to the Trash) and with Shift-Delete (for good, asked);
`test_several_files` with Shift-Delete.
Step 141 ([docs/141-sound-card.md](../docs/141-sound-card.md)):
`tests/sound.py` (see [the sound card](#the-sound-card)), and
`programs/float_math.hob` checks math.hob's new `sin` and `cos`.
Step 142 ([docs/142-tones.md](../docs/142-tones.md)): `sound.py` plays
tones on a second machine: `beep 440 1000` ends before its sound does,
`beep -w 523 200 0 100 784 200` waits; the file holds 1500 ms, each
note's pitch and loudness, the rest silent.
Step 143 ([docs/143-wav-player.md](../docs/143-wav-player.md)):
`sound.py` makes WAV files at 22050 and 48000 a second, in 8 and 16
bits, one and two channels; `play` says what each is, and each is
played at its pitch and loudness; `chime.wav`, the disk's, too; a text
file and a missing one are refused.
Step 144 ([docs/144-sounds.md](../docs/144-sounds.md)): `sound.py`
starts desk three times with a screen and a sound card: its tune up when
it starts, down when it leaves; Turn sounds off, kept in `/desk.txt`:
silence. Each tune's eight notes at their pitch. `screen.py`'s Settings
items are 22 pixels higher: the menu has one more.
Step 145 ([docs/145-right-click-menus.md](../docs/145-right-click-menus.md)):
`screen.py` right-clicks the desktop (Files from its menu), Files'
title (Minimize) and its taskbar button (Restore), a row in Files
(chosen; Delete from Files' own menu) and the Trash's icon (Empty
Trash: Files asks first).
Step 146 ([docs/146-keys.md](../docs/146-keys.md)): `screen.py`
presses Alt-Tab (the list, the Calculator chosen, in front when Alt is
let go), Alt-F4 (closed), the logo key, Down twice and Enter (About),
and F10, Right and Down to Select All in the Editor's Edit menu.
Step 147 ([docs/147-wallpaper.md](../docs/147-wallpaper.md)):
desk reads `wallpaper /a1.bmp` from `/desk.txt` (step 128's picture,
four quadrants): the desktop is red at its top left, white at its
bottom right; No picture, teal; Pictures' right-click menu, Set as
Wallpaper, red again and kept. Settings' items above No picture are 22 pixels higher.
Step 148 ([docs/148-task-manager.md](../docs/148-task-manager.md)):
`screen.py` starts `desk hang`: Processes has a row for `hang`; a click
in its window makes it spin, and its CPU is 50 to 100%; its row,
chosen, then End Process: "Ended hang", the row gone, and desk leaves
with no notice.
Step 149 ([docs/149-nice.md](../docs/149-nice.md)):
`programs/nice_turns.hob` checks nice's rules (inherited by a child,
kept between 0 and 9, refused for a process that isn't ours), then
spins twice as many children as harts, every other one at 9: those ran
less than a third as long as the others, but not never. `shell.py` runs
`nice 5 grep` and `nice -p` on a process that isn't ours.
Step 150 ([docs/150-top.md](../docs/150-top.md)): `shell.py` starts
`nice 4 spin &`, then `top`: spin's row first, NI 4, 90 to 100%; `s`,
the kernel's shell (PID 0) first; `q`, the prompt again.

Step 151 ([docs/151-processes-further.md](../docs/151-processes-further.md)):
`screen.py`'s `test_processes_further` gives hang the lowest priority
from Processes' right-click menu (its NI: 9), sorts by NI (hang first)
and back (the kernel's order), then ends the Terminal's whole tree: it
and its sh, "Ended terminal and 1 more". `test_task_manager`'s CPU
column moved.

Step 152 ([docs/152-cpu-graphs.md](../docs/152-cpu-graphs.md)):
`screen.py`'s `test_cpu_graphs` starts `desk hang`, makes hang spin, and
shows Processes' Graphs: a graph for each hart, its number on it; the
last bars add up to a hart's worth (hang moves between harts); List, the
table again; then hang is ended, or it would spin on.

Step 153 ([docs/153-breakpoints.md](../docs/153-breakpoints.md)):
`tests/programs/debug_break.hob` debugs a copy of itself with system
call 46: the copy starts stopped, runs to an `ebreak` written over
`target`'s first instruction, and there its pc, its a0 (42) and its
variable (7) are read; 100 written into the variable makes `target` give
142. A copy that stores at address 16 stops with its pc in `crasher`
before the kernel kills it (exit code 255). Someone else's program gets
-21, and `debug_wait` on one that ended says 0.

Step 154 ([docs/154-dbg.md](../docs/154-dbg.md)): `tests/shell.py`
compiles `tests/shell/sums.hob` with `hobc -g` and checks `sums.dbg`'s
notes (its file, `total`, a line, the local `sum`, the global `calls`);
then debugs it with `dbg`: a breakpoint on `total` and one on line 20,
`c` to the first, `p` of a parameter and a global, `n` line by line
through the loop (its line 10 once, then again as the loop comes back),
`p` of the local and the loop's `i`, `bt`, `up` to main and its string,
`o` out of `total`, `d 1`, `c` past the second call to line 20, and `c`
to the end, exit code 21.

Step 155 ([docs/155-prof.md](../docs/155-prof.md)): `tests/shell.py`
compiles `tests/shell/busy.hob` with `hobc -g` and runs `prof busy`:
busy's own output and exit code come through, with at least 20 samples;
`work` comes first, with at least 80% of the samples its own; `slow`'s
total is more than twice `quick`'s, `main`'s at least 95%; and the
busiest line is in `work`.

Step 156 ([docs/156-debug-in-the-editor.md](../docs/156-debug-in-the-
editor.md)): `test_editor_debug` in `tests/screen.py` types a short
program in the Editor and saves it; F9 puts a breakpoint on line 4 (its
line red); F5 builds it with `hobc -g` and stops there: the line lit
yellow, the panel under the text saying where, the locals (`n = 5`) and
its output so far; F6 goes to line 5 (`n = 10`, the yellow line lower),
F6 again shows what it printed; F5 runs it to the end: its exit code on
the status bar, the yellow line gone, the breakpoint's still there.

Step 157 ([docs/157-file-dialogs.md](../docs/157-file-dialogs.md)):
`screen.py`'s `test_file_dialogs` drives the dialog the Editor and
Pictures share: Save As into a folder reached by a double click, Up,
Open in the file's folder, a click and OK, a name that isn't there, and
Pictures' Ctrl-O. The Editor's other tests check its title and its "Look
in" line where they used to type a name in the Editor's own field.

Step 158 ([docs/158-print-screen.md](../docs/158-print-screen.md)):
`screen.py`'s `test_print_screen` presses Print Screen (QEMU's "sysrq")
and Alt-Print Screen with the Calculator in front, checks the two files'
sizes with the shell's `ls`, opens the second in Pictures, then removes
both (the disk has room for little more).

Step 159 ([docs/159-notifications.md](../docs/159-notifications.md)):
`screen.py`'s `test_notifications` runs `notify` in the Terminal: its
box at the bottom right, from whom, on two lines; a click puts it away;
four more, the fourth in the oldest's place; Print Screen's box with the
picture's name; after 5 seconds, none. `notify` is on the test disk.

Step 160 ([docs/160-clock.md](../docs/160-clock.md)): `screen.py`'s
`test_clock` reads the Clock's digits back from their segments and
compares them with the host's time, adds two alarms by keyboard and
removes one with its x, runs the timer to 0 and looks for its
notification, then checks `/alarms.txt`. The Clock is on the test disk
and in the Programs menu's list.

Step 161 ([docs/161-two-machines.md](../docs/161-two-machines.md)):
`tests/two.py` (new; `make test` runs it after `sound.py`) starts two
QEMUs whose cards send their frames to UDP sockets of the script's,
which passes each frame to the other: their addresses come from their
MACs (10.0.2.11, 10.0.2.12); `hostname` names each, a bad name is
refused; `machines` on each lists both; `ping` goes from one to the
other. Also: `screen.py`'s Processes test (step 151) clicks Processes'
taskbar button by its label, not its place: on one hart, hang's window
can open first and take the third button's place; and it finds the
Terminal's and sh's rows in the list instead of counting on rows 4 and
5.

Step 162 ([docs/162-files-between-machines.md](../docs/162-files-
between-machines.md)): `two.py` runs `fileserve &` on beta; alpha sends
hello.txt, and `cmp` on beta finds it in `/public`; alpha lists beta's
`/public` and fetches the file back under another name, the same bytes;
a file that isn't there, a path that goes up (`..`) and a machine that
isn't there are each said. `fs.py`'s full root is 512 entries now, and a
disk of steps 137 to 161 (a root of 256) is read, then upgraded by
mkfs.py; `crash.py`'s "write hello.txt bye" touches two FAT blocks now
(9 writes): the contents start at 210.

Step 163 ([docs/163-network-in-files.md](../docs/163-network-in-
files.md)): `two.py` gives alpha a screen and desk: Files, Up from `/`
to the Network, beta in it; beta's `/public` with what alpha sent it;
Delete refused there; Paste sends `cat`; a file opened from beta comes
into `/downloads` and the Editor. `cmp` then checks both copies.

Step 164 ([docs/164-shared-sketch.md](../docs/164-shared-sketch.md)):
`two.py` gives both machines screens: alpha runs `sketch -share`, beta
`sketch alpha`; beta's line shows on alpha's page and alpha's red one on
beta's; C on beta clears alpha's page too; Esc on both brings the shells
back.

Step 165 ([docs/165-a-bigger-disk.md](../docs/165-a-bigger-disk.md)):
`fs.py` fills the disk, then removes the file: a change of 255 blocks;
disks of steps 44-121, 137-161 and 162-164 are read and written with
their own journals, then made 32 MiB. `crash.py` cuts the power during a
change of 254 blocks, after the header's second block (nothing happened)
and after its first (the kernel, the kernel the boot loader found and
mkfs.py each finish it).

Step 166 ([docs/166-compressed-pictures.md](../docs/166-compressed-
pictures.md)): `run.py` runs `bmp.hob`'s own tests (`hobc -t`): small
pictures built in memory, with runs, ends of rows, pixels as they are, a
skip, RLE4's two colours in turn, runs past the edge, a file cut short,
and what it can't read. `screen.py`: a7.bmp, compressed (RLE8), shows
the same 4 quadrants as the others.

Step 167 ([docs/167-local-time.md](../docs/167-local-time.md)):
`calendar.hob`'s tests: `days_of`, zones read, both summer rules a
second before and at each change, the zone written. `shell.py`: `zone
+05:30`, then `date` and `ls -l` 5 hours 30 after UTC; `zone -05:00 us`;
what isn't a zone; `zone utc`. `screen.py`: the Clock at UTC+05:30, its
zone after the date, and the taskbar's clock.

Step 168 ([docs/168-every-key.md](../docs/168-every-key.md)):
screen.py's keys test types 42-1.5/+* on the keypad at the shell, 7 * 6
Enter in the Calculator, which the Calculator key opened, and Home opens
the Page Viewer.

Step 169
([docs/169-string-constants.md](../docs/169-string-constants.md)):
`programs/string_consts.hob` prints, passes and stores string constants,
one declared after its use, one copy of the bytes; `errors/`: a string
constant in a calculation, a `[]u8` constant, a number for its value.

Step 170 ([docs/170-return-call.md](../docs/170-return-call.md)):
`programs/return_call.hob` passes on two results, four (slices), nine
words (past a7, twice), a method's, a function value's, with `try` and
the error passed on, and a `defer`; `errors/`: too many results ("gives
3 results, not 2"), other types, a single value.

Step 171
([docs/171-reuse-std-names.md](../docs/171-reuse-std-names.md)):
`programs/reuse_std.hob` has its own `print` and `min`, and imports
`lib_std_names.hob`, which imports std alone: its `print` and `min` are
std's.

Step 172 ([docs/172-name-taken.md](../docs/172-name-taken.md)): the
seven errors that said "already used" or "already declared" say what has
the name and where now; `local_hides_function` and `same_struct` are
new.

Step 173
([docs/173-machines-by-name.md](../docs/173-machines-by-name.md)):
`two.py`: `ping beta`, `ping alpha` (itself), `ping gamma` (nobody);
`udp -l 5000` on beta and `udp beta 5000` from alpha; `nc beta 7778`
speaking fileserve's LIST by hand.

Step 174 ([docs/174-remote-shell.md](../docs/174-remote-shell.md)):
`two.py`: `on beta hostname` without a password here, then without one
on beta, then `beta`; `on beta ls /public`, and `| wc -l` counted on
alpha; a command beta hasn't; a wrong password, refused after a second;
`on gamma`, a machine that isn't there; the usage.

Step 175
([docs/175-folders-and-drops.md](../docs/175-folders-and-drops.md)):
`two.py`: `send pics beta`, two folders deep, then again (already
there); Files' New Folder in `//beta`; `note.txt` dragged from one Files
onto `beta` in another's Network.

Step 176 ([docs/176-three-machines.md](../docs/176-three-machines.md)):
`two.py` starts three machines: `machines` on alpha and on beta, sorted
by name; `ping gamma`; `on all hostname` with fileserve on beta and
gamma; beta and gamma in Files' Network; the machine that isn't there is
delta.

Step 177 ([docs/177-notification-history.md](../docs/177-notification-hi
story.md)): `screen.py`'s notifications test: after they're gone, the
badge says 6; a click on the clock opens the list, newest first; the
badge goes; Clear, Close.

Step 178 ([docs/178-calendar.md](../docs/178-calendar.md)):
`screen.py`'s calendar test: an event at this minute in `/events.txt`,
and desk's notification; this month, today framed with its dot; `>` and
`<`; the 1st picked, two events typed, sorted, one's x; `/events.txt`
sorted.

Step 179 ([docs/179-desktops.md](../docs/179-desktops.md)):
`screen.py`'s desktops test: the Clock on the first; Ctrl-Alt-Right, the
second, without it or its taskbar button; the Calendar there; back;
Ctrl-Alt-Shift-Right takes the Clock along; the pager's 4; Alt-Tab to a
window on the second.

Step 180 ([docs/180-themes.md](../docs/180-themes.md)): test_themes
opens the Clock and goes through the four themes from Settings: the
front window's title takes each theme's colour and the start button's
mark turns gold with Forest; the theme is kept in /desk.txt and read
again when desk starts, and Classic, the one desk starts with, isn't
written down.

Step 181 ([docs/181-history.md](../docs/181-history.md)): tests/shell.py
types into sh at the console: Up, Up brings back an earlier line; Left
and a letter types in the middle; Home, Delete, End; Up then Down comes
back to the line being typed; Backspace in the middle; history lists the
lines kept, numbered, without the empty one. tests/screen.py presses Up,
Up and Enter in a Terminal window.

Step 182 ([docs/182-tab-completion.md](../docs/182-tab-completion.md)):
tests/shell.py completes a program (hel: hello, not hello.txt), a file,
a folder and what's in it, and several names: what they have in common,
then, with Tab again, their list, the prompt and the line again.
tests/screen.py completes ech in a Terminal window.

Step 183 ([docs/183-wildcards.md](../docs/183-wildcards.md)):
tests/shell.py matches *, ? and * on both sides in a folder, in order;
in quotes and with no match, the word stays as it is; cat with a
pattern; a pattern in the current folder; 239 characters of arguments,
more than the old 127; rm with a pattern.

Step 184 ([docs/184-variables.md](../docs/184-variables.md)):
tests/shell.py runs sh's variables (set, $name, ${name}, unset, set),
`$?` after a failure and after echo, `&&` and `||` both ways, `;`, a
variable used in a chain of cd and mkdir, the error for a dangling `&&`,
the operators kept as text inside quotes, and a line of several commands
given to `sh -c`.

Step 185 ([docs/185-map.md](../docs/185-map.md)):
tests/programs/std_map.hob counts words, adds and removes a thousand
integer keys through two growths, puts a removed key back into the slot
it left, marked gone, and frees a map to nothing.

Step 186 ([docs/186-format.md](../docs/186-format.md)):
tests/programs/std_format.hob fills holes with numbers, texts and
characters; pads them left and right, with spaces and zeros, a negative
number's zeros after its sign; writes hexadecimal; keeps doubled braces
as braces; and says done: no for a value too many, a hole left empty and
a hole it can't read, and cut: yes when the Builder is too small.

Step 187 ([docs/187-list.md](../docs/187-list.md)):
tests/programs/std_list.hob watches a List's room double as it grows,
pops, inserts and removes at both ends and in the middle, sorts its
items through `all()`, pushes 100000 numbers, frees them all back, and
keeps texts and structures in Lists too.

Step 188 ([docs/188-enum-names.md](../docs/188-enum-names.md)):
tests/programs/std_enum.hob writes each colour's name, a constant's
name, nothing for a number outside the enumeration, all the values of an
enumeration with gaps in its numbers, and finds values by their names,
or not; tests/errors/name_of_number.hob and values_of_struct.hob are
refused, with what was given in the place of an enumeration.

Step 189 ([docs/189-symbolic-links.md](../docs/189-symbolic-links.md)):
tests/shell.py makes links with ln -s, to a file and to a folder,
relative and absolute; reads, writes and cd's through them; shows where
they point with ls; refuses a name that's taken; keeps a link to
nothing; refuses two links that point to each other instead of following
them forever; moves one with mv; deletes the links and not their targets
with rm; and refuses ln without -s.

Step 190 ([docs/190-find.md](../docs/190-find.md)): tests/shell.py runs
find over a small tree with a link in it: everything, `-name` with a
pattern, `-type d`, `-type l` (the link is listed, not followed), two
folders with both options, a folder that is not there, and a usage line
for an unknown option.

Step 191 ([docs/191-df-and-du.md](../docs/191-df-and-du.md)):
tests/shell.py checks df's columns, that `df -b` shows 8 more blocks
used after writing a file of 3893 bytes and as many free again after
removing it, then du over a small tree: each folder after the folders in
it, in blocks with `-b`, totals only with `-s`, and a folder that is not
there.

Step 192
([docs/192-search-in-files.md](../docs/192-search-in-files.md)):
tests/screen.py (`test_files_search`) makes a small tree, then in Files:
Ctrl-F shows what is typed on the status bar; Enter finds a file two
folders down by its path and chooses it; Enter opens it in the Editor;
Esc goes back; a folder found is gone into; a wildcard in capitals, from
the menu, finds files in that folder and below; and a name nowhere is
said.

Step 193
([docs/193-shapes-and-fill.md](../docs/193-shapes-and-fill.md)):
tests/screen.py checks the new help on sketch's bar pixel for pixel,
then B named on the bar, a box from where the button went down to where
it was let go with nothing left where the drag passed, a fill inside the
box and not outside, an oval in the box a drag made, a line, and a box
shown while the button is held that Esc takes away.

Step 194 ([docs/194-drift.md](../docs/194-drift.md)): tests/screen.py
(`test_drift`) opens Drift from the Programs menu: the first level with
the gold stone and the ring; Right slides the stone to the wall; U
undoes the tilt; the shortest tilts put it on the ring, solved in par; N
goes to the next level; Esc ends it and its window goes. `open_program`
now moves the pointer to the bottom of the screen after its click: each
item added to the Programs menu moves the others up, and the pointer
left there had come to cover the Editor's status bar.

Step 195 ([docs/195-tunes.md](../docs/195-tunes.md)): tests/screen.py
(`test_tunes`) opens Tunes from the Programs menu: its bar; three notes
clicked in, in their colours; one typed with the arrows and Space; a
note clicked again, taken out; + makes it faster; P plays and P again
stops; S saves, and `cat` shows the file: the tempo, then a word a step.

Step 196 ([docs/196-screensaver.md](../docs/196-screensaver.md)):
tests/screen.py (`test_screensaver`) starts it from the Programs menu:
the whole screen, taskbar included, its dark sky; dots drawn and moving
between two screenshots; a move of the mouse brings the desktop back,
and so does a key.

Step 197 ([docs/197-scripts.md](../docs/197-scripts.md)): tests/shell.py
writes greet.sh with echo, then runs it with sh and by its name: its
arguments, how many, all of them and its own name; a comment; `$?`
inside it, without a notice; in a pipe; `#` inside a word; `exit 3` as
the script's code; a mistake with the script's name and line; and a
script that is not there.

Step 198 ([docs/198-if.md](../docs/198-if.md)): tests/shell.py writes a
script with `if`, `elif`, `else` and an `if` inside, and runs each
branch; `test` on numbers, a word that is not one, a folder and a file
with `[ ]`, `!`, `-z` and `-n` of an empty variable, `=` and `!=`, and
`[` without its `]`; an `if` typed, its lines asked for up to its `end`;
`end` alone, and an `if` without its `end`.

Step 199 ([docs/199-loops.md](../docs/199-loops.md)): `tests/shell.py`
runs a script with a while loop counting with $(( )), and a for loop
with continue and break; arithmetic's order, parentheses, variables and
its mistakes; true and false; a for typed at the prompt; a name that
isn't one; Ctrl-C at the > prompt, which drops the block, and in a loop
running a program, which stops both.

Step 200 ([docs/200-jobs.md](../docs/200-jobs.md)): `tests/shell.py`
starts two jobs and lists them, waits for one, brings the other to the
foreground and stops it with Ctrl-C, then checks sh has the keyboard
again; a job that ended shows as done once, then not at all; fg and wait
without such a job; Ctrl-C while sh waits stops the waiting, not the
job.

Step 201 ([docs/201-diff.md](../docs/201-diff.md)): `tests/shell.py`
compares two lists of words: two hunks with their context; the same file
(0, nothing said); `-q`; a file that isn't there (2); one line against
many, and an empty file; compare.hob's own tests (`hobc -t`) check small
cases, among them a longest common subsequence.

Step 202 ([docs/202-patch.md](../docs/202-patch.md)): `tests/shell.py`
makes a diff and applies it, then again (made already), then backwards
with -R; to a file with two lines more at the top (found further on); to
a file it doesn't fit (nothing written); to the file the diff names; a
diff that isn't there, and a file that isn't a diff.

Step 203 ([docs/203-replace.md](../docs/203-replace.md)):
`tests/screen.py` replaces in the Editor: Ctrl-H's dialog, its two
fields and Tab; Enter finds, then replaces and finds the next; All
replaces the rest and closes the dialog; one Ctrl-Z undoes All, another
the one replaced before; All with an empty replacement removes them.
text.hob's tests (`hobc -t`) check replace_all, its Undo, and a
replacement longer, shorter, or holding what it replaces.

Step 204 ([docs/204-changed-lines.md](../docs/204-changed-lines.md)):
`tests/screen.py` opens numbers.txt in the Editor: no marks; a line
changed, blue in the margin; one added, green; one removed, a red wedge
between the two lines around it; all undone, no marks left.

Step 205 ([docs/205-users.md](../docs/205-users.md)): `tests/shell.py`
is root at first (no /users); adduser ada asks her password twice, not
shown, and /users gets root's line and hers, with the hash Python works
out the same way; her home; two passwords that differ, a name taken, a
bad name; su ada, whoami, her programs hers, adduser and su root
refused; exit, root again. users.hob's tests (`hobc -t`) check finding
users, the hash, password_works and names.

Step 206 ([docs/206-owners.md](../docs/206-owners.md)):
`tests/shell.py`: root's file is root's; as ada, her file and folder are
hers, and she can't chown root's; adduser gave her her home; chown ada,
then a number not in /users, kept through mv and through root writing
the file again; a user who isn't there and the root folder refused.

Step 207 ([docs/207-permissions.md](../docs/207-permissions.md)):
`tests/shell.py`: bob's and ada's homes others can't change; ada makes
her diary unreadable and a file read-only; as bob, the diary refused,
the other read, but neither removed, moved, nor a folder made in her
home, nor chmod on hers; his own home his; root reads anything and
chmods anyone's; chmod's usage.

Step 208 ([docs/208-logins.md](../docs/208-logins.md)): `tests/net.py`:
adduser ada at the console; over TCP, a name asked first; a wrong
password refused without saying which was wrong; the right one gives her
shell, in her home: whoami, pwd, her files, what's open to all read, the
root folder not changed; root with the machine's password may anything,
and with /users gone, the password only again.

Step 209 ([docs/209-closures.md](../docs/209-closures.md)):
`tests/programs/closures.hob`: adders, a counter sharing a pointer, a
closure of a closure, a sort with a literal, a slice and an f64
captured, a named function as a value equal to itself;
`tests/errors/closure_struct.hob`: a structure around a literal can't be
captured.

Step 210 ([docs/210-interfaces.md](../docs/210-interfaces.md)):
`tests/programs/interfaces.hob`: a square and a rectangle described
through a Shape, in an array, their areas summed; a method that changes
the object (the same square); a Shape returned; a null Shape; a counter
with state, through another interface;
`tests/errors/interface_missing.hob`, `interface_mismatch.hob` and
`interface_no_method.hob`: a method that isn't there, one that doesn't
fit (shown as the interface writes it), and a call to one the interface
doesn't have.

Step 211 ([docs/211-iterators.md](../docs/211-iterators.md)):
`tests/programs/iterators.hob`: a countdown structure, a closure that
counts, an interface, break and continue, lines and words of a text;
`tests/errors/iterator_bad.hob`: a next that doesn't give (T, bool);
`tests/programs/field_like_file.hob`: a field named std, in a program
that imports std.

Step 212 ([docs/212-sort.md](../docs/212-sort.md)): `tests/shell.py`'s
sort tests, unchanged, pass on the new sort;
`tests/programs/iterator_alone.hob`: an iterator with no interface in
the program, its next called only by the for.

`disk/order.hob`'s tests (step 80, [docs/80-sort.md](../docs/80-sort.md))
run as `words`' do, expected in `programs/disk_order.expect`: its generic
merge sort on numbers, strings and structures (stable), nothing and one
thing, and `is_sorted`; `words`' own tests now go through it too.

## When a test fails

```
FAIL fib
     --- expected
     +++ got
     @@ -1,3 +1,3 @@
      0 1 1 2 3 5 8 13 21 34 55 89 144 233 377
     -3177
     +3178
      [exited with code 7]
```

The lines starting with `-` are the ones expected, those with `+` are
what the test printed instead. A test that doesn't come back to the prompt
in 30 seconds (an infinite loop, or the OS crashed) fails with "no
answer", and the tests after it run on a fresh QEMU.

To run only some tests:

```bash
make test TESTS="ptrs mixed_types"
```

To see every test's output, run the script yourself with `-v`:

```bash
python3 tests/run.py -v ptrs
```

## Adding a test

1. Write `programs/NAME.hob` or `errors/NAME.hob`. NAME has 19 characters
   at most: HobbyFS names have 23, `.hob` included. A test whose first
   line is `// args: one two` is run as `NAME one two` (for `main(args)`);
   one whose first line is `// hobc -k` is compiled as a part of the
   kernel (above).
   A file named `lib_NAME.hob` isn't a test: it's put on every disk, for
   tests to `import "lib_NAME";`.
2. Run `make test`. With no `NAME.expect` yet, the runner saves the test's
   output there, shows it, and says "NEW".
3. **Read it.** Is it really the right output? If it is, commit it: from
   now on, the test must print exactly that. If it isn't, you found a bug:
   fix it, delete the `.expect`, and go back to step 2.

When a change in the compiler is meant to change an output (a better error
message, say), delete those `.expect` files, run `make test` again, and
check the new ones the same way.

## Random programs

```bash
make fuzz
make fuzz FUZZ="--count 500 --seed 7"
```

The tests check what someone thought of. [`fuzz.py`](fuzz.py) makes
programs nobody wrote: random expressions nested up to 7 deep, with calls,
indexes, fields, `&&` and `||` (in values and in conditions), `op=`, `if`,
loops with `break` and `continue`, local variables of every integer type,
and constants at the edges of what fits in an instruction. It compiles each one twice, with
`build/user/hobc` and with `seed/hobc`, runs both, and compares what they
print:

```
100 random programs (--seed 482113), with build/user/hobc and seed/hobc...
100/100 the same (100 compiled and ran)
```

Nobody has to know what the programs should print: if the two compilers
disagree, one of them is wrong. A program that differs is saved in
`build/fuzz/`, with what each version printed. The same `--seed` makes the
same programs again, so a failure can be reproduced.

It's only useful while `seed/hobc` has an *older* code generator, which is
the case between a step that changes the code generator and the next
`make seed`. After that, compare with an older compiler:

```bash
git show 2edd8a4:seed/hobc > build/old_hobc
python3 tests/fuzz.py --ref build/old_hobc
```

## The assembler

[`asm.py`](asm.py) tests asm, the assembler of step 24
([docs/24-assembler.md](../docs/24-assembler.md)). Two kinds of tests:

| Where | What it checks |
|-------|----------------|
| `asm/NAME.s`, `user/evil.s`, `user/fregs.s` and `user/edit.s` (each with `user/lib.s`), the kernel (`asm @kernel.args`), the boot loader (`asm @boot.args`), and random programs (two of each kind) | asm, in hobby_os, must write the same program, byte for byte, as GNU's assembler, linker and objcopy on your computer (with `-mno-relax`: no relaxation). Each one twice: without compressed instructions (`-march=rv64imafd_zicsr_zifencei`: since step 72, asm knows `fld` and `fsd`), and with them, as `NAME_c` (`asm -march=rv64imac`; see [docs/27-compressed.md](../docs/27-compressed.md)). The kernel and the loader once, as their `.args` file says |
| `asm/errors/NAME.s` | A file with one mistake: asm's message must be `NAME.expect`, as for the compiler's error tests |

`asm/insts.s` has every instruction asm knows, the atomic ones of step 47
too (`amoswap.d.aq`, `lr.d`, `sc.d`...,
[docs/47-harts.md](../docs/47-harts.md)).

A test made of several files names the others in its first lines, `# with:
other.s`; those aren't tests by themselves. A test laid out by another
linker script than `user/user.ld` names it the same way, `# script: x.ld`.
The `.inc` and `.ld` files of the test's folder go on the disks, for
`.include` and `-T`. A failure shows where the
bytes first differ, with the instruction asm wrote and the one GNU wrote:

```
FAIL li
     420 bytes, like GNU's; first difference at 0x40000000: asm 0000051b, GNU 00000513
```

These tests need GNU's tools for RISC-V (`binutils-riscv64-unknown-elf`),
which hobby_os itself doesn't need any more. Without them, only the error
tests run.

To run only some tests, or more random programs:

```bash
python3 tests/asm.py li li_c evil
```

```bash
python3 tests/asm.py --random 40
```

## The boot loader

[`boot.py`](boot.py) tests the boot loader of step 28
([docs/28-boot-loader.md](../docs/28-boot-loader.md)): QEMU starts it
instead of the kernel, and it must load the file `kernel` from the disk and
run it. On a disk with the kernel's sources, their banner changed, the test
types `hobc -k dtb.hob`, `asm @kernel.args` then `reboot`: the new banner
must show, and the RAM that dtb.hob found. Then the same with a bug in
dtb.hob, which reads past the device tree's header: the new kernel must
stop with Hob's panic and the line of dtb.hob (step 30). Then
disks the loader can't boot from: none, one that isn't HobbyFS, one without
a kernel, with an empty kernel, with a kernel whose chain of blocks is too
short. The loader must say so.

```bash
python3 tests/boot.py
```

## Folders

[`fs.py`](fs.py) tests the folders of step 29
([docs/29-folders.md](../docs/29-folders.md)). It types commands into the
shell and checks what they print: `mkdir`, `cd` and the prompt, `ls`, `rm`,
paths with `.`, `..` and `//`, a folder that grows past one block, hobc and
asm working in a folder, a program using paths; and the errors: names and
paths too long, a full root, a full disk, a folder used as a file and the
other way round. Then it checks that `tools/mkfs.py` and the kernel agree
on folders, both ways. And (step 44, [docs/44-folders.md](../docs/44-folders.md))
that the kernel reads a disk of the old layout (2 MiB, a root of 128
entries), and that `mkfs.py` turns it into a new one, keeping its files
and folders.
Step 74 ([docs/74-programs-on-demand.md](../docs/74-programs-on-demand.md)):
`spin` runs in the background while `cp` replaces its file: `check` counts
its old blocks as kept for a running program, not lost, and they're freed
when it's killed.

```bash
python3 tests/fs.py
```

## The block cache

[`cache.py`](cache.py) tests the block cache of step 50
([docs/50-block-cache.md](../docs/50-block-cache.md)), on a disk with three
files of 640 KiB (two the same, one with a byte changed). It checks the
`cache` command's lines; that a file read twice goes to the disk once;
that a file written twice reads back the second text, in hobby_os and in
`disk.img` read with `mkfs.py --get` afterwards (writes go through to the
disk); and that `cmp` of the big files, 1.25 MiB, more than the cache
holds, still finds them the same, and the changed byte where it is, with
the cache full, twice.

```bash
python3 tests/cache.py
```

## The disk that sleeps

[`sleeps.py`](sleeps.py) tests step 51
([docs/51-disk-sleeps.md](../docs/51-disk-sleeps.md)): a process waiting
for the disk sleeps, and the file system has a lock of its own. On one
hart, a program reading the disk leaves the hart idle while the disk works
(`bench`'s busy column under 70%; until step 50, 99%), and with `burn`
computing beside it, `cmp` takes less than 3 times as long as alone (a
woken process runs at once, not at the next tick). On four harts, three
`cp` and a `cmp` use the disk at once, and the copies are right, in
hobby_os and in `disk.img`; a `cp` killed in the middle gives the lock
back; `cat big1 | wc` doesn't stop for good. Every other test checks the
lock too: a disk read or write without it stops the kernel.

```bash
python3 tests/sleeps.py
```

## Power cuts

[`crash.py`](crash.py) tests steps 53 to 55
([docs/53-pulling-the-plug.md](../docs/53-pulling-the-plug.md)): the
shell's `powercut n` lets n more writes reach the disk, then stops the
machine, and `check` says what that broke. It counts the writes of four
changes to the file system (`write` a new file, `mkdir`, `rm`, `write`
over a file), then cuts the power after each of them in turn: 168 cuts, 3
machines at a time, each followed by a boot, `check` and `ls`. Each one
must leave what the order of the writes predicts, damage included: an
entry pointing to blocks the FAT says are free (a cut after write 2 of
`write` and `mkdir`), lost blocks (after write 1 of `rm`), no file at all
(in the middle of replacing one). Then the damage spreading to the next
file written, and `check` on disks broken on purpose, one way at a time.

Since step 54 ([docs/54-journal.md](../docs/54-journal.md)) the file
system has a journal, and the same cuts (276 of them now: the journal
doubles the writes) must break nothing: before the journal's header is
written, the old file system; from then on, the new one, finished from
the journal at the next boot, which says so. Then `tools/mkfs.py`
finishing a change itself, the boot loader reading the root folder and
the FAT through the journal (`cp k2 kernel`, cut right after the header
of its last change), and a disk without a journal (the old layout)
written directly.

Since step 55 ([docs/55-journal-cost.md](../docs/55-journal-cost.md))
only the FAT's blocks that changed are written: the cuts are 28 now (7
writes for a new file). And many changes (a folder that grows, files
written through `>` and `>>`, deleted ones), then a boot: if a change to
the FAT in memory weren't marked, the disk's would be out of date, and
`check` would say so. About 10 seconds.

```bash
python3 tests/crash.py
```

## The screen and the keyboard

[`screen.py`](screen.py) tests the screen of step 31
([docs/31-screen.md](../docs/31-screen.md)). It boots hobby_os with a GPU
and reads the screen back as text: `tools/machine.py` takes a screenshot
through QEMU's control socket (QMP), and compares each character's cell
with the characters of `src/font.s`. It checks that the screen shows what
the serial port shows (the boot messages, printed before the screen was set
up, then the shell), every character of the font, scrolling, `clear`, the
escape sequences a program sends (moving the cursor, clearing a line,
reverse video), and a kernel without a GPU.

Then the keyboard of step 32 ([docs/32-keyboard.md](../docs/32-keyboard.md)):
QEMU's control socket presses keys too, and `type_text` types text with
them (Shift for capitals and symbols). It checks a command typed with
every symbol, Backspace, Caps Lock, Ctrl-C, and the editor (the arrows,
Home and End, the whole screen for its size, Ctrl-S, Ctrl-Q), and a kernel
without a keyboard.

Then a program that draws, `sketch` (step 33,
[docs/33-graphics.md](../docs/33-graphics.md)): it checks pixels, that a
key held down keeps the pen moving, that Esc, Ctrl-C and `kill` give the
shell its text back, and that only one program at a time has the screen.
`tests/programs/no_screen.hob` checks the same system calls without a
screen.

And the game, `rally` (step 34, [docs/34-rally.md](../docs/34-rally.md)):
its title, the paddles (found by going down their column until their
colour starts), a whole game between two players to one point, its result
on the serial port, the computer moving its paddle, and the arrows with
one player.

```bash
python3 tests/screen.py
```

## Open files

[`files.py`](files.py) tests file descriptors (step 35,
[docs/35-file-descriptors.md](../docs/35-file-descriptors.md)). It compiles
the programs of [`files/`](files/) inside hobby_os, then types into the
shell: reading the console as descriptor 0 (a line at a time, a line
longer than the program's buffer, Backspace, Ctrl-D), and a file a program
leaves open, which must be written when it ends.
[`programs/files.hob`](programs/files.hob), which `run.py` runs, checks
`open`, `read`, `write` and `close` themselves, and their errors.

```bash
python3 tests/files.py
```

## The shell's command line

[`shell.py`](shell.py) tests what the shell does with a line (steps 36
to 38, [docs/36-redirection.md](../docs/36-redirection.md),
[docs/37-pipes.md](../docs/37-pipes.md),
[docs/38-tools.md](../docs/38-tools.md)). It compiles the programs of
[`shell/`](shell/) inside hobby_os, then types lines with `<`, `>` and
`>>`, for the shell's own commands (`ls`, `echo`, `help`) and for
programs (`wc`, `hello`), in the foreground and in the background, and
checks what they print and the files they write. Then quotes, and every
mistake, with its message. Then pipes: of 2 to 4 commands, more than a
pipe holds (`count 10000 | wc`), a reader that ends first (the writer is
stopped), in the background, Ctrl-C (it stops them all) and Ctrl-D.
Then the tools, `cat`, `grep`, `head`, `sort` and `tee`, on files, on
their input, and in pipes of up to 4 of them; `sort -n`, `-n -r` (the
same numbers keep their order) and `-c` (step 80). Then `time` (step 43,
[docs/43-spawn.md](../docs/43-spawn.md)), a program that starts another:
its line apart from the command's output, the exit code passed on, and
Ctrl-C stopping both. (`tests/programs/spawning.hob` tests the system
calls themselves, `spawn` and `wait`, and their errors.) Then the programs
of step 44 ([docs/44-folders.md](../docs/44-folders.md)), `ls`, `mkdir`,
`rm`, `echo` and `pwd`: folders made, listed sorted, used after `cd`,
removed, and their errors. (`tests/programs/folders.hob` tests their
system calls, and `pipe`.) Then `sh`, the shell in Hob (step 45,
[docs/45-sh.md](../docs/45-sh.md)), started from the kernel's shell:
pipes, files, quotes and mistakes, `cd` and its prompt, Ctrl-C during a
program, a pipe and at the prompt, a program in the background with `ps`
and `kill`, `sh` in `sh`, `exit` and Ctrl-D. (`tests/programs/jobs.hob`
tests the system calls of job control.)

```bash
python3 tests/shell.py
```

## The network

[`net.py`](net.py) tests the network (steps 39 to 42,
[docs/39-network-card.md](../docs/39-network-card.md),
[docs/40-ping.md](../docs/40-ping.md), [docs/41-udp.md](../docs/41-udp.md),
[docs/42-tcp.md](../docs/42-tcp.md)),
on two networks. On QEMU's user-mode network, the one `make run` gives, it
asks for the router's and the DNS server's MAC addresses, and pings them.
Then the programs `host` and `udp`, with servers the test runs on this
computer, which hobby_os reaches through QEMU's router, 10.0.2.2: a DNS
server (two addresses, another name, an unknown name, a question it
ignores the first time), an echo server; and `udp -l 7`, reached through a
port QEMU forwards. `get` fetches pages from a web server on this computer,
and `serve`, through a forwarded port, serves its disk to Python's
`urllib`. And `remote` (step 46, [docs/46-remote.md](../docs/46-remote.md)):
the test logs in through a forwarded port, as `nc` would: wrong passwords,
then `sh` over the connection, with its errors, `ps`, a second login at
the same time, and a connection closed while a program prints. `nc`
(step 79, [docs/79-nc.md](../docs/79-nc.md)) talks to two TCP servers of
the test's, one that greets and closes and one that answers in capitals
(typed, and from a file: its end isn't the connection's), and `nc -l
7000` takes a connection from the test, both ways, then Ctrl-C closes
it. Then on a
network it makes
itself: QEMU's `-netdev dgram` sends each frame of the card to a UDP
socket of the test's, and gives the card what the test sends there. A
thread plays the other computers: it asks hobby_os who has 10.0.2.15,
answers its questions and its pings (through a router too), pings it
with good and damaged packets, sends good and damaged UDP datagrams to
`udp -l`, answers `udp`'s, and checks every frame byte by byte. It plays
TCP's other end for `get` and for `serve`, a segment at a time: a lost SYN,
lost and out-of-order data, small windows, RST.

```bash
python3 tests/net.py
```

## The harts

[`harts.py`](harts.py) tests the other processor cores (steps 47 to 49
and 52,
[docs/47-harts.md](../docs/47-harts.md),
[docs/48-big-lock.md](../docs/48-big-lock.md)). It boots hobby_os with 1,
2, 4 and 8 harts (QEMU's `-smp`), then 4 through the boot loader, and
checks the boot message (how many harts), `harts` (one line per hart, the
shell on one of them, the others idle), and `race`: plain additions may
get lost (with one hart, never), with the spinlock and with `amoadd.d`
none is. Then `evil 5`, which writes nonsense into `tp`: the program gets
its value back, and the kernel keeps its own. Then programs on every hart
at once: with spins started (3 at most), `ps` shows each on its own hart,
`race` only gets the harts left, a program still runs, and `kill` stops
them. Then a program, a pipe and the disk. Last, it boots 8 harts until
the firmware starts the kernel on another hart than 0, and reads the disk
from there: the PLIC must send the disk's interrupts to that hart.

Step 49 ([docs/49-measured.md](../docs/49-measured.md)): on 3 harts,
`bench` runs 1, 2 and 3 copies of `burn` at once. Copies that compute go
faster together (a speed-up of 1.8 at least with 3), with hardly any wait
for the kernel lock; copies that make system calls wait for it (15% of the
harts' time at least) and go slower than those that compute. Timings vary
on a busy computer: a measure that misses gets a second try. (QEMU needs a
core of your computer per hart, and one for itself: 3 harts are measured
steadily on 4 cores.) `tests/programs/hart_times.hob`, which `run.py`
runs, checks the system call `harts` on any board: one entry per hart,
times that make sense, 100 ms of work making the harts 100 ms busier.

Step 52 ([docs/52-without-the-lock.md](../docs/52-without-the-lock.md)):
`uptime` and `sbrk` run without the kernel lock. `bench burn -l`
(`processes`) still waits for it, 15% of the time at least; `bench burn -k`
(`uptime`) 5% at most, `bench burn -m` (`sbrk`) 10% at most. And on each
board, `bench burn -m 1000`: up to 6 copies take pages at once, and each
gets its own, empty (the page allocator's lock; without it, the list
breaks at once).

Since step 74, `race` is tried up to three times with the spins running:
a spin may be asleep for a moment, reading a page of its file from the
disk, and its hart idle then.

Step 72 ([docs/72-floats.md](../docs/72-floats.md)): on each board, `bench
fregs`: up to 6 copies of `user/fregs.s` at once fill their floating-point
registers, sleep 100 times, and find them as they left them (without the
kernel's `fregs_save` and `fregs_load`, they don't).

```bash
python3 tests/harts.py
```

## The sound card

[`sound.py`](sound.py) tests the sound card (step 141,
[docs/141-sound-card.md](../docs/141-sound-card.md)). QEMU's card plays
into a WAV file (`-audiodev wav`): what the speakers would have heard.
Without a card, the boot says so, and `wave` says "no sound card". With
one, `wave 440 500`, `wave 880 300` and `wave 262 300` play; `wave` waits
until its sound is played. The file holds 1100 ms of sound (QEMU writes
no silence between them); in each one's part, the pitch is within 2% (how
often the wave crosses zero, going up), and the loudest sample about 8192.
Then tones (step 142): `beep 440 1000` doesn't wait, `beep -w` does, and
the notes are all there, the rest between them silent. And WAV files
(step 143): `play` reads them at other rates, sizes and channels, and the
card plays each at its pitch and loudness. And desk's tunes (step 144),
on a machine with a screen too.

```bash
python3 tests/sound.py
```
