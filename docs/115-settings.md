# Step 115: desk's settings, kept

**Goal:** desk remembers. Until now each `desk` started teal, with
Processes, its windows where the programs asked; whatever you changed
was gone at Shut Down. Now desk keeps its settings in a file,
`/desk.txt`, reads it when it starts, and writes it when a setting
changes:

- the desktop's colour (Start, Settings, Teal, Night or Sand);
- where programs' windows were, and their size, if you ask it to (Keep
  window places);
- which programs it starts with (Start these programs).

The Settings menu:

| item | what it does |
|---|---|
| Teal desktop, Night desktop, Sand desktop | the colour, kept |
| Keep window places / Forget window places | on, or off (and forgotten) |
| Start these programs | the programs running now: next time, desk starts them |
| Edit settings | the file, in the Editor |

## A text file

```
# desk's settings (step 115): Start, Settings changes them
desktop night
places on
place calculator 300 200 252 223
place processes 500 120 350 290
start processes
start calculator
```

A line a setting: a word, then its values. A program's settings could be
binary (a structure written as it is: quicker to read, and no parsing),
but text has a big advantage: you can read it, and change it, with the
tools you have. `cat /desk.txt` shows it; Edit settings opens it in the
Editor. Unix's dot files, and the `.ini` files of the old desktops, made
the same choice.

Reading it is a loop over its lines (`load_settings`), and `setting`
looks at each one's first word, with `split_word` (std.hob):

| word | its values |
|---|---|
| `desktop` | `teal`, `night` or `sand` |
| `places` | `on` or `off` |
| `place` | a program's name, then x, y, width, height |
| `start` | a command: `calculator`, `editor notes.txt` |

A line it doesn't know is skipped, as is a `place` whose numbers aren't
numbers. A file that a person edits will have mistakes: none of them
should stop desk.

Writing it (`save_settings`) puts every setting into a buffer, in that
order, then `write_file` replaces the file in one go. desk never changes
a line in place: it writes it all again. (The file system's journal,
step 54, keeps the folders and the block map whole if the power is cut
while it does.) Comments in a file desk wrote are lost when it
writes it again: desk only knows its settings, not what was around them.

No file (a new disk, or after `rm /desk.txt`): desk does as before, and
starts Processes. `load_settings` adds `start processes` itself, so a file
desk writes keeps it.

## Window places

A place is a program's name, and where its main window was:

```
struct Place {
    name: [TEXT]u8,     // calculator
    len: i64,
    x: i64,             // its window's corner,
    y: i64,
    w: i64,             // and its inside's size
    h: i64,
}
```

When a window has been dragged or resized (`release`, when the button
goes up after a drag), `note_place` keeps where it is now, and the file
is written. When a program opens its main window (`open_client_window`,
the window number 0, not a dialog), desk looks for its place, and puts
it there instead of where the program asked, at the size it had, if the
window can change size. It's desk that decides where windows go: the
programs don't need to know.

The program's name is its command's first word: `editor notes.txt` and
`editor` share a place. Only the windows of programs (step 100) have
places: desk's own (Welcome, About) always open where they do.

Window places are off until you turn them on: many tests move windows
and expect the next ones where the programs ask. Turning them on keeps
the windows open now, where they are; off forgets them all.

## Tests

`tests/screen.py`, `test_settings`:

1. Settings, Night desktop: night. Keep window places. The Calculator,
   dragged up and left. Start these programs. Edit settings: the Editor,
   with `/desk.txt`, its second line `desktop night`.
2. Back in the shell, `cat /desk.txt`: `desktop night`, `places on`,
   `place calculator 300 200 252 223`, `start processes` then
   `start calculator`.
3. desk again: night, and the Calculator, started by desk, where it was
   left.
4. Forget window places: the file says `places off`, and has no places.
5. `rm /desk.txt`, desk: teal, Processes only, as before.

`test_start_menu`'s Night desktop moved up: the Settings menu has four
items more.

## Exercises

- **Read again**: desk reads the file when it starts. After Edit settings
  and Save, it could read it again: ask desk with a request (step 100),
  "settings changed", that the Editor sends when it saves `/desk.txt`.
- **Any colour**: `desktop 336699`, a colour as six hex digits.
- **Each window**: a program with several windows (the Editor and its
  dialog) could keep a place for each: `place editor 1 ...`.
- **The screen's size**: a place kept on a bigger screen can be off this
  one. desk clamps the corner; also make the window fit.
