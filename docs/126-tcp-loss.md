# Step 126: TCP when packets are lost

**Goal:** a file crosses a network that loses packets, whole, and without
long waits.

Since step 42, hobby_os's TCP sent a segment again when its ACK didn't
come. That was the minimum. To see how well it does, step 125 gave us two
hobby_os on one network, and this step puts a relay between them: a few
lines of Python, in `tests/net.py`, that pass each frame from one
machine to the other, and lose TCP frames now and then, at random. B runs
`serve`, A runs

```
hobby> get http://10.0.2.16/random.bin > random.got
hobby> cmp random.got random.bin
the same (100000 bytes)
```

100,000 bytes, about 70 full segments, on our 2 hobby_os:

| TCP frames lost | step 125 | step 126 |
|---|---|---|
| none | 1.8 s | 0.2 to 0.6 s |
| 1 in 10 | 8.2 s | 1.7 to 2.1 s |
| 1 in 5 | 7.9 s, 9.0 s, and one that never ended | 1.4 to 7.1 s |

(The times vary from run to run: the relay draws which frames to lose
from a seeded generator, but the machines' timing decides which frame
gets which draw.)

The run that never ended is the first thing to fix.

## A FIN that was lost

After the last bytes, serve closes the connection: FIN. If the FIN is
lost, get never learns that the page is over, and waits, for ever.

Every segment step 42 sent again was sent by a program's own system call,
while the program waited: `write` waited for its data's ACKs, `connect`
for its SYN's answer. Nobody waits for a FIN's ACK: `close` returns at
once, and the program may be gone. Nor for a SYN ACK's: `accept` waits
for any connection, not this one. If the client's ACK of our SYN ACK is
lost, and the client waits for us to speak first, both wait.

So the network has a timer now. Each tenth tick of the boot hart's timer
(every 100 ms), `timer.s` calls `net_timer` (network.s), which calls
`net_tick` (net.hob):

```
for each TCP socket whose timer is due:
    SYN ACK not acknowledged, or FIN not acknowledged?
        send it again; wait twice as long next time
        6 times in vain (200 ms ... 6400 ms): reset the connection
    else: its timer stops
```

`tcp_fin` and `tcp_new_connection` start the socket's timer, 200 ms. It
runs in the timer's interrupt, with the kernel lock: like `net_interrupt`,
the card's, which TCP's code already ran in.

## A segment after a hole

The relay loses segment 3 of 10. Segments 4 to 10 arrive. Step 42's
receiver took only the segment it expected next, so it dropped 4 to 10,
and acknowledged 2 each time. The sender sent 3 to 10 again: 8 segments
for 1 lost.

Now `tcp_keep_ahead` keeps them. The socket's buffer is a ring: the bytes
not read yet start at `first`, `count` of them. The byte numbered
`rcv_nxt` (the next one expected) goes at `first + count`. Byte
`rcv_nxt + gap` goes `gap` places further, whether or not the bytes in
the gap have arrived:

```
buffer:  [ not read yet ][  hole  ][ 4 to 10, kept ]
          first          ^ rcv_nxt ^ ahead_seq
```

`ahead_seq` and `ahead_len` say where the kept stretch starts and how
long it is. When segment 3 comes, it fills the hole, and
`tcp_join_ahead` counts the kept bytes in: `count` and `rcv_nxt` jump
past segment 10. They were in the buffer already, where they belong.
The ACK says "all to 10" at once.

Reading doesn't move a kept byte's place either: `first` grows by what
was read, and `count` shrinks by as much. One stretch is kept. A segment
after a second hole is still dropped. TCP's SACK option (RFC 2018) can
tell the sender about several stretches. We don't send it.

## Three times the same ACK

While 3 is missing, each of 4, 5 and 6 makes the receiver say again "I
want 3": a *duplicate* ACK. The sender used to wait for 3's ACK until
its time ran out. Now 3 duplicate ACKs mean 3 is lost. `tcp_acknowledged`
counts them, and at the third, `write` sends 3 again at once. This is
*fast retransmit* (RFC 5681). Why three: networks sometimes swap two
packets, and an ACK or two may come from a swap.

When fewer segments are out, fewer duplicates can come back. With 3 out
and the first one lost, there are 2 at most. So the count needed is one
less than the segments out, up to 3 (RFC 5827). Without that, a socket's
window of 4 KiB, under 3 full segments, never got to 3.

A duplicate is the same ACK *with the same window*. Otherwise, it's news
of the window. While the receiver's program reads, its window grows, and
each ACK says so. A first version of this step counted those as
duplicates too, and resent segments that weren't lost. Two changes fixed
it:

- after a hole, the receiver keeps the end of its window where it was
  (`rcv_right` in `tcp_output`), so its duplicates really are the same
  ACK;
- an ACK with window 0 isn't a duplicate: the receiver took nothing,
  lost or not.

