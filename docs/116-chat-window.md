# Step 116: a chat window, and talking to ourselves

**Goal:** the chat server of step 89, in a window. `chat` runs in a
Terminal; Start, Programs, Chat opens a window, `talk`, that connects to
it, shows what's said, and says what you type. Its field at the bottom:
type, Enter. The server's commands work: `/nick alice`, `/who`, `/quit`.

```
  ┌ Chat ─────────────────────────────────┐
  │ * Connecting...                       │
  │ * Connected                           │
  │ Welcome, guest1. Nobody else is here. │
  │ Commands: /nick name, /who, /quit     │
  │ you: hello there                      │   ← yours, in blue
  │ * guest1 is now alice                 │
  │ server: hi from the console           │
  │───────────────────────────────────────│
  │ |                                     │   ← what you type
  └───────────────────────────────────────┘
```

Until now, the server and its clients were on different computers: chat
on hobby_os, `nc` on yours, through a port QEMU forwards (step 89). A
window on the same hobby_os needs one more thing first.

## Loopback

A program that connects to its own computer's address, 10.0.2.15, sends
a SYN to... itself. Until now, it went to the card, like any packet. The
card puts it on the network, where nobody answers for 10.0.2.15: we're
the ones who would, and we never see it. (Worse: first, ARP asks "who has
10.0.2.15?", and we don't answer our own question.)

Every system has a shortcut for this: a packet for one of our own
addresses never leaves; the kernel receives it at once, as if it had
come in. And a name for "this computer", whatever its address:
127.0.0.1, `localhost`. Unix gives it a network card of its own, `lo`,
the loopback interface: hence the name.

In `src/net.hob`:

- `net_socket_open`: 127.x.x.x is our address (so a socket opened for
  127.0.0.1 and the answers, which come from 10.0.2.15, match);
- `ip_send` and `net_route`: to ourselves, no ARP: our own card's MAC;
- `ip_send_to`, at the end, where the packet is ready: to ourselves, not
  `net_send_frame`, but `loop_back`.

```
fn loop_back(n: *Net, p: []const u8) -> bool {
    if n.loop_count == LOOPS {
        return false;                   // full: lost
    }
    k: i64 = (n.loop_first + n.loop_count) % LOOPS;
    ...copy p into n.loops[k]...
    n.loop_count += 1;
    if n.looping {
        return true;                    // the call below receives it
    }
    n.looping = true;
    while n.loop_count > 0 {
        first: i64 = n.loop_first;
        ip_receive(n, n.mac[..], n.loops[first][0..n.loop_lens[first]]);
        n.loop_first = (first + 1) % LOOPS;
        n.loop_count -= 1;
    }
    n.looping = false;
    return true;
}
```

Receiving a packet can send another: a SYN is answered by a SYN ACK, to
ourselves again, which is answered by an ACK... If `loop_back` received
each one at once, `ip_receive` would call `ip_send_to`, which would call
`ip_receive`, inside the first: the packet buffer (`n.packet`) and the
segment buffer would be written while they're still read. So packets to
ourselves wait in a ring of 8, and only the first call receives them,
one after the other. When `tcp_connect` sends its SYN, the whole
handshake has happened by the time `tcp_output` returns.

The ring full: the packet is lost, as on a real network, and TCP sends
it again (step 42). UDP and ping work to ourselves as they do to anyone:
`ping 10.0.2.15` answers.

### What loopback found

TCP did not, at first. The window connected, the server's welcome
arrived, and 15 seconds later the connection broke: "guest1 left". 15
seconds is 1 + 2 + 4 + 8, TCP's waits before it gives up (step 42):
the server's data was never acknowledged. Yet the window had received
it, and answered.

`tcp_write` sent a segment, then counted it as sent:

```
_ = tcp_output(n, s, TCP_ACK | TCP_PSH, s.snd_nxt, data[at..at + count]);
s.snd_nxt = seq_add(s.snd_nxt, count);
```

Over a network, the ACK comes back much later, from the interrupt. Over
the loopback, it comes back *inside* `tcp_output`: before `snd_nxt` has
moved. It acknowledges bytes that, as far as the socket knows, were
never sent: `tcp_segment` ignores such an ACK, as it should. So the
data was sent again, and again, and the ACKs ignored each time.

The fix is the order: first the socket's state, then the segment.

```
seq: i64 = s.snd_nxt;
s.snd_nxt = seq_add(seq, count);
_ = tcp_output(n, s, TCP_ACK | TCP_PSH, seq, data[at..at + count]);
```

`tcp_fin` had the same order (its FIN's ACK would be ignored, and the
state changed too late): fixed too. And `tcp_write` sleeps for an ACK
only if it hasn't come already: else each write to ourselves waited a
whole second for an ACK that had arrived before the sleep.

Sending first and counting after only worked because the network is
slow. The loopback is as fast as it gets: what's usually far apart
happens at once, and orders that were never seen happen every time. A
good way to find them.

## talk

talk is a window program (step 100) and a network client (step 79),
with one loop, as chat itself and the Terminal have: `poll` on two
descriptors, desk's messages and the connection.

```
fds[0] = STDIN;                 // desk's messages
fds[1] = server;                // the server's bytes
ready: i64 = poll(fds[0..count], -1);
if ready & 2 != 0 {
    heard();                    // bytes: lines, shown
}
if ready & 1 != 0 {
    m: Message = window_next(); // a key, a new size, the close button
    ...
}
```

- `heard` reads what came, and cuts it into lines at each `\n`: what's
  after the last one waits in `partial` for the rest. `read` returning 0
  is the server's end: "The server closed the connection".
- A key in the field; Enter writes the line and a `\n`. The server sends
  a line to everyone but who said it, so talk shows yours itself, as
  `you: ...`, in blue.
- The lines: the last 100, in a ring; the window shows the last ones
  that fit, its size's.

`talk 10.0.2.2 7000` talks to another server: the address and port are
its arguments. Without them, 127.0.0.1, port 7000. If nobody listens
there, the connection is refused (RST, at once, through the loopback),
and talk says to start chat first.

The connection is made before the loop: if the other computer doesn't
answer, `tcp_connect` waits up to 7 seconds, and talk with it. desk asks
it if it's there each second (step 109), and after 5, says it's not
responding. A connection made in the background, with poll, is an
exercise.

## Tests

- `tests/net.py`: `ping 10.0.2.15`: an answer, from ourselves; and the
  TCP tests of steps 42 to 89, unchanged, with the new order.
- `tests/screen.py`, `test_chat_window`: `chat` in a Terminal; Start,
  Programs, Chat: Connected, the server's welcome; the Terminal shows
  `* guest1 joined`. "hello there" and `/nick alice`, typed in the
  window: shown there in blue, in the Terminal as chat's console prints
  them. A line typed on chat's console: in the window, `server: ...`.
  Ctrl-C stops chat: "The server closed the connection"; a line typed
  then: "Not connected".

## Exercises

- **Who's who**: talk could keep your name (from the server's
  `Welcome, guest1.` and from `/nick`), and show `alice: ...` for your
  lines.
- **Scrolling back**: 100 lines are kept, the last ones shown: a scroll
  bar, or the wheel, as in the Terminal (step 111).
- **Connecting in the background**: a socket that connects without
  waiting, and poll says when it's done. (Unix: `O_NONBLOCK`, then
  `connect` says EINPROGRESS.)
- **Several servers**: a talk window per server, chosen with a dialog.
