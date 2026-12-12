# Step 41: UDP, sockets, and DNS

**Goal:** the network, for programs. A program opens a **socket**, a file
descriptor that talks to the network, and reads and writes it like a
file. Each write sends a **UDP datagram**; each read takes one. The first
program to use it asks a DNS server for a name's address:

```
hobby> host example.com
example.com has address 104.20.23.154
example.com has address 172.66.147.243
```

**Code:** [`src/net.hob`](../src/net.hob) (`udp_receive`, `udp_send`,
`net_socket_open`, `net_socket_read`, `net_socket_write`),
[`src/file.hob`](../src/file.hob) (`file_socket`, `KIND_SOCKET`),
[`src/network.s`](../src/network.s) (`socket_open`...),
[`src/syscall.s`](../src/syscall.s) (system call 16),
[`disk/std.hob`](../disk/std.hob) (`udp_connect`, `udp_listen`,
`parse_ip`, `print_ip`), [`user/host.hob`](../user/host.hob),
[`user/udp.hob`](../user/udp.hob), [`tests/net.py`](../tests/net.py)
(Since step 42, `host`'s asking is in a library, [`disk/dns.hob`](../disk/dns.hob),
which `get` uses too.)

## What you'll see

`host` asks QEMU's DNS server, 10.0.2.3, which asks your computer's. (If
your computer has no Internet, it says "no answer", after three tries.)

```
hobby> host hobby.invalid
host: hobby.invalid: no such name
[exited with code 1]
```

`udp` sends each line you type in a datagram, and prints the answer.
With `-l`, it listens on a port instead: it prints each datagram that
arrives, and sends it back. To reach it from your computer, ask QEMU to
forward one of your computer's ports to hobby_os:

```
make run NETDEV=user,id=net0,hostfwd=udp:127.0.0.1:5555-:7
hobby> udp -l 7
Listening on port 7
```

Then, in another terminal (`nc` is netcat, on most Unix systems):

```
nc -u 127.0.0.1 5555
hello, hobby
hello, hobby
```

What you type goes to hobby_os, which prints it and sends it back.

## Ports

IP (step 40) takes a packet from one computer to another. But which
**program** on that computer is it for? UDP adds two numbers, **ports**:
the sender's and the receiver's. A program says "the datagrams for port
7 are mine", and gets them. A server waits on a port everyone knows
(DNS: 53, the web: 80); a client sends from any port, and the answer
comes back to it.

UDP's header is 8 bytes:

| Offset | Size | |
|---|---|---|
| 0 | 2 | from port |
| 2 | 2 | to port |
| 4 | 2 | length: header and data |
| 6 | 2 | checksum (0: none) |

And that's all: a **datagram** may be lost, or come twice, or after the
next one, and nobody says so. A program that cares asks again (as `host`
does). TCP (step 42) is the other way: it takes care of all that.

The checksum is the Internet checksum of step 40, over the datagram and a
**pseudo-header** that isn't sent: the two IP addresses, the protocol
(17) and the length. A datagram delivered to the wrong address is
caught, even if its own bytes are intact.

```
fn udp_pseudo(from: i64, to: i64, length: i64) -> i64 {
    return (from >> 16) + (from & 0xffff) + (to >> 16) + (to & 0xffff) + IP_UDP + length;
}
```

That's the sum `net_checksum` starts from. A checksum that comes out as 0
is sent as 0xffff, the same number for the Internet checksum (both are
"zero" in its arithmetic), since 0 means "none".

## Sockets

A **socket** is our end of a conversation. `net.hob` has 8, each:

```
struct Socket {
    protocol: i64,          // IP_UDP, or 0: a free socket
    local_port: i64,
    remote_ip: i64,         // 0: listening
    remote_port: i64,
    reply_ip: i64,          // listening: the last datagram's
    reply_port: i64,        // sender, whom write answers
    page: i64,              // SLOTS datagrams that arrived
    count: i64,
    first: i64,
}
```

Two kinds:

- **connected**: to one IP address and port. Its own port is the next
  of 49152, 49153... (the "ephemeral" ports, by convention). Only
  datagrams from there are taken.
- **listening**: on a port, for datagrams from anyone. Writing answers
  the sender of the last one read.

`udp_receive`, in the network card's interrupt, checks the length and the
checksum, finds the socket the datagram is for, and copies it into the
socket's page: two slots of 2 KiB, each `[length][from IP][from port][data]`.
Then `wakeup(socket)`. No socket for that port, or the two slots full:
the datagram is dropped. That's UDP.

`net_socket_read` takes the oldest one. If there's none, it sleeps. The
check and the sleep happen with interrupts off: a datagram arriving
between them would wake nobody, and we'd sleep for ever. (The "lost
wakeup", as with the keyboard in step 2.) `sleep_until` lets the
interrupt in once we're asleep.

How long does it sleep? A connected socket, 2 seconds at most, then
-15, "no answer": the answer to a question may never come, and a program
asking a server would hang. A listening socket waits for ever, like a
pipe; Ctrl-C stops it (proc_kill wakes it up, and it sees it was killed).

## A descriptor

For a program, a socket is a file descriptor: a File (step 35) of a new
kind, `KIND_SOCKET`, with the socket's number in it.

