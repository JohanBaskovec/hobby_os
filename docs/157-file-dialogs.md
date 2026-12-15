# Step 157: Open and Save dialogs, shared

**Goal:** one Open dialog, the same in every program, where a file is
picked, not typed.

Until now the Editor's Open was a field: type the path, all of it,
right. Files had its own dialog for a name. Each program that wanted a
file would have made its own, a little different each time. Now
`disk/filedialog.hob` is one, and any program imports it:

```
import "filedialog";

dialog: FileDialog;

    dialog.show("Open", false, "/notes/today.txt", win);
    ...
    m: Message = window_next();
    if dialog.owns(&m) {
        if dialog.event(&m) == DIALOG_OK {
            load(dialog.path());
        }
    }
```

## What it shows

```
+-- Open ------------------------------------+
| Look in: /notes                    [  Up  ]|
| +----------------------------------------+ |
| | [] old/                                | |
| | [] ideas.txt                           | |
| | [] today.txt                (chosen)   | |
| +----------------------------------------+ |
| File name: [today.txt                    ] |
|                        [  OK  ] [ Cancel ] |
+--------------------------------------------+
```

- the folder, and Up (Backspace, with nothing typed, too);
- what it holds: folders first, then files, each by name (`list`, step
  44, sorted by insertion: a folder holds 128 things at most here);
- a click on a file: its name in the field; a double click, or Enter: a
  folder opens, a file is chosen;
- the arrows, Page Up and Down move in the list; the wheel scrolls it;
- typing goes in the field: a name, or a path, `../x.txt`, `/disk/y.txt`.
  A folder's path opens it.

Open wants a file that's there: else "No such file", in red, and the
dialog stays. Save As takes a new name.

## A window of the program's own

The dialog is the program's second window (`window_dialog`, step 102):
desk puts it in front of the program's, and the program reads its
events with the others. So the dialog is a structure and methods, not a
loop of its own: `owns` says if a message is its, `event` does what it
does, and says when it's over. The program goes on with its own
windows meanwhile (the Editor keeps building, say).

The two other answers were a program that's the dialog (started, it
answers with a path: slower, and its window isn't the program's) or
desk drawing it (desk would have to know about files). A library,
compiled into each program, is what most window systems do.

## The path it gives

The dialog works with whole paths, from `/`: `fd_absolute` puts the
current folder in front of a relative one and takes the `.` and `..`
out. But a file in the program's current folder is given by its name
alone: the Editor's title stays `notes.txt - Editor`, not
`/notes.txt - Editor`.

## Who uses it

- the Editor: Open and Save As (Ctrl-O; Ctrl-S the first time; Build
  of a text with no name yet). Its old dialog is Find's only now.
- Pictures: Open... in its right-click menu, or Ctrl-O, at the
  picture's folder.

## The test

`tests/screen.py`'s `test_file_dialogs`: the Editor's Save As shows /,
its folders first; a double click on one goes in, Up comes back; the
file saved there (`cat` says so); Open shows the file's folder, a click
on another file and OK opens it; a name that isn't there: "No such
file", then Esc. Pictures: Ctrl-O shows the picture's name in the
field; another name and Enter shows that picture.

## What's next

Step 158: Print Screen: the screen, in a picture.
