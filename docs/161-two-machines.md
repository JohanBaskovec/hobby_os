# Step 161: two hobby_os's on one network

**Goal:** two machines, each running hobby_os, that see each other:
each has its own address and a name, and `machines` lists them.

```
hobby> hostname alpha
hobby> machines
alpha    10.0.2.11  (this one)
beta     10.0.2.12
hobby> ping 10.0.2.12 1
reply from 10.0.2.12: seq 1, ttl 64, 0.412 ms
1 sent, 1 received
```

## A network of two QEMUs

QEMU's user-mode network (step 39) is a network of one: our machine,
and QEMU playing the router. For two, each QEMU's card sends its frames
to a UDP socket (`-netdev dgram`, as tests/net.py does since step 39),
and a small program passes each frame on to the other machine: a hub,
in `tests/two.py`, 20 lines of Python. (Or QEMU's
`-netdev socket,mcast=...`: every QEMU on the multicast group hears every
frame.)

## An address of its own

Until now hobby_os was always 10.0.2.15: QEMU's network gives that one
(step 125: dhcp asks for it). Two machines on our own network would both
be 10.0.2.15. Each card has a MAC of its own, though, if QEMU is told
(`-device virtio-net-device,mac=52:54:00:00:00:0b`): the kernel takes
its last byte as its address's: 10.0.2.11. QEMU's usual MAC,
52:54:00:12:34:56, keeps 10.0.2.15. A network with a DHCP server gives
an address the usual way (dhcp).

## A name

`hostname alpha` names the machine (system call 47, until it restarts);
`hostname` says it: "hobby" at first. (The shell's prompt stays
"hobby>": it's hobby_os's.) The name is the kernel's, kept with
the network's state (`Net.name`): 1 to 23 letters, digits, `-` or `_`.

## Who's there?

`machines` sends "hobby?" to UDP port 7777, to everyone: a broadcast,
255.255.255.255, a frame to ff:ff:ff:ff:ff:ff (step 125's dhcp sends
those). Every hobby_os's **kernel** answers it, as it answers pings
(step 40): no program has to run for it. The answer, to the port it came
from:

```
hobby beta 10.0.2.12
```

`machines` waits a second for the answers, and lists them, after its own
(a broadcast doesn't come back to the card that sent it).

The kernel answers from the network card's interrupt, with the frame's
own MAC as the way back (`ip_send_to`): no ARP question to ask, no
waiting. It's how real networks find printers and file servers (mDNS,
NetBIOS): ask everyone, the ones that are there say so.

## The test

`tests/two.py`: two machines, a hub between them. Their addresses, from
their MACs; `hostname` on each; `machines` on both lists both; a bad name
refused; a ping from one to the other.

## What's next

Step 162: files sent from one to the other.
