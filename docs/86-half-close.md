# Step 86: TCP's half-close, shutdown

**Goal:** a program says "I have nothing more to send" without closing:
`shutdown(fd)`. The other end is told (FIN), and the program goes on
reading what it still sends. nc does it when your input ends.

```
nc example.com 80 < request.txt
```

sends the request, then says it's done, then prints the page. A server
that waits for the end of its input before answering (`wc` over the
network, a compiler service, an HTTP/1.0 server reading a request body
until the end) now gets it.

## Two directions

Step 42 described it: a TCP connection is two streams, one each way, and
each side ends its own with FIN, "I have nothing more to send". The other
side can still send until it sends its own FIN:

```
us   --- data, data, FIN --------->   them        FIN_WAIT_1, FIN_WAIT_2
us   <-- data, data, data, FIN ----   them        (we still read)
```

Our kernel had all of it, but only through `close`: close sends FIN and
gives the socket up (`orphan`). What still arrives is acknowledged and
thrown away, since nobody will read it. So a program could not end its
direction and keep the other. In step 79, nc had a trick: the sending
half was a `cat` with its own descriptor, and when cat ended, its
descriptor closed... but nc's was still open, and a connection closes
with its last descriptor. So the other end never learned that we were
done. It saw our silence, nothing more.

## shutdown

Unix has `shutdown(fd, how)`: `SHUT_WR` ends our direction, `SHUT_RD`
the other (it only stops us reading), `SHUT_RDWR` both. Ours is the one
that matters, `SHUT_WR`, and takes no `how`: system call 31,
`shutdown(fd)`.

In net.hob, `net_socket_shutdown` is half of `net_socket_close`: the FIN
(`tcp_fin`, now shared by both), without `orphan`.

```
ESTABLISHED --shutdown--> FIN_WAIT_1 --their ACK--> FIN_WAIT_2 --their FIN--> closed
CLOSE_WAIT  --shutdown--> LAST_ACK   --their ACK--> closed
```

Three things had to learn that a socket in those states can still have
a reader:

- **Reading waits** in FIN_WAIT_1 and FIN_WAIT_2, as it does in
  ESTABLISHED: more can arrive, until their FIN (`tcp_receiving`). Before,
  `read` waited only in ESTABLISHED; a closed socket never got there.
  `poll`'s check (step 85) asks the same.
- **The end** (their FIN in FIN_WAIT_2, or the ACK of ours in CLOSING or
  LAST_ACK) freed the socket: `protocol = 0`. If the program hasn't closed
  it, that would leave its descriptor pointing at a free socket, soon
  someone else's. Now `tcp_over` frees it only if it's an orphan; if not,
  its state is `closed`: `read` returns 0, and `close` frees it.
- **Writing** after shutdown is an error, a new one: -24, "shut down for
  writing". (Unix sends the program SIGPIPE, or EPIPE.)

And `close` after `shutdown`: the FIN is already sent, so it only marks
the socket an orphan, and the connection ends as if it had been closed.

`shutdown` of anything else (a pipe, a file, the console, a UDP socket,
a listening socket) is -12, "not an open file" (open that way: as a TCP
connection).

## nc

```
if ready & 2 != 0 {
    n: i64 = read(STDIN, buf[..]);
    if n <= 0 {                 // Nothing more to say:
        count = 1;              // stop watching our input,
        _ = shutdown(fd);       // and tell the other end.
    } else { ... }
}
```

and nothing else changes: nc reads the connection until the other end
closes, as before.

## Tests

- `tests/net.py`: the shouting server (step 79's: each line back in
  capitals) used to say `BYE` after 1.5 seconds of silence, or "quit".
  Now, when it reads the end of its input, it answers `BYE, YOU'RE DONE`,
  after our FIN, and closes. `nc ... < lines.txt` prints `HELLO`, `UDP`,
  then that, at once: our FIN arrived, and we read what was sent after
  it. Typed: "hi", then Ctrl-D, the same.
- `programs/shutdown_bad`: shutdown of the console, of a pipe, of a
  descriptor that isn't open: errors.

## Try it

On your computer, a server that counts what it gets, and answers only at
the end (port 7000 is forwarded to hobby_os's, see step 79; here, the
other way, hobby_os connects to your computer, 10.0.2.2):

```
python3 -c "
import socket
s = socket.create_server(('127.0.0.1', 7001))
c, _ = s.accept()
data = b''
while chunk := c.recv(4096):
    data += chunk
c.sendall(b'%d bytes, %d lines\n' % (len(data), data.count(b'\n')))
"
```

In hobby_os: `nc 10.0.2.2 7001`, type a few lines, Ctrl-D. Before this
step, the answer never came: the server waited for an end that was never
sent.

### Exercises

- **The FIN lost**: ours is sent once. If it's lost, the other end never
  knows, and we wait in FIN_WAIT_1 for ever. (After `close`, the socket
  waits too, until the table is full: then it's reset and reused,
  `socket_new`.) Send it again, with the timer `tcp_write` uses for data.
- **SHUT_RD**: add `how`. What should happen to what arrives after a
  shutdown of our reading half? (Systems differ: look up what yours
  does.)
- **TIME_WAIT**: when we close first, the last ACK we send may be lost.
  Real TCPs keep the socket for a while (2 MSL) to send it again. Step 42
  skipped it: what does it cost, here?

## Next

Step 87: `fork`.