## After a wait: one segment

When the time does run out, step 42 sent everything again from the
first segment not acknowledged ("go-back-N"). Now the receiver may have
kept the rest. So `write` sends that one segment, alone, and waits: its
ACK says how much arrived, and sending goes on from there. In the tests,
it says "all 10".

## How long to wait

The wait was 200 ms, then 400, 800... The relay's round trip is about
1 ms. Each loss without duplicates (the last segment of a `write`, or
its ACK) cost 200 times a round trip. At 1 loss in 5, a segment lost
twice in a row cost 600 ms.

TCP measures instead (RFC 6298, after Van Jacobson, 1988). `write` notes
when it sends a new segment, and `tcp_timed`, when its ACK comes, how
long it took: the RTT, round trip time. Then:

```
srtt    = 7/8 srtt + 1/8 rtt                 smoothed
rttvar  = 3/4 rttvar + 1/4 |srtt - rtt|      how much it varies
timeout = srtt + 4 rttvar                    at least 50 ms, at most 6400
```

Before the first measure the timeout is still 200 ms. A segment sent
twice isn't measured: which of the two did its ACK answer? (Karn's
algorithm.) Each socket has its own timeout. `net` shows them:

```
Sockets
  TCP 10.0.2.16:80 LISTEN
  TCP 10.0.2.16:80 10.0.2.15:49152 ESTABLISHED (RTT 3.416 ms, timeout 50 ms)
```

Why at least 50 ms: a timeout of 5 ms would fire at every hiccup of a
busy machine, and send again what wasn't lost. Linux keeps 200 ms.

`write` gives up as before, after a wait of 6400 ms in vain. From 50 ms,
that's 8 tries, not 6.

## A bigger window

The socket's buffer is 16 KiB, not 4: the window, what the sender may
send before an ACK. On a network that loses nothing, 4 KiB meant 3
segments, then waiting for an ACK. That's where most of the time with
no loss went: from 1.8 s to 0.2 s.

Even with no loss, `net` on the receiving machine now says some segments
were kept after a hole. The relay lost nothing, so the frames were lost
somewhere between the relay and TCP. The likely place is the receiving
machine: its card has 16 receive buffers (virtio.hob), and a burst of 11
segments can find them full while the kernel is busy elsewhere with
interrupts off. Wherever it happens, TCP repairs it the same way.

## What it still doesn't do

**Slow down.** Real TCP takes a loss as a sign that the network is
full, and sends less for a while: the congestion window (RFC 5681). Ours
resends at the same pace. Between two machines and a relay that loses
at random, that's harmless. On a shared network it is rude.

**Let `write` go before the ACKs.** `write` returns once everything is
acknowledged, so a program's `write` of 4 KiB (serve's) puts 3 segments
on the network, then waits. A send buffer in the socket would let it
return as soon as the bytes are copied, with the timer resending.

## Counted

`net` counts segments sent again, those after duplicate ACKs, and
segments kept after a hole:

```
Frames   105 sent, 82 received (0 ignored)
TCP      23 sent again (5 after duplicate ACKs), 0 kept after a hole
```

## Tests

`tests/net.py`:

- **Two hobby_os through a relay that loses 1 TCP frame in 10**
  (`LossyRelay`, which also answers both machines' `dhcp`: the second,
  with another MAC, gets 10.0.2.16). 100,000 random bytes, served by
  one and fetched by the other, arrive the same, and the server's `net`
  counts segments sent again.
- **serve, with this script as the client** (`our_tcp_losses`):
  - a SYN ACK not acknowledged: the timer sends it again (0.1 to 1.5 s
    later);
  - the page, then FIN, not acknowledged: the timer sends FIN again;
  - a page in segments of 100 bytes (our MSS), 10 at a time (our
    window). Its first round trip is made to take 120 ms, so the timeout
    is about 360 ms;
  - the first segment "lost": after 2 duplicate ACKs, nothing; after
    the third, that segment, at once, and alone. Then the ACK for all
    10: the next 10 come, nothing sent again;
  - none of those acknowledged: after more than 0.3 s (not 0.2), the
    first one again, alone. Its ACK says all 10 arrived, and sending
    goes on from the eleventh.
- get, from step 42's test: data after a hole, then the hole's segment:
  the ACK covers both.

One more, outside the network: `tests/rebuild.py` opened the Editor
and typed a file name at once into its Open window. Under a busy
machine the window wasn't there yet, and the keys went nowhere. The
test now waits for the Editor's title, and a moment after Ctrl-O.

## Exercises

- Send SACK: tell the sender which stretches after the hole arrived.
  Keep several stretches.
- Add the congestion window: halve it on a loss, grow it by a segment
  each round trip.
- Give the socket a send buffer, so that `write` returns at once. Who
  sends again then? The timer.
