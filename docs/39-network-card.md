# Step 39: a network card

**Goal:** hobby_os gets on a network. A driver for virtio's network card
sends and receives **Ethernet frames**, and the kernel speaks the first
protocol any computer on a network needs: **ARP**, which finds the card
behind an IP address.

```
hobby> arp 10.0.2.2
10.0.2.2 is at 52:55:0a:00:02:02 (12 ms)
```

That's the start of an arc: IP and `ping` (step 40), UDP (41), TCP and
the web (42).

**Code:** [`src/virtio.hob`](../src/virtio.hob) (the card),
[`src/net.hob`](../src/net.hob) (Ethernet, ARP),
[`src/network.s`](../src/network.s) (their state, interrupts),
[`src/plic.s`](../src/plic.s), [`tools/machine.py`](../tools/machine.py),
[`tests/net.py`](../tests/net.py)

## What you'll see

```
Network: virtio-net, 52:54:00:12:34:56, 10.0.2.15
...
hobby> arp 10.0.2.2
10.0.2.2 is at 52:55:0a:00:02:02 (12 ms)
hobby> arp 10.0.2.99
10.0.2.99: no answer
hobby> net
Card     52:54:00:12:34:56
Address  10.0.2.15, mask 255.255.255.0, gateway 10.0.2.2
Frames   2 sent, 1 received (0 ignored)
ARP cache
  10.0.2.2  52:55:0a:00:02:02
```

## QEMU's network

`make run` now gives QEMU two more options:

```
-netdev user,id=net0
-device virtio-net-device,netdev=net0,bus=virtio-mmio-bus.3
```

The second is the card, in the fourth virtio slot (registers at
0x10004000, interrupt 4). The first is what it's plugged into: QEMU's
**user-mode network**, a small make-believe network inside QEMU:

```
    hobby_os                      QEMU
  10.0.2.15  ------- 10.0.2.2 (the router: the way out, to this computer)
                      10.0.2.3 (a DNS server, step 41)
```

When hobby_os talks to 10.0.2.2, QEMU answers. Later, when a program
connects to a server through 10.0.2.2, QEMU makes the connection for it,
from this computer, as an ordinary program would. No special rights are
needed, and nothing else on your network sees hobby_os.

## Frames

A network card sends and receives **frames**. Ethernet's are:

```
[ to: 6 bytes ][ from: 6 bytes ][ type: 2 bytes ][ data: 46 to 1500 bytes ]
```

The addresses are **MAC addresses**, one per card, fixed by its maker:
QEMU's cards are 52:54:00:12:34:56 unless told otherwise.
ff:ff:ff:ff:ff:ff means every card: a **broadcast**. The type says what
the data is: 0x0806 for ARP, 0x0800 for IP (next step). A frame is at
least 60 bytes: shorter data is padded with zeros.

Numbers on a network are **big-endian**, most significant byte first,
and RISC-V is little-endian. So `net.hob` reads and writes them a byte at
a time: `net_get16`, `net_put32`...

## The card

virtio's network card (device ID 1) is driven like the GPU and the
keyboard (steps 31 and 32), with a few differences.

**Two queues.** Queue 0 receives, queue 1 transmits. `virtio_start` set up
queue 0 only, so it's now three parts: `virtio_begin` (the handshake,
with the features we want), `virtio_queue` (a queue, any number), and
`virtio_ready`. And `virtio_submit` notifies the right queue.

**A feature.** The card's MAC address is in its configuration space, but
only if we accept the feature `VIRTIO_NET_F_MAC` (bit 5). Our first
feature request that isn't 0.

**Receiving.** We give the card 16 buffers of 2 KiB. It fills one for
each frame that arrives, and interrupts. `net_interrupt` takes each
filled buffer (`netcard_take`), handles the frame, and gives the buffer
back (`netcard_give_back`), to be filled again. A ring of empty
buffers, refilled as they're used.

**Sending.** One buffer: copy the frame in, submit it, wait until the
card has taken it. QEMU takes it at once. We don't want an interrupt for
that: `AVAIL_F_NO_INTERRUPT` in the transmit queue tells the card.

