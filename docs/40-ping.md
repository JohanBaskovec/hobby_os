# Step 40: IP and ping

**Goal:** **IP** packets, which can go from any computer to any other,
across networks, through routers. And the first thing everyone does with
them:

```
hobby> ping 10.0.2.2
reply from 10.0.2.2: seq 1, ttl 255, 18.413 ms
reply from 10.0.2.2: seq 2, ttl 255, 0.286 ms
reply from 10.0.2.2: seq 3, ttl 255, 0.156 ms
reply from 10.0.2.2: seq 4, ttl 255, 0.190 ms
4 sent, 4 received
```

hobby_os answers pings too.

**Code:** [`src/net.hob`](../src/net.hob) (`ip_receive`, `ip_send`,
`net_checksum`, `icmp_receive`, `ping_command`),
[`src/network.s`](../src/network.s) (`time_us`),
[`tests/net.py`](../tests/net.py)

## What you'll see

```
hobby> ping 10.0.2.3 2
reply from 10.0.2.3: seq 1, ttl 255, 16.888 ms
reply from 10.0.2.3: seq 2, ttl 255, 0.177 ms
2 sent, 2 received
hobby> ping 10.0.2.99 1
seq 1: can't send it (no answer to ARP)
1 sent, 0 received
```

The first reply is slow because the first ping waits for ARP's answer
(step 39) before it can leave. The next ones go straight to the cached
MAC address: a fifth of a millisecond to QEMU's router and back.

## Ethernet isn't enough

Ethernet frames reach the cards of one network: the ones a broadcast
reaches. To go further, a frame goes to a **router**, a computer on two
networks (or more), which sends the data on, in a new frame, on the
other network. And so on, router after router, to the other side of the
world.

What travels from router to router is an **IP packet**: data, behind a
header that says where it comes from and where it goes, as IP addresses.
The frames around it change at each router; the packet doesn't (almost).

```
frame:  [ Ethernet header: MACs ][ IP header: IPs ][ data ]
                                  \_______ the packet _______/
```

## IP's header

20 bytes (more with options, which we don't send, and skip when we
receive):

| Offset | Size | |
|---|---|---|
| 0 | 1 | version (4) and header length, in 4-byte words (5) |
| 1 | 1 | type of service: 0 |
| 2 | 2 | total length: header and data |
| 4 | 2 | identification: a number per packet |
| 6 | 2 | flags and fragment offset: "don't fragment" (0x4000) |
| 8 | 1 | time to live: 64 |
| 9 | 1 | protocol: 1 ICMP, 17 UDP, 6 TCP |
| 10 | 2 | the header's checksum |
| 12 | 4 | from |
| 16 | 4 | to |

The **time to live** goes down by one at each router, and a router drops a
packet at 0. A packet lost in a loop between routers doesn't go round
for ever. QEMU's router answers with a TTL of 255: it's the first and
only router.

**Fragments**: a router can cut a packet that's too big for the next
network into pieces, to be put back together by the receiver. We send
with "don't fragment", and we ignore fragments: putting them together
is an exercise.

## The checksum

The header has a **checksum**, to catch damage along the way: the header
seen as 16-bit numbers, added up, with what overflows past 16 bits added
back in at the bottom, then every bit flipped:

```
fn net_checksum(b: []const u8, start: i64) -> i64 {
    sum: i64 = start;
    ...add each 16-bit number of b...
    while sum >> 16 != 0 {
        sum = (sum & 0xffff) + (sum >> 16);
    }
    return ~sum & 0xffff;
}
```

To send, compute it with the checksum field at 0, and put it there. To
check, compute it over the whole header, checksum included: a good
header gives 0. This is the **Internet checksum**: it's not strong (swap
two 16-bit numbers and it doesn't see it), but it's quick. Ethernet has a
stronger one of its own, done by the card. ICMP, UDP and TCP use the
same function for their own data.

## Receiving

`net_receive` hands frames of type 0x0800 to `ip_receive`, which drops:

- what isn't IPv4, or is too short, or whose lengths don't fit;
- a bad checksum;
- fragments;
- packets for someone else: neither 10.0.2.15 nor 255.255.255.255 (to
  everyone on the network).

The rest goes on according to its protocol: ICMP for now. The data ends
where the total length says, not at the end of the frame: a short packet
comes in a frame padded up to 60 bytes.

