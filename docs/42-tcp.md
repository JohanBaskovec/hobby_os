# Step 42: TCP, and a web page

**Goal:** **connections**: streams of bytes between two programs, on two
computers, where nothing is lost, nothing comes twice, and everything
arrives in order, over a network that promises none of that. With them,
the web: `get` fetches a page from a web server, and `serve` is one. Your
browser can read hobby_os's disk.

```
hobby> serve
Serving the files here on port 80
GET / 200 (886 bytes)
GET /hello.txt 200 (67 bytes)
```

**Code:** [`src/net.hob`](../src/net.hob) (the TCP section:
`tcp_receive`, `tcp_segment`, `tcp_connect`, `tcp_write`, `tcp_read`,
`net_socket_accept`, `net_socket_close`),
[`src/file.hob`](../src/file.hob) (`file_accept`),
[`src/syscall.s`](../src/syscall.s) (system call 17),
[`disk/std.hob`](../disk/std.hob) (`tcp_connect`, `tcp_listen`,
`accept`), [`disk/dns.hob`](../disk/dns.hob),
[`user/get.hob`](../user/get.hob), [`user/serve.hob`](../user/serve.hob),
[`disk/index.html`](../disk/index.html), [`tests/net.py`](../tests/net.py)

## What you'll see

Start a web server on your computer, in a folder with a file or two:

```
python3 -m http.server 8000
```

hobby_os reaches your computer as 10.0.2.2, QEMU's router:

```
hobby> get 10.0.2.2:8000/notes.txt
...the file...
hobby> get -h 10.0.2.2:8000/nope.txt
HTTP/1.0 404 File not found
Server: SimpleHTTP/0.6 Python/3.13.18
...
get: 10.0.2.2: 404 File not found
[exited with code 1]
hobby> get 10.0.2.2:9/
get: 10.0.2.2: connection refused
[exited with code 1]
```

