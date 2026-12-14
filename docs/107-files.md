# Step 107: a file browser

**Goal:** see the disk's folders in a window, and open what's in them.
Start, Programs, **Files**:

```
┌ Files - / ──────────────────────────────[_][□][x]┐
│ File                                             │
│ [↑] /                                            │
│ Name                                    │  Bytes │
│ ▬ new-folder                                     │
│ ▤ calculator                              38218  │
│ ▤ cat                                      3952  │
│ ≡ crash.hob                                 718  │
│ ...                                              │
│ calculator: a program                   25 items │
└──────────────────────────────────────────────────┘
```

- Click once to choose a row. Twice (or Enter) to open it.
- A folder opens in the same window. Backspace or the ↑ button goes
  back up.
- A text opens in a new **Editor**.
- A program made for windows (`greeter`, `calculator`...) opens in its
  own window. Any other program (`date`, `ls`) opens in a new
  **Terminal**, which runs it.
- The File menu: Open, **New Folder**, **Delete** (a dialog asks first),
  **Terminal Here** (a Terminal whose sh starts in this folder), Close.
- The arrows, Page Up and Down, Home and End choose. A letter chooses
  the next row whose name starts with it.

`user/files.hob` is about 850 lines, most of them drawing. What's new
is in two places: a program can now start other programs, and Files
has to tell a program from a text.

## A program that starts programs

Files can't start the Editor itself. A program started with
`spawn` would be Files' child, with Files' pipes. desk would never hear
of it, and it couldn't open a window. Only desk can start a program in
a window: it makes the two pipes and sends `EVENT_HELLO` (step 100).

So a program asks desk, with a new request (step 107):

```
const REQUEST_START: i64 = 8;           // a program, in windows of its
                                        // own: its command line

window_start_program("editor /new-folder/note.txt");
```

desk takes the command from the message's text, up to the first zero,
and calls `start_program`, the function its Programs menu uses. The new
program is desk's child, not Files'. When Files ends, the Editor stays.

A message's text is 48 bytes, so a command can't be longer.
`window_start_program` says false, and Files says "Too long a path to
open ...". (A path can be longer than that: two pieces would do, as for
the clipboard in step 106. That's an exercise.)

desk kept each program's command as a slice (`cl.command`). Until now it
pointed at a constant (`"editor"`) or at desk's arguments, which stay
put. A command from a message is in a local buffer that goes away. So
each client now has `line: [TEXT]u8`, and `start_program` copies the
command there.

The Editor and the Terminal take an argument now:

- `editor /notes.txt` opens the file, as File, Open... would.
- `terminal /date` waits for sh's first prompt, then types the line as
  if from the keyboard, with Enter. The line shows on the screen, and
  sh runs it. Terminal Here is `terminal cd /new-folder`.

It types only after the first prompt. Typed sooner, the line would be on
the grid before the prompt, and the prompt would be printed after it.

## What is a program?

The disk has no file types: a file is bytes with a name. Files has to
look. Programs made by `hobc` start with a jump over a header, and the
header starts with `HOB!` (step 88). The kernel's loader checks for it,
and Files reads the first 8 bytes of each file and does the same.

| what | how Files knows | opened with |
|---|---|---|
| folder | `list` says so | Files itself |
| program | `HOB!` at byte 4 | its own window, or `terminal` |
| text | anything else | `editor` |

Programs written in assembly (`edit`) have no header, so they show as
texts. `edit` opened in the Editor is a page of `?`.

Whether a program is made for windows can't be read from its bytes.
`window_program` has a list of names: `calculator`, `editor`, `files`,
`greeter`, `processes`, `terminal`, `sketch`, `rally`. Started from
desk, any other program would write its output into desk's requests
pipe. desk would read it as messages, and drop them, so nothing would
show. In a Terminal, the output is shown.

## Reading the folder again

Each second, Files lists the folder again. If something changed (a name,
a size, one more or one less), it draws again. A file a Terminal writes
with `echo hi > note.txt` shows up a second later.

That's a `list` a second per window, a few blocks of the disk each time.
The kind of a file costs an `open` and a `read`, so it's kept:
a file seen in the last list, with the same size, keeps its kind. Only
new or changed files are read.

The list is sorted by an insertion sort: folders first, then names, with
capitals counted as small letters. The chosen row stays chosen across a
new list, by its name. If it's gone, the row now in its place is chosen.

## Delete

`remove` (step 44) deletes a file, or an empty folder. Before it, a
dialog asks, with `window_dialog` (step 102) as the Editor's Open does:
**Delete note.txt?** Enter or the Delete button removes it. Esc, Cancel
or the close button doesn't. A folder that isn't empty stays, and the
status bar says why: `Can't delete new-folder: the folder isn't empty`.

New Folder makes `new-folder`, or `new-folder-2` if that's taken, and so
on. There's no Rename: it needs a text field in the list (an exercise).

## The Programs menu

The Programs menu has one item more, and it sits on the taskbar: the
others go up by one item, 22 pixels. Up to now, each test clicked its
item at a fixed place. `tests/screen.py` has the menu's list of items
now, and `program_y(name)` finds where each one is.

## Tests

`tests/screen.py`, `test_files`:

- Programs, Files: `Files - /`, the path, the titles.
- End: the last file chosen, the list scrolled to it.
- New Folder: made, first in the list, chosen. Enter: into it.
- Terminal Here: `cd /new-folder`, sh's prompt there. `echo hi >
  note.txt`, `exit`.
- Within a second, Files shows `note.txt`. A double click opens it in
  the Editor: `hi`.
- Delete, Enter: `Deleted note.txt`. Backspace: back in `/`, with
  `new-folder` chosen. Delete: gone.
- `date`: run in a new Terminal, which shows the date.
- `greeter`: in its own window, in front of Files.

## Exercises

- **Rename**: F2 makes the chosen row's name a field. Enter renames, but
  the kernel has no rename. Add one (step 44's `remove` is a model): the
  folder's entry, a new name.
- **Long paths**: send `REQUEST_START` in pieces, as `REQUEST_COPY` does.
- **Copy and paste files**: Ctrl-C copies the chosen file's path to the
  clipboard (step 106). Ctrl-V in another folder copies the file there.
- **Icons**: the window programs could say they are, with a second
  header word after `HOB!`, written by hobc for programs that import
  `window`.

## Next

sketch and rally draw on the whole screen. Next, they run in windows too.