```
fn file_read(...) -> i64 {
    ...
    if f.kind == KIND_SOCKET {
        return socket_read(f.first, buf, n);
    }
```

`file_put` sends, and closing the last descriptor frees the socket. So a
program that's killed, or forgets, gives its port back: `file_close_all`
runs when it ends.

A new system call makes one:

```
16  socket   a0 = protocol (17: UDP), a1 = IP address (0: listen),
             a2 = port, a3 = local port      -> a descriptor, or < 0
```

`network.s` forwards it to `net.hob`, with `net_state`, or answers -16,
"no network", if there's no card. In `std.hob`:

```
fd: i64 = udp_connect(0x0a000203, 53);     // 10.0.2.3, port 53
_ = write(fd, question);
n: i64 = read(fd, answer[..]);             // -15: no answer in 2 s
_ = close(fd);
```

`udp_listen(port)` makes a listening one. New error codes, which
`error_text` knows: -15 no answer, -16 no network, -17 too big for a
packet (more than 1472 bytes: a datagram fits in one packet here, we
don't send fragments), -18 that port is taken.

Since everything is a descriptor, the shell's redirections work too:
`udp 10.0.2.2 7777 < lines.txt` sends a datagram per line of the file.

## DNS

Programs use names (example.com), IP uses numbers. A **DNS server**
knows which is which. The question, and the answer, are each one UDP
datagram, to port 53:

```
0   id: any number; the answer has the same one
2   flags: 0x0100 in the question ("recursion desired": find it for me);
    in the answer, 0x8000 ("an answer"), and in the last 4 bits, the
    result: 0 found, 3 no such name
4   4 counts: questions, answers, and two other kinds of records
12  the question: the name, then its type (1: an IPv4 address, "A")
    and its class (1: the Internet)
    the answers: a name, its type, class, ttl (how long it may be kept),
    the length of the data, and the data: for type A, 4 bytes
```

A name is written as **labels**, each after its length, and a 0 at the
end:

```
example.com  ->  7 e x a m p l e 3 c o m 0
```

In an answer, a name can be, or end with, a **pointer**: two bytes, 0xc0
and up, then the offset of the rest of the name in the datagram. The
answer's name is usually `c0 0c`: "the name at 12", the question's.
`print_name` follows pointers (at most 20: a pointer to itself would go
on for ever). An answer can also be a **CNAME**, type 5: "this name is
another name for that one", followed by that one's address:

```
hobby> host www.github.com
www.github.com is another name for github.com
github.com has address 140.82.113.3
```

`host` sends the question, and waits 2 seconds for the answer: it asks
three times before giving up. An answer with another id is ignored: an
answer to an earlier question, arriving late.

QEMU's DNS server at 10.0.2.3 asks your computer's, which asks others: a
DNS server that doesn't know a name asks one that knows who knows it,
from the root servers down: `.com`, then `example.com`'s own servers.

## Testing

`tests/net.py`, on QEMU's network, with servers on this computer, which
hobby_os reaches as 10.0.2.2:

- a DNS server made in Python: `host hobby.test 10.0.2.2 <port>` and its
  two addresses, the question byte by byte, a CNAME with pointers, a
  name it doesn't know, and one whose first question it ignores (`host`
  must ask again);
- an echo server that answers in capitals: `udp 10.0.2.2 <port> <
  lines.txt`, and a port where nobody answers;
- `udp -l 7`, reached through a forwarded port, twice: the port is given
  back when it's stopped. Two listening on port 7: "that port is taken".

On the test's own network, which sees every frame: datagrams to `udp -l
7`, a good one (the answer's ports, length and checksum are checked), a
damaged one, one shorter than its length, one for port 8, and one
without a checksum. And `udp 10.0.2.8 7777`, which the test answers: its
datagrams are checked, from a port of 49152 or more.

## The cost

| | |
|---|---|
| `net.hob` | 672 → 909 lines |
| the kernel | 81,952 → 86,048 bytes |
| `host`, `udp` | 227 and 94 lines of Hob |

## Try it

```
hobby> host example.com
hobby> host www.github.com
hobby> host example.com 10.0.2.3
hobby> udp -l 7
```

and `make run NETDEV=user,id=net0,hostfwd=udp:127.0.0.1:5555-:7`, then
`nc -u 127.0.0.1 5555` on your computer.

### Exercises

- **Who sent it?** A listening socket knows who sent each datagram, but
  `read` can't say. Add a system call `recvfrom(fd, buf, size, from)`
  that writes the sender's address and port at `from`.
- **Timeouts**: 2 seconds is fixed in the kernel. Let a program choose:
  a system call to set a socket's timeout.
- **A DNS server**: a program that listens on port 53 and answers
  questions about names written in a file. Ask it with `host name
  10.0.2.15` from hobby_os itself... can a datagram to ourselves work?
  (Where does `ip_send` send it?)
- **Broadcast**: datagrams to 255.255.255.255 reach everyone on the
  network. That's how DHCP asks for an address when you don't have one
  yet. What would it take to ask QEMU's DHCP server for 10.0.2.15
  instead of knowing it?
- **More slots**: a listening socket keeps 2 datagrams. Send it 10 at
  once from your computer: how many get there?

## Next

TCP: connections, where nothing is lost or out of order. And a web page.
