# Step 207: Permissions

Files have owners (step 206). Now an owner can say what everyone else
may do with them: read them, and change them.

```
sh> su ada
sh> echo dear diary > /home/ada/diary.txt
sh> chmod -r /home/ada/diary.txt
sh> ls -l /home/ada
  diary.txt               11 bytes          2026-12-17 09:30  -w  ada
sh> exit
sh> su bob
sh> cat /home/ada/diary.txt
cat: /home/ada/diary.txt: not allowed
sh> rm /home/ada/diary.txt
rm: /home/ada/diary.txt: not allowed
```

```
chmod -r PATH...       others may not read it (a folder: list it)
chmod -w PATH...       others may not change it (a folder: make, remove
                       or rename names in it)
chmod +r, +w, -rw, +rw the other ways round, and both at once
ls -l                  rw, r-, -w or --: what others may
```

**Others** means: not the file's owner, and not root. Its owner may
always read and change it; root may do anything, everywhere (it's the
machine's: someone must be able to clean up). So there are just two
switches per file. Unix has nine (owner, group, others; read, write,
run): ours is the part that matters most.

## Two bits that were there all along

There's no byte left in a 64-byte entry: since step 206, each one says
something. But the type byte, `E_TYPE`, uses 3 values of its 256: a
file, a folder, a link. Its low 4 bits are the type; the next two say
what others may not do:

```
.equ T_KIND,            15      # The type: E_TYPE's low 4 bits. Above
.equ T_NO_READ,         16      # them (step 207), what others (not its
.equ T_NO_WRITE,        32      # owner, not root) may not do: read it,
                                # change it (a folder: what it holds)
```

"May **not**": 0 means open to all, and every file on an older disk has
zeros there, so it reads as before. Nothing to convert, again.

The price: every place that reads a type must now take its low bits
only. In fs.s, that's 14 places, each with one more instruction:

```
    lbu     t0, E_TYPE(a1)
    andi    t0, t0, T_KIND
```

and the bootloader (looking for the kernel: a file), links.hob,
check.hob and mkfs.py the same. Miss one, and a file someone has
closed stops being a file there. `fs_rename` is the one place that
keeps the whole byte, on purpose: a file moved keeps what others may do
with it, as it keeps its owner and its time.

## fs_may

One function decides:

```
fs_may:
    and     t1, a0, a2
    li      a0, FS_OK
    beqz    t1, 1f              # Open to all.
    mv      t2, ra
    call    proc_user           # (t0 and a0 only)
    mv      ra, t2
    beqz    a0, 1f              # Root (0: FS_OK too).
    sub     a0, a0, a1
    beqz    a0, 1f              # Its owner.
    li      a0, FS_NOT_ALLOWED
1:  ret
```

`a0` is the type byte, `a1` the owner, `a2` the bit asked about. The
answer is an error code like the others: `FS_NOT_ALLOWED`, 29, which
the system calls give programs as -29, "not allowed" (step 205's error).

## Where it asks

Reading asks the file itself:

- `fs_read` (cat, and the kernel loading a program) and `fs_open`
  for reading: may we read it?
- `list` (ls): may we read the folder?

Changing is subtler. Writing over a file asks the file: may we change
it? But making a new file, a folder, a link, removing a name or moving
one away (or into a folder) changes the **folder**: its list of names.
So those ask the folder the name is in, and that's why `chmod -w
/home/ada` keeps bob from leaving files there, and from removing hers,
even ones he may read.

Which folder? `fs_walk` goes down a path a name at a time; at each
folder it goes into, `keep_up` notes its type and owner in `fs_up`.
When it stops, `fs_up` is the folder the last name is in (the root's
zeros if it's at the root: open to all). `fs_parent`, which finds where
a new name goes, does the same. Then:

```
    li      a2, T_NO_WRITE      # It must let us (step 207).
    call    fs_may_up
    bnez    a0, .Lmkdir_return
```

`fs_rename` asks twice: the folder the name leaves, and the one it goes
to.

A file written again keeps what others may do with it, as it keeps its
owner: `fs_write` notes both from the old entry before it goes.

## chmod

System call 54, `chmod(path, deny, allow)`: what others may not do from
now on, and what they may again, `NO_READ` and `NO_WRITE` (1 and 2). The
kernel sets and clears those bits, if the caller owns the file or is
root. The program takes `-r`, `-w`, `+r`, `+w`, `-rw`, `+rw`. `ls -l`
shows the result before the owner: `r-` for "they may read it, not
change it".

`adduser` now closes each new home to writing: `/home/ada` is ada's to
fill. It closes `/home` too, and `/users`: if ada could change `/users`,
she'd add a line `eve:0:...` with a password she knows, and user 0 is
root. And the root folder is root's, closed to others from the start:
its entry is made up by the kernel (there's none on the disk), with
`T_FOLDER | T_NO_WRITE`. Nobody but root makes, removes or renames
names in `/`: not `/users`, not `/password`.

## What this isn't

This protects files from programs that ask the kernel. It doesn't
protect the disk from someone who takes it out and reads its blocks
(that's encryption's job), and it doesn't hide what's in `/users`. A
process that is root may still do anything, so whoever has root's shell
has the machine. Until now, everyone did: the console and remote
logins start as root. Step 208 changes that: logging in, with a name
and a password, gives a shell that's yours, and only yours.
