# Step 46: logging in over the network

**Goal:** use hobby_os from another computer. A server, `remote`, waits
for connections. For each one it starts `login`, which asks for a
password and then starts `sh`, with the connection as their standard input
and outputs. Neither `login` nor `sh` knows it's on a network: they read
0 and write 1 and 2, as on the console.

On your computer:

```
make run NETDEV=user,id=net0,hostfwd=tcp:127.0.0.1:2323-:23
```

In hobby_os:

```
hobby> write /password open sesame
hobby> remote &
[started in the background: pid 2]
Waiting for logins on port 23
```

And in another terminal on your computer:

```
$ nc localhost 2323
Welcome to hobby_os!
Password: open sesame
Type exit to leave.
sh> ls | wc
135 lines, 406 words, 5029 bytes
sh> exit
Bye.
```

This ends the arc that started at step 43. The shell is now a program
like the others, and like any other program, it doesn't care where its
input comes from.

**Code:** [`user/remote.hob`](../user/remote.hob),
[`user/login.hob`](../user/login.hob) (new),
[`src/spawn.hob`](../src/spawn.hob) and [`src/file.hob`](../src/file.hob)
(the error output; a broken connection), [`user/sh.hob`](../user/sh.hob)
(no keyboard), [`disk/std.hob`](../disk/std.hob) (`Spawn.error`)

## remote

`remote` is `serve` (steps 42 and 43) with another program:

```
server: i64 = tcp_listen(23);
while true {
    fd: i64 = accept(server);
    pid: i64 = spawn_job("login", fd, fd, fd, NEW_GROUP, false, false);
    ...
    _ = close(fd);              // login has its own descriptors
}
```

`login` gets the connection three times: as its input, its output and its
error output. It's in a group of its own, so Ctrl-C on the console doesn't
stop it, and nobody waits for it: it's freed when it's done (step 43).

Port 23 is **telnet**'s, the first remote login protocol of the
Internet (1969, the ARPANET). `remote` speaks only the simplest part of
it: lines of text. A real telnet client also sends option negotiations
(bytes starting with 255), which `remote` would read as text. `nc` sends
only what you type.

`remote` won't start without a password. With no password, it would give
a shell to anyone who can reach the port.

## The error output

Until now, a spawned program's descriptor 2 was always its parent's 2:
`time`'s line, `serve`'s log and `sh`'s errors all go to the console. For
`login`, that's wrong: `sh: nope: no such program` must go to whoever
typed `nope`, at the other end of the connection.

So `Spawn` gets one more field, `error`, a descriptor of the caller's,
which becomes the new program's 2 (`file_spawn_fds`). `spawn` and
`spawn_detached` pass `STDERR`, ours, as before; `spawn_job` says it. In
Unix, a shell does `2>&1` with `dup2(1, 2)`, between `fork` and `exec`.
We have no `fork` (step 43): it's one more field.

## login

```
Welcome to hobby_os!
Password:
```

It reads a line, compares it with the first line of `/password`, and on
success spawns `sh` with its own 0, 1 and 2 (the connection), and waits.
When `sh` ends, `login` says "Bye." and ends, and the connection closes:
`remote` closed its descriptor long ago, so `login`'s was the last one.

A wrong password costs a second, and three of them close the connection.
That slows down whoever tries passwords one after another: about one a
second per connection, instead of thousands.

What `login` doesn't do, which a real one would:

- **Users**: there's one password, and no users. Unix's `login` reads
  `/etc/passwd`: a user's name, their number, their home folder, their
  shell; the program it starts runs as that user, and the kernel checks
  every file it opens against it. hobby_os has no owners for files, so
  there's nothing to check.
