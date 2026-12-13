# Step 85: poll

**Goal:** a program waits for several things at once. `poll(fds, ms)`
returns when one of the descriptors can be read without waiting, or after
`ms` milliseconds, and says which.

```
watched: [2]i64;
watched[0] = fd;                        // the connection
watched[1] = STDIN;                     // the keyboard
ready: i64 = poll(watched[..], -1);     // -1: as long as it takes
if ready & 1 != 0 { ... }               // something arrived
if ready & 2 != 0 { ... }               // a line was typed
```

nc (step 79) needed two programs to do two things at once: itself,
reading the connection, and a `cat` it started, reading the keyboard. Now
it's one program, one loop.

## Waiting for one thing

Every `read` that can wait does the same, since step 8: look,
and if there's nothing, sleep on a CHANNEL, an address naming what we wait
for. Whoever makes it happen calls `wakeup` with that address:

| waiting for | the channel | woken by |
|---|---|---|
| a key | `input_buf` | the keyboard's interrupt (console.s) |
| bytes in a pipe | the pipe's read end | the writer (file.hob) |
| a TCP segment, a datagram | the socket | the network card's interrupt (net.hob) |
| a connection, for `accept` | the listening socket | net.hob, at the end of a handshake |

`sleep` puts one channel in the process's slot, `P_CHAN`; `wakeup(c)`
makes READY every process sleeping with `P_CHAN == c`. One channel per
process: a process waiting for a key can't also be woken by the network.

## Waiting for several

How do other systems do it? Linux's `poll` puts the process on the wait
queue of each thing it watches, and takes it off all of them when one
fires. Each wait queue is a list, so a process can be on several.

Our channels aren't lists: a channel is just a number that `wakeup`
compares. The simplest thing that works: a process in `poll` sleeps on a
channel of its own, `poll_channel` (proc.s), and `wakeup` wakes it
*whatever* the channel:

```
    ld      t2, P_CHAN(t0)
    beq     t2, a0, 5f          # the channel woken: READY
    la      t3, poll_channel    # in poll: READY too
    bne     t2, t3, 2f
5:  li      t2, READY
```

Something happened, maybe to one of ours. The process looks again; if
none of its descriptors is ready, it sleeps again. Many of these wakeups
are for nothing (a key typed for another program, a disk read), and cost
a look at a few descriptors. In exchange, nothing in file.hob, net.hob or
console.s had to change: every place that wakes a reader already calls
`wakeup`, and a missed one is impossible.

## Ready

`file_ready` asks what each kind of descriptor's `read` asks before it
sleeps:

- A pipe's read end: bytes in it, or no writer left (read returns 0).
- A socket (`net_socket_ready`): TCP, bytes, or a connection no longer
  established (closed: read returns 0; broken: an error); listening, a
  connection waiting for `accept`. UDP: a datagram.
- A file on the disk: always. Its read may wait for the disk, but that's
  not a wait for *something to happen*: the data is there.
- The keyboard: below.

`file_poll` (file.hob) is then the usual pattern, for all of them:

```
while true {
    old: i64 = interrupts_off();        // nothing can happen now...
    ready: i64 = 0;
    for i: i64 in 0..count {
        if file_ready(t, which[i]) {
            ready |= 1 << i;
        }
    }
    if ready != 0 { ...return ready }
    if the time is up { ...return 0 }
    sleep_until(proc_poll_channel(), deadline);     // ...until we sleep
    interrupts_restore(old);
}
```

Interrupts off between the look and the sleep, so that a key or a packet
arriving in between can't be lost (step 3's "lost wakeup"). A deadline
for `ms`: `sleep_until` (step 9) wakes us then if nothing else does.

The result is a bit mask: bit `i` for `fds[i]`. At most 8 descriptors,
as many as a process has.

## The keyboard

