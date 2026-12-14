# Step 125: an address from DHCP

**Goal:** hobby_os asks the network for its address, instead of knowing
it.

```
hobby> dhcp
dhcp: 10.0.2.15, mask 255.255.255.0, gateway 10.0.2.2, DNS 10.0.2.3 (from 10.0.2.2, for 86400 seconds)
```

On QEMU's usual network that changes nothing: 10.0.2.15 is what QEMU
gives the first computer that asks, and what net.hob said since step 39.
On another network it changes everything:

```
$ make run NETDEV=user,id=net0,net=192.168.76.0/24,dhcpstart=192.168.76.9
hobby> ping 192.168.76.2 1
seq 1: can't send it (no answer to ARP)
1 sent, 0 received
hobby> dhcp
dhcp: 192.168.76.9, mask 255.255.255.0, gateway 192.168.76.2, DNS 192.168.76.3 (from 192.168.76.2, for 86400 seconds)
hobby> ping 192.168.76.2 1
reply from 192.168.76.2: seq 1, ttl 255, 0.412 ms
1 sent, 1 received
```

And the next step needs it: two hobby_os on one network, which can't
both be 10.0.2.15.

## Four messages

DHCP (RFC 2131) is how a computer that has no address gets one:

```
us  --- DISCOVER: who gives addresses? (to everyone) ------->
us  <-- OFFER: 10.0.2.15, router 10.0.2.2, DNS 10.0.2.3 ----  a server
us  --- REQUEST: I take 10.0.2.15, from you (to everyone) -->
us  <-- ACK: it's yours, for a day -------------------------  the server
```

Two rounds, because there may be several servers: each offers, and the
REQUEST, sent to everyone too, says which offer was taken; the others
take theirs back. The answer to a REQUEST can be NAK: no, ask again.

A message is BOOTP's (1985), which DHCP extended: 236 bytes of fixed
fields, then a "magic cookie" (99, 130, 83, 99), then options:

| at | what |
|---|---|
| 0 | 1: a request, 2: an answer |
| 1, 2 | the hardware: 1, Ethernet, with 6-byte addresses |
| 4 | xid: a number the client chooses, which answers carry back |
| 10 | flags: 0x8000, "answer to everyone" |
| 16 | yiaddr: "your address", in an OFFER and an ACK |
| 28 | chaddr: who asks, its card's MAC |
| 236 | the cookie, then options: a code, a length, the value |

| option | what |
|---|---|
| 53 | which message: 1 DISCOVER, 2 OFFER, 3 REQUEST, 5 ACK, 6 NAK |
| 1, 3, 6 | the mask, the router, the DNS server |
| 50, 54 | in a REQUEST: the address taken, from which server |
| 51 | the lease: for how many seconds |
| 55 | what the client would like to know |

All of it is in `user/dhcp.hob`, a program: 270 lines, most of them
comments. The kernel only had to let a program do it.

## What the kernel needed

**Asking without an address.** We send from 0.0.0.0, the address that
means "none". `dhcp` first sets the kernel's address to 0, and while it
is 0, `ip_receive` takes every packet that reaches our card, whatever
address it's for. (RFC 1122 allows it, for exactly this.) QEMU's server
answers to everyone; another might answer to the address it's offering,
which isn't ours yet.

**Sending to everyone.** 255.255.255.255 is every computer on our network.
`net_route` gave every address it didn't know to the router, which would
have dropped it. Now this one goes to the Ethernet address
ff:ff:ff:ff:ff:ff, every card, like ARP's questions (step 39).

**A socket that hears from anyone.** A UDP socket made with `udp_connect`
takes datagrams only from the address and port it sends to. A server
answers from its own address, not from 255.255.255.255. So a socket that
sends to everyone takes answers from anyone. And dhcp chooses its own
port: the answers go to 68, not to a port the kernel picked. That's
`udp_open(ip, port, local_port)` in std.hob, the third argument the
system call always had, allowed now for UDP.

**The checksum's addresses.** UDP's checksum covers a pseudo header with
the two addresses (step 41). `udp_receive` used *ours* for the
destination. For a datagram to everyone, the destination is
255.255.255.255, and every answer looked damaged. It uses the packet's
own now.

**Saying what was learned.** A new system call, 41: `network(info, set)`.
`info` is five numbers: the address, the mask, the gateway, the DNS
server, and our card's MAC, which dhcp puts in its messages. With `set`,
the first four become the kernel's (net.hob's `net_configure`); without,
the kernel's are written there. std.hob has `network_info(&info)` and
`network_set(&info)`.

A new address also forgets the ARP cache: what we knew of the others may
have been for another network.

## The DNS server

`host` and everything that resolves a name (get, nc, view) asked 10.0.2.3,
QEMU's, a constant in dns.hob. Now they ask the kernel which one, with
`dns_server()`: 10.0.2.3 until dhcp says otherwise. The shell's `net`
shows it.

## One thing Hob won't do

```
std.hob:913:30: error: a structure can be a function's only result, not one of several
fn network_info() -> (NetInfo, i64) {
```

The first `network_info` returned the structure and an error. Hob
returns several results in registers, and a structure as one result
through memory the caller gives; both at once, it doesn't. So
`network_info(&info)` fills the caller's, and returns the error. Like
`read`.

## Tests

`tests/net.py`:

- On a QEMU network of other addresses (`net=192.168.76.0/24`): before
  dhcp, the router can't be reached; dhcp gets 192.168.76.9 from QEMU's
  own server; then the router answers ping, and `net` shows it all.
- On the network the test makes, the test is the server. It checks the
  DISCOVER (from 0.0.0.0, port 68, to everyone, port 67; our MAC; the
  flag; option 55), sends an OFFER with another xid (ignored), then the
  right one; checks the REQUEST (options 50 and 54, the same xid); sends
  the ACK. Then hobby_os answers ARP for its new address, and `host`
  asks the DNS server dhcp gave. A NAK: dhcp keeps the old address. No
  server: three DISCOVERs, two seconds apart, then it gives up.

`tests/screen.py`, while this step was tested, failed three times on
timing, at both 1 and 4 harts: each looked at the screen once, at a fixed
moment. The page viewer's check that `serve` stopped after `kill` ran
`ps` after `ps` with no pause, and serve, ready to run and end, didn't
get a hart until the loop stopped. Those checks now look again for a few
seconds (`soon`), and the loop pauses between `ps`es.

## Exercises

- Run dhcp at boot. (hobby_os has no file it runs at boot: add one.)
- Keep the lease: ask again (a REQUEST to the server, not to everyone)
  when half of it has passed.
- Before taking the address, check that nobody has it: ARP for it, and
  if someone answers, send DECLINE (option 53 = 4).
