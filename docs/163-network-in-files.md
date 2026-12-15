# Step 163: the other machine's folders, in Files

**Goal:** Files shows the other machines' shared folders as it shows
its own. Up from `/` is the *Network*: the machines that answer. In
one, what its `fileserve` shares (step 162). A file opened there comes
over first; Paste sends a file there.

```
Files - /          Backspace (Up)       Files - //          Enter
  cat                ─────────────▶       beta    ─────────────▶
  cmp                                     gamma
  ...

Files - //beta                          Ctrl-V: "Sent cat to beta"
  photos/          Enter on hello.txt: fetched into /downloads,
  hello.txt   67   and opened in the Editor
```

## Paths that aren't the disk's

The folder Files shows was always a path: `/`, `/docs`. Two more kinds,
both starting with `//` (no path of the disk does: `//` isn't a name):

| path | what it is | read with |
|---|---|---|
| `//` | the Network | `find_machines`: "hobby?" to everyone (step 161), a second of answers |
| `//beta` | beta's `/public` | `LIST /` to beta's fileserve (step 162) |
| `//beta/photos` | beta's `/public/photos` | `LIST /photos` |

`read_folder` asks the kernel (`list`) for a path of the disk, and
`read_remote` for the others. Both fill the same `Entry`s: the rest of
Files (sorting, choosing, drawing, the scroll bar, typing a letter to
jump) doesn't know the difference. A machine is a folder; a file there
is shown as a text (it isn't read to see if it's a program).

Up (`go_up`) is the same cut at the last `/`, with two more cases: from
`/`, the Network; from `//beta`, the Network again, not `/`.

`files //beta` starts there, as `files /docs` starts in /docs.

## Not looked at every second

Files reads its folder again every second (step 107), to see what
changed. Not another machine's: the Network takes a second to answer,
and a LIST is a connection, a copy of fileserve, a folder read. It's
read when Files goes there, and after a Paste.

## Open: a copy here first

A program opens a file by its path (the Editor, Pictures...): it can't
open beta's. So Files fetches it first (`get_file`, the same as
`fetch`'s, moved into `netfiles.hob`), into `/downloads`, and opens
that one. The Editor edits the copy: Save writes here, not on beta.

## Paste: a file sent

Copy (Ctrl-C) puts a file's path on the clipboard (step 110); Paste in
beta's folder sends it there (`put_file`, `send`'s). Not Cut: a move
from one machine to another would be a send, then a delete here, and
one failing without the other loses the file or keeps two. Not a
folder: fileserve has no MKDIR.

## What isn't there

On another machine's files, only Open and Paste: Rename, Delete, Cut,
Copy, New Folder and Terminal Here say "On another machine: only Open,
and Paste", and a row can't be dragged out. fileserve has no request for them, and
a machine that lets anyone delete its files would need to know who asks
(`login` is for the shell).

## The test

`tests/two.py`, alpha now with a screen and desk: Files at `/`, `cat`
chosen and copied; Up: the Network, `beta` in it; Enter: beta's
`/public`, with the `hello.txt` alpha sent it (step 162); Delete is
refused; Paste sends `cat`; `hello.txt` opened: the Editor has
`/downloads/hello.txt`. Then beta's `/public/cat` is alpha's `cat`, and
alpha's `/downloads/hello.txt` beta's.

## What's next

Step 164: Sketch, shared: two machines draw on the same picture.
