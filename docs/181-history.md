# Step 181: history, and the line edited

Until now, `sh` read a line at a time. Someone else edited it as it was
typed:

- at the console, the kernel's line editor did it (`file_line_key` in
  `src/file.hob`): it showed each key, and Backspace took the last one
  back;
- in a Terminal window, the Terminal did it (`typed` in
  `user/terminal.hob`).

Neither one knew about the lines typed before. Neither could move the
cursor, so a mistake at the start of a long line cost the whole line.

Now sh edits its own line, key by key:

| key | what it does |
|---|---|
| Up, Down | the lines typed before (32 are kept), and back to the one being typed |
| Left, Right | the cursor, in the line |
| Home, End (Ctrl-A, Ctrl-E) | to the start, to the end |
| Backspace, Delete | the character before the cursor, or under it |
| a character | goes in where the cursor is |
| Enter | the line is run |
| Ctrl-C | the line is dropped: `^C` and a new prompt |
| Ctrl-D | on an empty line: the end, as before |

`history` lists the lines kept, numbered from the first one typed:

```
sh> history
    1  ls
    2  cat hello.txt | wc
    3  history
```

## Keys, not lines

To edit the line, sh needs each key as it's typed, the same way `edit`
does (step 112):

- **At the console**, `getc` gives them already. The keys go through the
  same buffer as before (`input_buf`, `console.s`). Only who reads them
  changed: `getc` takes them one by one, where `read` took a line from
  the kernel's line editor.
- **In a Terminal window**, sh asks for keys at its prompt: `ESC [ ? 60
  h`. That's the same request `edit` makes. Before it runs a command, sh
  says `ESC [ ? 60 l`, because its programs read lines: `cat` must still
  get a line, edited by the Terminal.

Elsewhere (from a file, from a pipe, from the network with `remote`, and
with `sh -c`), nobody types. sh reads lines as it always did. To know
the difference, sh asks two questions:

```
terminal = is_terminal(STDOUT);
typing = terminal || is_console(STDIN);
```

`is_console` is new in std. It's system call 40 again, `terminal(fd)`
(step 111), which now answers 2 for the console:

```
if f.kind == KIND_CONSOLE && mark == 0 {
    return 2;
}
```

`is_terminal` checks for 1, so it's unchanged.

## Showing the line

Nobody else shows what's typed now: sh writes it. There are two cases:

- **A key at the end of the line**, the common case: the character, and
  nothing else. Backspace at the end is `\x08 \x08`, as the kernel wrote
  it. Typing a command looks exactly the same as before, on the screen
  and on the serial line, so the tests that read what was typed still
  pass.
- **A change in the middle**: the line from the change to its end, then
  `ESC [ K` to clear what's left of the old line, then `ESC [ n D` to
  move the cursor back, n columns to the left:

```
// show_from: write the line again from buf[from] (the cursor is there),
// clear what's left of the old one, and put the cursor at `at`.
fn show_from(buf: []const u8, from: i64, n: i64, at: i64) {
    print(buf[from..n]);
    print("\x1b[K");
    left(n - at);
}
```

Up and Down use it too. The cursor goes to the line's start, the kept
line is written there, and `ESC [ K` clears whatever was longer.

The console's screen (`src/screen.hob`) and the Terminal both knew `K`
and `D` already: `edit` uses them.

### Inserting

One trap: a character typed in the middle moves the rest of the line one
place to the right. `copy(buf[at + 1..n + 1], buf[at..n])` looks right,
but `copy` goes from the start. It writes `buf[at + 1]` before reading
it, so the first character gets copied all the way along. The first
version turned `echo one`, with an X typed before `one`, into `echo
Xooo`. Moving to the right has to start from the end:

```
i: i64 = n;
while i > at {
    buf[i] = buf[i - 1];
    i -= 1;
}
```

Moving to the left (Backspace, Delete) can use `copy`: there, it reads
each byte before it writes over it.

### Escape sequences

The special keys come as escape sequences: Up is `ESC [ A`, Delete is
`ESC [ 3 ~`. `escape_key` reads what follows an ESC and gives 1000 plus
the letter (`'A' + 1000` for Up). It waits at most 100 ms for each byte:
a lone Esc key must not hang the shell. Some terminals send Home and End
as `ESC [ 1 ~` and `ESC [ 4 ~`, so those are understood too.

## The lines kept

```
struct Kept {
    text: [LINE]u8,
    len: i64,
}

kept: [HISTORY]Kept;            // the last 32 lines
kept_count: i64;                // line k is kept[k % HISTORY]
```

It's a ring: line 33 goes where line 1 was. `remember` doesn't keep an
empty line, nor one that's the same as the last. Up from the line being
typed saves it in `draft`, and Down past the newest line brings it back.

## The Terminal

Three things in `user/terminal.hob` change:

1. **Keys typed ahead.** While a program runs, the Terminal is in lines:
   what's typed is shown, and waits in `line[]`. Until now, sh's switch
   to lines at its prompt left that alone. Now sh switches to keys
   there, and the switch would drop the line. Instead, `ahead` sends it
   to sh as keys and takes it off the screen. sh shows it again after
   its prompt, where it belongs.
2. **Ctrl-C at the prompt.** The Terminal used to say `^C` and send an
   empty line. In keys mode, a `\n` would be Enter: it would run the
   half-typed line. Now, when nothing is running, it sends Ctrl-C (3) as
   a key, and sh drops its line and says `^C` itself, as it does at the
   console.
3. **A first line** (`terminal /date`, from Files, step 107) is typed
   with `type_in`, which sends keys or a line, whichever the Terminal
   is in at that moment.

## Tests

- `tests/shell.py`, at the console:
  - `echo first`, `echo second`, then Up, Up: `first` again;
  - Up, Left five times, an X: `Xfirst`;
  - `echo `, Home, Delete five times, `hello`, End: hello runs;
  - `echo draft`, Up, Up, Down, Down: back to `draft`;
  - `echo hxllo`, Left three times, Backspace, `e`: `hello`;
  - `history`: the last lines kept, numbered, and not the empty one.
- `tests/screen.py`, in a Terminal: after `echo hello` and `echo typo`,
  Up, Up and Enter: `hello` again.
- The Terminal's other tests didn't change, and they still pass. These
  include Ctrl-C at the prompt (`sh> half a line^C`), `edit` full
  screen, pastes, and a file dropped on the window.

## Exercises

- **Kept for later**: the history goes when sh ends. Write it to
  `/history.txt` at `exit`, and read it when sh starts.
- **Search**: Ctrl-R in bash searches the history as you type. Write it:
  a prompt of its own, and the newest line that holds what's typed.
- **Long lines**: a line longer than the screen is wide wraps, and `ESC
  [ n D` doesn't go up a row. What would it take? (The width:
  `ESC [ 6 n`, as `edit` asks.)