**A header.** Every frame, both ways, starts with 12 bytes for the card:
how to compute checksums for us, how to cut big packets up. We ask for
neither, so they're zeros on the way out, and skipped on the way in.

## ARP

Programs will talk to **IP addresses**, like 10.0.2.2. But a frame needs
a MAC address. Which card has 10.0.2.2? We ask everyone:

```
to ff:ff:ff:ff:ff:ff, from 52:54:00:12:34:56, type ARP:
    "request: who has 10.0.2.2? tell 10.0.2.15 (52:54:00:12:34:56)"
```

The one that has it answers, to us alone:

```
to 52:54:00:12:34:56, from 52:55:0a:00:02:02, type ARP:
    "reply: 10.0.2.2 is at 52:55:0a:00:02:02"
```

An ARP message is 28 bytes: what kind of addresses (Ethernet and IP),
request or reply, then the sender's MAC and IP, and the target's. We keep
the answers in the **ARP cache**, 8 entries, so we only ask once.

And when someone asks who has 10.0.2.15, we answer, from the interrupt
handler, without waiting. We also keep the asker's addresses: it's about
to send us something, and we'll want to answer it.

`arp_resolve` is what the next steps use: look in the cache, else ask
and wait, a second at most. While it waits, it sleeps 10 ms at a time
(`proc_sleep_ms`): the interrupt fills the cache meanwhile.

## Two places that send

Frames are sent from two places: from the shell or a system call (`arp`
asking), and from the interrupt handler (answering). If the interrupt came
while `arp` was filling the card's buffer, the answer would overwrite the
question. So `net_send_frame` turns interrupts off while it builds the
frame and hands it to the card. Hob can't touch `sstatus`, so
`network.s` has `interrupts_off` (it returns the old state) and
`interrupts_restore`. In the interrupt handler, they're off already, and
stay off.

## Testing

`tests/net.py` uses two networks.

QEMU's user-mode network: the boot message, `arp 10.0.2.2` (the router)
and `arp 10.0.2.3` (its DNS server), `arp 10.0.2.99` (nobody), `net`, and
addresses that aren't addresses.

Then one made by the test itself. With `-netdev dgram`, QEMU sends each
frame the card sends in a UDP datagram to a socket of the test's, and
gives the card each datagram it gets. So a Python thread plays the rest
of the network, and sees every frame. It asks "who has 10.0.2.15?" and
checks the answer, byte by byte; asks about 10.0.2.16 (no answer); sends
a frame for another card, an IPv6 frame and a short one (`net` counts
them as ignored); answers `arp 10.0.2.8`, and checks the question;
doesn't answer `arp 10.0.2.9`, which gives up after a second.

`machine.py`'s machines all have the card now, and `dump=FILE` records
their frames in a file for Wireshark or `tcpdump -r`. QEMU does it:
`-object filter-dump,id=dump0,netdev=net0,file=FILE`.

## The cost

| | |
|---|---|
| `net.hob` | 421 lines |
| `virtio.hob` | +110 lines (the card), and its start split in three |
| the kernel | 65,568 → 77,856 bytes |
| memory | 40 KiB of `.bss` for the card (16 buffers of 2 KiB to receive) |

## Try it

```
hobby> net
hobby> arp 10.0.2.2
hobby> arp 10.0.2.3
hobby> arp 10.0.2.4
hobby> net
```

To see the frames: `make run QEMU_EXTRA="-object
filter-dump,id=d,netdev=net0,file=net.pcap"`, then `tcpdump -r net.pcap`
or open it in Wireshark.

### Exercises

- **Forget**: an ARP entry should expire (after a few minutes, say): a
  computer can change its card. Add the time each entry was learned.
- **Gratuitous ARP**: at boot, announce "10.0.2.15 is at
  52:54:00:12:34:56" to everyone, unasked. What is it for?
- **Another MAC**: `-device virtio-net-device,mac=02:00:00:00:00:01,...`.
  Does everything still work?
- **Count the drops**: what happens when 17 frames arrive before the
  interrupt handler runs?

## Next

IP: packets that can cross networks, through routers, with a checksum.
And the most famous IP packet: `ping`.