`read` on the console returns a *line*, edited as it's typed (step 35):
Backspace works, nothing is given until Enter. The editing happened
inside `read`, key by key (`file_read_line`). Then when is the keyboard "ready"? When a key is waiting?
Then nc would call `read`, which would wait for the rest of the line, and
nothing from the network would be printed until Enter. When a line is
whole? Then someone has to edit the line while nc waits in `poll`.

So `poll` does: while it waits, the keys typed go into the line
(`file_poll_keys`), echoed, Backspace and all, as `read` would. The line
was in `Files` already (`line`, `line_end`), so it outlives a call; it gets `line_done` (Enter
was pressed: it's whole) and `line_eof` (Ctrl-D on an empty line). The
key handling moved into `file_line_key`, shared by both. `read` takes a
line `poll` made, or goes on with one `poll` started.

Two details:

- `console_getc_timeout(0)`, "a key if there's one", turns interrupts
  back on when it returns. So `poll` takes the keys first, then turns
  interrupts off to look at everything. A key arriving in between would
  be in the buffer, not in the line: with interrupts off, `poll` checks
  the buffer (`console_pending`), and if there's a key, goes round
  again instead of sleeping.
- A half-typed line belongs to the program it was typed for. If nc ends
  while you're typing (the other end closed), the next program reading
  the keyboard mustn't get your "abc". `line_owner` keeps the PID that
  started the line; another program's half line, or its Ctrl-D, is
  dropped (`file_line_start`). A *whole* line not read yet stays for
  whoever reads next, as before.

## nc, one loop

```
watched[0] = fd;
watched[1] = STDIN;
count: i64 = 2;
while true {
    ready: i64 = poll(watched[0..count], -1);
    if ready < 0 { ...error }
    if ready & 2 != 0 {                 // a line typed (or read)
        n: i64 = read(STDIN, buf[..]);
        if n <= 0 {
            count = 1;                  // our input ended: watch only
        } else {                        // the connection
            ... write(fd, buf[0..n]) ...
        }
    }
    if ready & 1 != 0 {                 // something arrived
        n: i64 = read(fd, buf[..]);
        if n <= 0 { break }             // the other end closed
        print(buf[0..n]);
    }
}
```

No `cat`, no `kill`, no `wait`. Its input can still be a file (`nc host
80 < request.txt`): a file is always ready, read until its end, and then
only the connection is watched.

Ctrl-D still only stops nc from reading. The other end isn't told that
we're done (in TCP, a FIN): with the cat version, cat's end would have
closed the connection, but cat's descriptor was a copy of nc's, kept
open by nc. Step 86 adds `shutdown`.

## Tests

- `programs/poll_pipe`: two pipes. Just looking (0 ms), waiting 100 ms
  for nothing, a byte in one, in both, one read, a writer closed (its
  end is "ready": read says 0), a pipe written by another program while
  we wait (the test runs itself as `poll_pipe late`, which sleeps 300 ms
  then prints), a descriptor that isn't open, none at all, and a file.
- `tests/net.py`: nc's tests, unchanged, all pass with the new nc; and
  one more: a server sends a line, then another a second later. Meanwhile
  "abc" is typed, without Enter: the second line is printed anyway. nc
  ends (the server closed), and `cat` run next reads "ok", not "abcok".

## Try it

In the shell, `nc -l 7000`; on your computer (QEMU forwards port 7000,
see step 79), `nc localhost 7000`. Type on either side: each line appears
on the other, whoever types first, while you type.

### Exercises

- **Only those it concerns**: give each process a list of the channels
  it polls, and have `wakeup` wake a poller only if the channel is one of
  them. Count the wakeups for nothing before and after (a counter in
  `file_poll`, shown by `ps`?).
- **Writing**: `poll` here is for reading. A pipe can also be full, and a
  TCP connection's window closed: add a mask "ready to write" (Unix's
  `POLLOUT`).
- **select**: Unix's other way, older, takes bit masks of descriptors.
  Write `select(read_mask, ms)` in std.hob, on top of `poll`.

## Next

Step 86: TCP's half-close, `shutdown`: nc tells the other end when your
input ends.
