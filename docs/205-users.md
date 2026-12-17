# Step 205: Users

Until now, everyone at the keyboard was the same: anything a program
did, it was allowed to. On a machine several people share, that isn't
enough: whose are these files, who may change them, who may read
someone's mail? Every one of those questions starts with this one:
**who** is running this program? This step gives each process an
answer, its **user**.

```
sh> whoami
root
sh> adduser ada
Password for ada:                   (not shown, as it's typed)
Again:
ada is user 1, at home in /home/ada
sh> su ada
sh> whoami
ada
sh> adduser bob
adduser: only root adds users
sh> exit
sh> whoami
root
```

```
whoami             the user we run as
adduser NAME       a new user, with a password and a home (root only)
su NAME            a shell as that user (root only); exit to come back
```

## A number in each process

The kernel doesn't know names. A user is a number, and each process
slot has one more field:

```
.equ P_USER,        1000        # Whose it is (step 205): a user's number,
                                # 0 for root. As its parent's
.equ PROC_SIZE,     1008
```

Number 0 is **root**, the machine's owner, who may do anything. The
first process, the kernel's shell, has 0 in its slot (every slot starts
as zeros), and it's inherited: spawn and fork copy the parent's
`P_USER`, as they copy how nice it is (step 149). So everything starts
as root, and stays so, until someone changes it.

Two system calls:

```
#   51  user        -                            the caller's user (0:
#                                                root; step 205)
#   52  set_user    a0 = a user's number         0, or < 0: only root may
#                                                (proc_set_user)
```

```
proc_set_user:
    ld      t0, H_PROC(tp)
    ld      t1, P_USER(t0)
    bnez    t1, 1f              # Not root.
    bltz    a0, 1f
    sd      a0, P_USER(t0)
    li      a0, 0
    ret
1:  li      a0, -ERR_NOT_ALLOWED
    ret
```

That one test is the heart of it: **only root may become someone
else**. Once a process is ada's, it can't become root again, nor bob;
nor can anything it starts, since they're hers too. That's what makes
the number mean something: a program can't just say it's root. The new
error, -29, says "not allowed"; step 207 will need it too.

`processes()` (ps, top, the Processes window) gives each process's
user too: `Process` has a `user` field after `nice`, and an entry is 88
bytes instead of 80.

## Names: /users

People want names. `/users` gives them, a line each:

```
root:0:!
ada:1:2dda859e5df58349
```

A name, a number, and the password's **hash**. `disk/users.hob` reads
it, for every program that needs to: `find_user(data, "ada")` gives 1
and her hash, `user_name_of(data, 1)` gives "ada", `next_free_user`
the next number. With no `/users` at all, root is still root: user 0 is
"root" whether its line is there or not.

## A password, not kept

`/users` doesn't hold the passwords. Anyone may read it (step 207
could hide it, but a machine's secrets leak somehow, sooner or later),
so it holds something worked out from each one, that can't be worked
back:

```
fn hash_password(name: []const u8, password: []const u8, out: []u8) -> []const u8 {
    h: i64 = -3750763034362895579;      // (FNV's start: 0xcbf29ce484222325)
    h = _mix(h, name);
    ...
    h = _mix(h, password);
    for round: i64 in 0..HASH_ROUNDS {
        ...the hash's own 8 bytes, then the password again
    }
```

`_mix` is FNV-1a: each byte xored in, then a multiplication by a big
prime that spreads it over all 64 bits. Logging in (step 208) will work
out the hash of what's typed, and compare. Three things make it harder
for someone who reads `/users`:

- They learn hashes, not passwords: to use one, they'd have to find a
  password with that hash, and the only way is to guess.
- The **name** is mixed in first (a "salt"): ada and bob with the same
  password get different hashes, and a list of guesses worked out once
  can't be used for every user at once.
- **20000 rounds**: each guess takes 20000 times as long. Logging in
  doesn't notice (one hash), but a million guesses does.

`!` isn't a hash: no password gives it. Root's line has it, so nobody
logs in as root (step 208); root is the machine's own, from the start.

A real system would use a hash made for this (bcrypt, scrypt, Argon2),
much slower still and harder to guess against with special hardware.
FNV is simple enough to read in ten lines, and the ideas are the same.

## adduser, whoami, su

`adduser ada` (only root: `user() != 0` says no) checks the name,
asks the password twice with `read_secret`, which reads keys at the
console one by one without echoing them, writes `/users` again with one
more line (and root's first, if there was no file), and makes
`/home/ada`.

`whoami` asks the kernel `user()`, and `/users` for the name.

`su ada` looks ada up, `set_user`s itself to her, and starts a shell:
that shell, and everything it starts, are hers. When it ends, `su` ends
too, and we're back in root's shell, which never changed. Only root may:
for anyone else, `set_user` says no. To become someone else, you'll
have to log in as them, with their password (step 208).

## Try it

```
sh> adduser ada
sh> cat /users
sh> su ada
sh> whoami | cat              its programs are hers too
sh> su root                   no way back up
sh> exit
```

Next, step 206: files get owners. Each file remembers who made it.