`get example.com` asks the DNS server for the address first (with
`dns.hob`, the code of step 41's `host`, now a library), if your computer
can reach the web.

The other way round: forward a port of your computer to hobby_os's 80,

```
make run NETDEV=user,id=net0,hostfwd=tcp:127.0.0.1:8080-:80
hobby> serve
```

and open <http://localhost:8080/> in your browser: hobby_os's
`index.html`, and links to files on its disk.

## What TCP adds

IP packets can be lost, duplicated, damaged (the checksums catch that:
the packet is dropped, so: lost) or overtaken by later ones. TCP turns
that into a reliable stream with one idea: **number every byte**. Each
segment says the number of its first byte (its **sequence number**), and
the receiver answers with an **acknowledgment**: the number of the next
byte it expects, meaning "I have everything before it". What isn't
acknowledged in time is sent again.

```
us   --- seq 1000, "GET / H" ------->   them
us   <-- ack 1007 -------------------   them      got 1000 to 1006
us   --- seq 1007, "TTP/1.0" --X          (lost)
     (no ack 1014 in time: again)
us   --- seq 1007, "TTP/1.0" ------->
us   <-- ack 1014 -------------------
```

A segment that arrives early (after a lost one) can't be used yet: we
drop it and acknowledge what we have, again. The sender will send the
lost one, and the rest, again. (Real TCPs keep early segments; it's an
exercise.) A duplicate, already acknowledged, is acknowledged again and
dropped.

Each side also says, in every segment, how many more bytes it can take:
its **window**: the room left in its buffer. The sender never sends more
than that past the last acknowledged byte. A slow reader slows the sender
down. Our window is what's free in the socket's 4 KiB buffer.

And each side says, in its first segment, the biggest segment it takes:
the **MSS**, maximum segment size. Ours is 1460: 1500 bytes of Ethernet
data, less IP's 20 and TCP's 20.

The header, 20 bytes:

| Offset | Size | |
|---|---|---|
| 0 | 2 | from port |
| 2 | 2 | to port |
| 4 | 4 | sequence number |
| 8 | 4 | acknowledgment number |
| 12 | 1 | header length, in 4-byte words, in the top 4 bits |
| 13 | 1 | flags: FIN 1, SYN 2, RST 4, PSH 8, ACK 16 |
| 14 | 2 | window |
| 16 | 2 | checksum: as UDP's (pseudo-header, protocol 6) |
| 18 | 2 | urgent pointer: 0 |
| 20 | ... | options: MSS (2, 4, then 2 bytes), in a SYN |

Sequence numbers are 32 bits, and wrap around: after 0xffffffff comes 0.
So "a is before b" is: `(b - a) & 0xffffffff < 0x80000000`, b is less than
2 GiB ahead (`seq_le`).

## Opening and closing

A connection starts with the **three-way handshake**. Each side picks a
first sequence number, and the SYN flag, which counts as a byte, gets
acknowledged:

```
us  --- SYN, seq x ----------------------->  them     (SYN_SENT)
us  <-- SYN ACK, seq y, ack x+1 -----------  them
us  --- ACK, seq x+1, ack y+1 ------------>  them     (ESTABLISHED)
```

Why not start at 0? A late segment of an old connection between the same
two ports could be taken as part of the new one. Our first number comes
from the clock (`tcp_first_seq`). (Real systems add a secret to it:
numbers someone can guess let them make segments that look like ours.)

Each side closes its direction with **FIN**, also a byte, acknowledged:
"I have nothing more to send". The other side can still send, until it
sends its own FIN.

Each end of a connection goes through **states**:

```
connect:   SYN_SENT ----------------> ESTABLISHED
listen:    LISTEN: each SYN makes a new socket, SYN_RECEIVED -> ESTABLISHED

ESTABLISHED, we close first:  FIN_WAIT_1 -> FIN_WAIT_2 -> (free)
                                    \--> CLOSING (both at once) --/
ESTABLISHED, they close first: CLOSE_WAIT -> (we close) LAST_ACK -> (free)
```

`net` shows them:

```
hobby> serve &
hobby> net
...
Sockets
  TCP 10.0.2.15:80 LISTEN
```

And **RST**, reset: "no such connection". A SYN to a port where nobody
listens gets one: that's "connection refused". A segment for a
connection that doesn't exist (any more) gets one too.

## Our simplifications

A real TCP has **timers**: when a segment isn't acknowledged in time,
the kernel sends it again, whatever the program is doing. For that it
keeps a copy of everything sent and not yet acknowledged. Ours does
without both:

- **`write` doesn't return until everything is acknowledged.** So the
  data is still in the program's memory, and `tcp_write` itself sends it
  again, when it wakes up at its deadline without progress: from the
  first unacknowledged byte, waiting twice as long each time (200 ms,
  400, 800...). After 6 tries, the connection is declared dead: RST, and
  -15. Real TCP measures the round trip time to pick its deadline.
- **`connect` sends its SYN again itself**, after 1 s, 2 s, 4 s.
- **Closing** sends FIN and returns at once. The socket stays, an
  **orphan**, until the other side has acknowledged our FIN and sent its
  own: the interrupt frees it then. A lost FIN isn't sent again: when
  sockets run out, an orphan is reset and reused.
- **TIME_WAIT**: after both FINs, a real TCP keeps the connection for a
  few minutes, to acknowledge the other side's FIN again if our ACK was
  lost, and so that late segments don't land in a new connection
  between the same ports. We free it at once.

What runs where: the card's interrupt receives every segment
(`tcp_receive`). It stores data, updates what's acknowledged, answers
with ACKs, SYN ACKs and RSTs, and wakes up whoever waits. It never
sleeps. Everything that waits, `connect`, `read`, `write`, `accept`, runs
in the program's system call, and sleeps on the socket.

One more thing the interrupt does: make sockets, for new connections to
a listening one. So sockets can't use `page_alloc` any more: the
interrupt could arrive while a program is in the middle of `page_alloc`,
with the free list half changed. Each socket now has its 4 KiB buffer
inside `net.hob`'s state (UDP's two datagram slots too): 8 sockets, 33
KiB. And `n.segment`, where segments are built, is only touched with
interrupts off.

The segment's MAC address is looked up once, when the connection starts
(the SYN's card, or ARP), and kept in the socket. So the interrupt can
answer, and `write` never sleeps for ARP.

## Accepting connections

A server listens on a port, and takes each connection with a new system
call:

```
17  accept   a0 = fd (a listening TCP socket)   -> a new descriptor, or < 0
```

When a SYN arrives for the listening socket, the interrupt makes a new
socket, in SYN_RECEIVED, with `parent` set to the listener, and answers
SYN ACK. When the handshake's ACK arrives, it's ESTABLISHED, and the
listener is woken up. `net_socket_accept` waits for such a socket, and
gives it to the program: a new descriptor, read and written like any
other.

```
server: i64 = tcp_listen(80);
while true {
    fd: i64 = accept(server);
    ...read the request, write the answer...
    _ = close(fd);
}
```

## HTTP

The web's protocol is text over a TCP connection, to port 80. `get`
sends a **request**:

```
GET /notes.txt HTTP/1.0
Host: 10.0.2.2
User-Agent: hobby_os

```

Lines end with `\r\n`, and an empty line ends the request. The server
answers with a status line, headers, an empty line, and the page:

```
HTTP/1.0 200 OK
Content-Type: text/plain

...the page...
```

With HTTP/1.0, the server then closes the connection: `read` returns 0,
that's the end of the page. (HTTP/1.1 keeps the connection open for the
next request, and says how long the page is, or sends it in chunks: more
work for `get`.)