- **A hashed password**: `/password` holds the password itself. Anyone
  who can read the disk can read it. Unix keeps a *hash* (since 1979: the
  password, scrambled by a function that's hard to undo), and compares
  the hash of what you type.
- **Encryption**: the password crosses the network as you type it, as with
  telnet. Anyone on the way can read it. That's why SSH (1995) replaced
  telnet: everything is encrypted, the password too.
- **Echo**: your password shows as you type it. `nc` echoes what you type,
  on your computer. A telnet server asks the client to stop echoing while
  you type the password (option 1, ECHO).

## sh without a keyboard

`sh` from step 45 spawns its programs with `foreground`: their group gets
the keyboard. A `sh` started by `login` doesn't have the keyboard: the
console's foreground is the kernel's shell, or whatever runs there. The
kernel refuses (-23, "not in the foreground"), and rightly: a remote user
mustn't take the console's keyboard. So `sh` spawns without it:

```
pids[k] = spawn_job(words, from, to, STDERR, group, true, true);
if pids[k] == -23 {         // Unless we haven't it: a shell on
    pids[k] = spawn_job(words, from, to, STDERR, group, false, true);
}                           // the network.
```

Its programs read the connection, not the keyboard: `cat` with no file
echoes what you type at the other end. Ctrl-C doesn't reach them. Your
computer's terminal handles Ctrl-C itself: it stops `nc`, which closes
the connection.

## A connection nobody reads

You type `spin`, which prints a dot a second, forever, then you close
`nc`. Now what? `spin` keeps writing to the connection, the other end
answers with a reset (RST: "no such connection here"), and each `write`
fails with -20, "connection reset". `spin` doesn't check, so it runs
forever. `sh` waits for it, and `login` waits for `sh`. Three slots of
the process table are lost.

A pipe nobody reads has the same problem, and step 37 solved it: the
writer is stopped (Unix sends it `SIGPIPE`). A socket now does the same.
A write that finds the connection reset stops the program, with exit code
-20 (`file_write`). Then `sh`, whose wait returns, writes too, and stops;
then `login`. In Unix, `SIGPIPE` works for sockets too.

## Testing

`tests/net.py`, on QEMU's network, through a forwarded port, as you
would with `nc`: `remote` with no password; a wrong password (a second),
the right one with telnet's `\r\n`; a pipe, `sh`'s errors and a program's
(over the connection, not on the console), files; `ps`, where `remote`
started `login`, which started `sh`, which started `ps`; a second login
meanwhile, and its `exit`; closing the connection during `spin` (all
three stop); three wrong passwords; and `remote`'s log, a line per
connection.

## The cost

| | |
|---|---|
| `remote` | 64 lines of Hob |
| `login` | 52 lines of Hob |
| the kernel | a field in `Spawn`, 3 lines for a broken connection |

## Try it

```
make run NETDEV=user,id=net0,hostfwd=tcp:127.0.0.1:2323-:23
hobby> write /password open sesame
hobby> remote &
```

then, on your computer, `nc localhost 2323`, twice, in two terminals:

```
sh> ps
sh> cat hello.txt | grep disk
sh> hobc primes.hob
sh> primes
sh> exit
```

Meanwhile, the console is yours: `ps` there shows everyone's programs.

### Exercises

- **`who`**: list who is logged in. `ps` knows the `login`s; what
  would be worth showing about each? (Where from: `accept` would have to
  say the other end's address.)
- **Hashing**: keep a hash of the password in `/password`, not the
  password. Write a small hash function (FNV-1a is a few lines).
- **Comparing in constant time**: `equal` stops at the first different
  byte, so a wrong password that starts right takes longer. Over a
  network, that can be measured. Compare every byte, whatever happens.
- **Telnet's options**: answer the client's negotiations (refuse them
  all: `DONT` and `WONT`), so that `telnet localhost 2323` works too.
- **Idle connections**: close a connection after 10 minutes without a
  line. What does `read` need for that?

## Next

The arc is done: the shell is a program, and you can log in from another
computer. What next? Ideas: users and file owners; a ramdisk or a bigger
disk; more programs written in Hob running in parallel on several harts
(RISC-V's processor cores).
