# Step 175: folders in /public, and files dropped on a machine

**Goal:** another machine's `/public` can have folders made in it and
sent to it, and a file dragged onto a machine goes there.

```
hobby> send pics beta
send: 3 files to beta:/pics
```

## MKDIR

fileserve (step 162) had three requests: LIST, GET, PUT. A folder there
could be listed and gone into (Files shows `//beta/photos`), but not
made: "fileserve has no MKDIR" (step 163). Now it has:

```
MKDIR /photos         -> OK, or ERR and why ("already exists"...)
```

the same `safe_path` check as the others first: from `/public`, never
up.

## A folder sent

`put_folder(ip, path, name)` (netfiles.hob) sends a folder the way `cp
-r` copies one: MKDIR it there, then `list` it here, and for each thing
in it a PUT (a file) or a `put_folder` again (a folder), 8 deep at most.
It stops at the first problem and says it: the files sent before stay
there.

- `send pics beta` sends the folder and all it holds.
- In Files, Paste in another machine's folder sends a folder too:
  "Sent the folder pics to beta". (Until now: "Folders aren't sent".)

## New Folder, there

In Files, New Folder in `//beta/...` asks for `new-folder` (or
`new-folder-2`...) with MKDIR, reads the folder again and chooses it:
"Made new-folder on beta". On the Network itself (`//`), it says to
open a machine first: the Network's folders are machines.

## Dropped on a machine

A row of Files can be dragged out (step 130) to another window: an
Editor opens it, a Terminal types it, another Files copies it. A Files
showing the Network now takes a drop *on one of its machines*: the
dropped files (or folders) are sent to that machine's `/public`. Which
machine is the row under the pointer: the drop's message has where it
was let go (`EVENT_DROP`'s x, y), and the rows are where `press` finds
them. Let go elsewhere: "Drop it on a machine".

So there are two ways to send a file to beta in Files: Copy, go to
`//beta`, Paste; or open a second Files on the Network and drop it on
`beta`.

## The test

`tests/two.py`: `send pics beta`, a folder with a file and a folder in
it: beta has them all, `/public/pics/old/b.txt` two folders down; sent
again, the folder's already there, and send says so. Files on alpha, in
`//beta`: the folder `pics` comes first now; File, New Folder makes
`new-folder` there. Then a Files in `/zz`, moved down, and a second one
on the Network: `note.txt` dragged from the first onto the second's
`beta` row is in beta's `/public`.

## What's next

Step 176: three machines.
