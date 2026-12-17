# Step 206: Owners

Step 205 gave each process a user. Now each file gets one too: its
**owner**, whoever made it.

```
sh> echo hi > notes.txt
sh> ls -l notes.txt
  notes.txt               3 bytes           2026-12-17 09:30  root
sh> su ada
sh> echo hers > /home/ada/plan.txt
sh> ls -l /home/ada
  plan.txt                5 bytes           2026-12-17 09:31  ada
sh> chown ada /notes.txt
chown: /notes.txt: not allowed
sh> exit
sh> chown ada notes.txt
sh> ls -l notes.txt
  notes.txt               3 bytes           2026-12-17 09:30  ada
```

```
ls -l                  the last column: whose it is
chown NAME PATH...     give files (or folders) to a user (root only)
```

On its own, an owner changes nothing: ada may still write over root's
files. Step 207 uses it: a file's owner says who may read it, and who
may change it.

## A byte that was there all along

A folder's entry, on the disk, is 64 bytes, and one of
them was unused:

```
.equ E_FIRST,           48      # 16 bits
.equ E_TYPE,            50      # 8 bits
.equ E_OWNER,           51      # 8 bits: whose it is, a user's number
                                # (step 206; 0, root, on older disks)
.equ E_SIZE,            52      # 32 bits
```

mkfs.py always wrote a zero there (`"<48sHBxIQ"`: the `x` is that
byte). So every file on every disk made so far is user 0's: root's.
Nothing to convert: a disk from before this step reads the same, and
everything on it is root's, as it was in effect.

A byte holds 0 to 255: that's how many users there can be.
`adduser` stops there.

## Who made it

`fill_entry` writes a new entry, for its three callers; it takes the
owner too, in `a6`, and each says which:

- `fs_mkdir`: a new folder is its maker's: `proc_user`, the user of the
  process asking (or root, for the kernel's own work, with no process).
- `fs_write`: a new file is its writer's. But a file written again
  (fs_write deletes the old entry, then makes a new one) stays its
  owner's: the old entry's owner is kept, in `fs_write_owner`, before
  the entry goes. Root saving ada's file doesn't make it root's.
- `fs_rename`: a file moved stays its owner's, as it keeps its time.

## chown

A new system call, 53, gives a file to another user:

```
sys_chown:
    ...
    call    copy_name
    bnez    a0, 1f
    call    proc_user
    li      t0, -ERR_NOT_ALLOWED
    bnez    a0, 2f              # Not root.
    li      t1, OWNER_MOST
    bgtu    s0, t1, 2f          # (Unsigned: below 0 too.)
    mv      a0, sp
    mv      a1, s0
    call    fs_chown
```

Only root: if ada could give her files to bob, she could fill his space
or make him look responsible for them; if she could take his, owners
would mean nothing. `fs_chown` finds the entry, changes its byte, and
writes the block, through the journal as always (step 54).

`chown ada notes.txt` (the program) looks the name up in `/users`; a
number works too, for a user who isn't there (or not yet). `adduser`
now gives the new user their home: `/home/ada` is hers.

## ls -l

`list` copies each entry for a program as std.hob's `Entry`, 72 bytes;
two of them were bools, `folder` and `link`, and after them, until the
time at byte 64, there was room. The owner goes there:

```
struct Entry {
    name: [48]u8,
    size: i64,
    folder: bool,
    link: bool,
    owner: u8,                          // whose it is: a user (step 206)
    time: i64,
}
```

`ls -l` reads `/users` once and shows each owner's name, or the number
if it has none.

Next, step 207: permissions. Who may read a file, and who may change it.