The answer comes in pieces, of any size: TCP is a stream, it doesn't
keep `write`s apart. The empty line can be cut in two. So `get` looks
for `\r\n\r\n` a byte at a time, counting how much of it it has seen:

```
if c == "\r\n\r\n"[matched] {
    matched += 1;
} else if c == '\r' {
    matched = 1;
} else {
    matched = 0;
}
```

`serve` reads the request the same way, takes the path from its first
line, and sends that file from the current folder (`/` is `index.html`),
or "404 Not Found". It refuses paths with `..`, which would go up, out of
the folder it serves. One connection at a time: a second browser waits
until the first is served. (An exercise: a process per connection.)

`https://` won't work: it's TCP plus encryption (TLS), a whole other
step.

## Testing

`tests/net.py`, on QEMU's network:

- a web server on this computer (Python's `http.server`): `get` fetches
  a small file and a 100 KB one (about 70 segments), a missing one with
  `-h` (the headers, then the status as an error), and a port where
  nobody listens: "connection refused";
- `serve`, through a forwarded port, fetched with Python's `urllib`:
  `index.html`, `hello.txt`, the 100 KB file, a 404, a `..` (400) and a
  POST (405), and the lines it prints. A second `serve`: "that port is
  taken". `net` shows the listening socket.

On the test's own network, Python plays TCP's other end, a segment at a
time, and checks every segment hobby_os sends:

- as `get`'s server: it ignores the first SYN (the second comes a second
  later), answers with a window of 30 bytes (the request comes in pieces
  of 30), doesn't acknowledge the first piece (it comes again), sends
  the page's two pieces in the wrong order (the second is acknowledged as
  missing the first), then FIN. `get` prints the page, closes, and the
  socket is freed. And a RST for a SYN: "connection refused".
- as `serve`'s client: a SYN for port 81 (RST), a SYN for 80 (SYN ACK,
  MSS 1460, window 4096), the same SYN again (the same SYN ACK), a
  damaged request (nothing), the request, and a window of 50 bytes: the
  answer comes in pieces of 50 at most, then FIN.

## The cost

| | |
|---|---|
| `net.hob` | 909 → 1,631 lines |
| the kernel | 86,048 → 106,528 bytes |
| `get`, `serve`, `dns.hob` | 169, 190 and 177 lines of Hob |

## Try it

```
python3 -m http.server 8000        (on your computer, in some folder)
hobby> get 10.0.2.2:8000/
hobby> get example.com
```

```
make run NETDEV=user,id=net0,hostfwd=tcp:127.0.0.1:8080-:80
hobby> serve
```

then <http://localhost:8080/> in your browser. Edit `index.html` with
`edit index.html`, and reload.

### Exercises

- **Keep early segments**: when a segment arrives after a lost one, keep
  it, and acknowledge it with the lost one, once that arrives. How much
  does it save, on a network that loses one segment in ten? (The test
  network can lose them on purpose.)
- **A process per connection**: `serve` serves one browser at a time.
  Let it start a copy of itself for each connection.
- **Content-Length and HTTP/1.1**: say how long the page is, and keep
  the connection for the next request.
- **Timers**: send FIN again when it isn't acknowledged, and keep
  connections in TIME_WAIT. What does the kernel need, that runs without
  a program?
- **A chat**: `chat -l 7000` on one hobby_os, `chat 10.0.2.2 7000` on
  another (two QEMUs, one forwarding its port), and both type.
- **Measure**: how fast does `get` fetch a 1 MB file from your computer?
  Which costs the most: waiting for ACKs, or copying?

## Next

The networking arc is done: frames, ARP, IP, ping, UDP, DNS, TCP, and the
web, in a few thousand lines of Hob. hobby_os talks to the world.