## Sending: which card?

`ip_send(n, to, protocol, data)` needs a MAC address for the frame. If
`to` is on our network, it's `to`'s card. Otherwise it's the
**gateway**'s: the router. Which addresses are "on our network"? Those
with the same first bits as ours, as the **netmask** says:

```
10.0.2.15 & 255.255.255.0 = 10.0.2.0
10.0.2.2  & 255.255.255.0 = 10.0.2.0     the same: here
8.8.8.8   & 255.255.255.0 = 8.8.8.0      not: through 10.0.2.2
```

Then ARP (step 39) for that card, which may sleep, and `ip_send_to` makes
the header and sends the frame.

From the interrupt handler, answering a ping, we can't sleep for ARP, and
we don't need it: we answer to the card the request came from.
`ip_send_to` takes that MAC address. It builds the packet in `n.packet`,
with interrupts off, as `net_send_frame` does with `n.frame`.

## ICMP and ping

**ICMP** is IP's own messages: "unreachable", "time to live exceeded"...
and **echo**: "send me back what I send you". Its header is 8 bytes:

| Offset | Size | |
|---|---|---|
| 0 | 1 | type: 8 echo, 0 echo reply |
| 1 | 1 | code: 0 |
| 2 | 2 | checksum, of all of the message |
| 4 | 2 | identifier |
| 6 | 2 | sequence number |
| 8 | ... | data: anything |

When an echo request comes, `icmp_receive` turns it into a reply where it
lies: type 0, a new checksum, back to the sender.

`ping` sends echo requests with our identifier, `"HB"`, numbered 1, 2,
3..., with 56 bytes of data (as Unix does: 64 bytes of ICMP). When an
echo reply with our identifier comes, the interrupt handler writes down
its sequence number, its TTL, who sent it, and **when**: `time_us`,
microseconds since boot, from the `time` counter (10 MHz on QEMU's
board). `ping_once` waits for its number, a second at most, sleeping a
millisecond at a time, and prints the difference. The time is taken when
the reply arrives, not when `ping_once` wakes up: the sleeping doesn't
count.

`ping 8.8.8.8` goes through the router. Whether QEMU can pass it on
depends on your computer: QEMU needs permission to send pings from an
ordinary program (on Linux, `net.ipv4.ping_group_range`). If not, "no
reply". The test network below answers it.

## Testing

`tests/net.py`, on QEMU's network: `ping 10.0.2.2` and `10.0.2.3`,
`ping 10.0.2.99` (no ARP answer), and counts that aren't 1 to 100.

On its own network, where the test plays the other computers: it pings
hobby_os and checks the reply, byte by byte; then sends damaged pings (a
bad IP checksum, a bad ICMP checksum), a fragment, a ping for 10.0.2.16:
no answer to those. It answers `ping 10.0.2.8`, and checks hobby_os's
echo requests. It plays a router at 10.0.2.2 that answers for 8.8.8.8
with a TTL of 57: `ping 8.8.8.8` must go to the router's card. And
`ping 10.0.2.9`, without then with an ARP answer, but never a reply.

## The cost

| | |
|---|---|
| `net.hob` | 421 → 672 lines |
| the kernel | 77,856 → 81,952 bytes |

## Try it

```
hobby> ping 10.0.2.2
hobby> ping 10.0.2.3 10
hobby> ping 8.8.8.8 2
hobby> net
```

### Exercises

- **TTL exceeded**: when a packet's TTL reaches 0, a router sends back
  an ICMP "time exceeded" (type 11). That's how `traceroute` works: TTL 1,
  then 2, then 3... Who answers? Try it on the test network.
- **Unreachable**: answer a packet for a protocol we don't know with an
  ICMP "destination unreachable" (type 3, code 2).
- **Fragments**: put fragments back together. What must be kept, and for
  how long?
- **Bigger pings**: `ping 10.0.2.2 4 1400`, a size. What's the biggest
  that works, and why?
- **Ctrl-C**: `ping 10.0.2.2 100` can't be stopped: it's the shell's own
  command. How would you let Ctrl-C stop it?

## Next

UDP: IP packets for programs, through file descriptors. And a first real
use: asking a DNS server what IP address a name has.
