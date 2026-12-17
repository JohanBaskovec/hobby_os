# Step 208: Remote logins as a user

Since step 46, `remote` lets you log in from another computer: one
password, the machine's, in `/password`, and you get a shell. Whose?
Root's, the only one there was. Now that there are users (step 205),
files of theirs (206) and permissions (207), logging in says who you are,
and the shell you get is yours:

```
$ nc localhost 2323
Welcome to hobby_os!
Login: ada
Password: secret
Welcome, ada.
Type exit to leave.
sh:/home/ada> whoami
ada
sh:/home/ada> pwd
/home/ada
sh:/home/ada> rm /password
rm: /password: not allowed
sh:/home/ada> exit
Bye.
```

## login

`login` (user/login.hob) asks for a name, then a password, and checks
them with users.hob:

```
        } else if password_works(users, who, typed[0..n]) {
            hash: []const u8 = "";
            uid, hash = find_user(users, who);
        }
```

`password_works` works out the hash of what was typed, mixed with the
name, 20000 rounds (step 205), and compares it with `/users`'s. Nothing
in `/users` is a password, so nothing there can be typed in.

Then, before it starts `sh`:

```
fn shell_of(who: []const u8, uid: i64, named: bool) -> i64 {
    if uid != ROOT {
        _ = set_user(uid);              // No way back: we're theirs now.
        ...
        _ = chdir(b.text());            // (If there's none, where we are.)
    }
```

`login` is started by `remote`, which is root's, so `login` is root's
too: it may `set_user`. Once it has, it's ada's, and so is everything
it starts: `sh`, and whatever she runs there. That's the whole trick of
logging in, on every Unix since the 1970s: a program that's root's
checks who you are, then gives itself away to you, and starts your
shell. Nothing she does in that shell can get root back: `set_user`
says no to anyone but root (step 205).

## Root

Root's line in `/users` has `!`: no password works. Root logs in with
the machine's password, `/password`'s first line, as before:

```
Login: root
Password: open sesame
Welcome, root.
```

While nobody in `/users` has a password (no `/users` at all, say: every
machine before this step), there's nobody to name: `login` asks only
for the password, as it did, and the shell is root's. A machine you
haven't given users works as it always did, and `on`, which
sends the machine's password, still works between machines.

## Wrong

Three tries, a second apart, as before. But now it says "Wrong name
or password", not which one: telling someone guessing that "ada" is a
name here, and only her password was wrong, would help them.

## Try it

```
hobby> write /password open sesame
hobby> adduser ada
hobby> remote &
```

Start QEMU with port 2323 forwarded to the machine's 23:

```
make run NETDEV=user,id=net0,hostfwd=tcp:127.0.0.1:2323-:23
```

then, from the computer QEMU runs on, `nc localhost 2323`, and log in
as ada, then as root.

That's users and permissions: who's who (205), whose files (206), who
may do what with them (207), and a way in for each (208). There's more
a real system has: groups of users, passwords changed by their owner
(`passwd`), a program that's run as its owner's (`setuid`, how `passwd`
can write `/users`), and an encrypted connection, so the password
doesn't cross the network as typed (SSH). Each builds on these four.
