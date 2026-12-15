# Step 140: a Trash on the desktop

**Goal:** a file deleted by mistake can come back. Delete, in Files,
doesn't delete any more: it moves what's chosen into a folder, `/trash`,
and a Trash icon on the desktop shows whether something's in it.

- **Delete** in Files: the rows chosen go to the Trash, at once, with
  no dialog. The status bar says `Moved a.txt to the Trash`, or `Moved 3
  items to the Trash`.
- A file **dragged onto the Trash's icon** goes there too.
- A **double click** on the icon opens Files in `/trash`. A file comes
  back the way any file moves: Cut, then Paste in its folder; or a drag.
- **File, Empty Trash** deletes all that's in it, for good, after a
  dialog.
- **Shift-Delete**, or Delete in the Trash itself: for good, after a
  dialog, as before.

## The Trash is a folder

There's nothing new in the kernel. The Trash is `/trash`, an ordinary
folder; "moved to the Trash" is the rename of step 110, which moves a
file, or a folder with all it holds, without copying a byte:

```
rename("/junk/a.txt", "/trash/a.txt")
```

Files and desk both need it, so it's in std, as `move_to_trash(path)`.
It makes `/trash` if need be (`mkdir` of a folder that's there already
is an error, which it ignores), and finds a free name: the kernel's
rename never replaces a file, it answers -10, "that name is taken". So
the free name is found by trying:

```
    for k: i64 in 1..100 {
        ...                             // "a.txt", then "a-2.txt"...
        err: i64 = rename(path, to[0..n]);
        if err != -10 {
            return err;
        }
    }
```

Two `a.txt`, from two folders, are `a.txt` and `a-2.txt` in the Trash:
the number goes before the extension, as Files' Paste names its copies
(step 110). Trying beats looking first: between a look and the rename,
another program could take the name.

A path already in `/trash/` is left where it is: dragging a file from
the Trash onto the Trash does nothing.

## Deleted for good, folders too

Before, Delete removed one file, or a folder only if it was empty: the
kernel's `remove` does no more. Now that deleting for good is rare and
asked for (Empty Trash, Shift-Delete), it does what's expected: a
folder goes with all it holds. `remove_all` in Files:

```
fn remove_all(path: []const u8) -> i64 {
    some: [16]Entry;
    while true {
        n: i64 = list(path, some[..]);
        if n <= 0 {                     // (A file: -7; or empty.)
            break;
        }
        for i: i64 in 0..min(n, 16) {
            ...                         // path + "/" + its name
            err: i64 = remove_all(p[0..path.len + 1 + name.len]);
            ...
        }
    }
    return remove(path);
}
```

It calls itself for a folder's folders. Its list holds 16 entries, not
the 256 Files' window shows: each level of a deep folder has one on the
stack (16 entries of 72 bytes, and a path), so it's kept small. A
folder of more than 16 is done 16 at a time: they're deleted, the
folder is read again, and the next ones come first. A file isn't a
folder: `list` answers -7, and the loop ends at once.

## The icon

The Trash's icon is desk's eighth (`DESK_ICONS` had room for it since
step 129), but not in the column at the top: alone, at the bottom on
the right, over the taskbar. Its picture, a bin, has two looks: its
lid on when it's empty; papers in it and its lid beside it when it's
full.

How does desk know? Files, the Terminal's `rm`, any program can change
`/trash`, and none of them tells desk. So desk looks: once a second,
with the ping of step 109, it lists `/trash`, room for one entry:

```
fn check_trash() {
    some: [1]Entry;
    full: bool = list("/trash", some[..]) > 0;
    if full == trash_full {
        return;
    }
    trash_full = full;
    ...                                 // its icon, drawn again
}
```

`list` answers how many the folder holds, even when only the first fits
in the room given, so one entry's room is enough to know. No `/trash`
at all is an error, negative: empty. The icon is drawn again only when
it changes.

A drop on the icon (desk's `drop_carried`, step 130) doesn't start a
program, as on the others: each line of what's carried is a path, moved
to the Trash by desk itself, and the icon is checked at once. Files,
which reads its folder each second, sees the files gone.

A double click starts `files /trash` (step 130 gave Files its folder as
an argument), after a `mkdir`: an empty Trash may not be a folder yet.

## Files in the Trash

Files knows it's in the Trash by its path: `/trash`, or a folder in it.
There, Delete is for good, after the dialog; and a file dropped on its
window is moved there, not copied as in other folders.

Empty Trash is a dialog too, the same window as Delete's with other
words (`emptying`): `Delete the 2 items in the Trash?` It deletes each
entry of `/trash` with `remove_all`, and leaves the folder.

## A menu, cut short

Empty Trash went in Files' File menu, between Terminal Here and Close.
It didn't show; nor did Close. Since step 102 a program gives desk a
menu in one message, its text in the message's 48 bytes, and `set_text`
cuts what doesn't fit:

```
File\nOpen\nNew Folder\nRename\nDelete\n\nTerminal Here\n\nClose
```

is 57 bytes: Files' Close had been cut off since step 110, and the
Editor's Find Next since step 113 (F3 does the same: no test missed
it). Now a menu
goes in pieces, as the clipboard's text (step 106) and a drag's (step
139) do: each REQUEST_MENU says where its piece goes, the whole length,
and its own. desk keeps the pieces where the menu's text is kept, now
`MENU_TEXT` bytes, 128; the last one makes it the menu.

## Two small things the tests found

A path in desk's shared memory, passed to `rename`: the kernel says
"bad memory address" (`check_user_range` takes only the program's own
memory), as Files found in step 139. desk copies each path it moves to
the Trash into its own stack first.

A click on a file, Delete, and a click on the next one, which took its
place: within half a second, the same row clicked twice, a double
click, and the file opened. Files' double click is two clicks on the
same row number; when the rows change (the folder read again, and
different), a click starts over (`last_row = -1`).

## The tests

`test_trash` in tests/screen.py: desk shows the Trash's icon at the
bottom, empty (the lid's black where a paper would be white). Files, in
a folder of two files: Delete moves one to the Trash, no dialog, and the
icon fills within a second. The other is dragged onto the icon, and is
gone from the folder. A double click on the icon: Files, in `/trash`,
both files there. File, Empty Trash, Enter: `Emptied the Trash: 2
deleted`, and the icon is empty again.

`test_files` and `test_several_files` deleted with Delete and a dialog;
they now check both ways: Delete, to the Trash, and Shift-Delete, for
good.

## What's next

Steps 141-144 give hobby_os sound: a virtio-sound driver, tones, a WAV
player, and sounds in Rally and the desktop.
