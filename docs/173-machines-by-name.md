# Step 173: machines by name

**Goal:** a machine's name wherever an address goes, not only in
`fetch` and `send`.

```
hobby> ping beta 1
reply from 10.0.2.12: seq 1, ttl 64, 0.398 ms
1 sent, 1 received
hobby> udp beta 5000 < line.txt
hello beta
hobby> nc beta 7778 < list.txt
OK
f 67 hello.txt
```

## Two places addresses are read

`fetch beta`, `send x beta` and Files found beta by asking everyone
"hobby?" (step 161) and taking the address of the one that answered
with that name (netfiles.hob's `find_machine`, step 162). Everything
else wanted numbers, or a name DNS knows (`dns_resolve`, steps 41 and
127: `/hosts`, then the DNS server). And `ping` is the kernel's (step
40): no library at all.

## In the programs: dns.hob

`dns_resolve(name)` tries, in order: an address as text, `/hosts`,
**a machine on our network** (a name without a dot: `dns_machine`), then
the DNS server. `dns_machine` is `find_machine`'s question, moved here:
"hobby?" to everyone (UDP port 7777), a second for the answers. It
knows its own machine's name too (`hostname`): a broadcast doesn't come
back to the card that sent it.

So `nc`, `get`, `view` (which used `dns_resolve` already) take names
now, and `talk` and `udp`, which used `parse_ip`, use `dns_resolve`.
netfiles.hob's `find_machine` asks `dns_machine` (an address, or a
machine: not DNS, so `fetch gamma` says at once there's no gamma).

## In the kernel: ping beta

The kernel answers "hobby?" itself (step 161). To ask it, it sends the
same question from its own port 7777 to everyone's (`udp_send` to
255.255.255.255); the answers come back to that port: "hobby beta
10.0.2.12". `udp_receive` gives those to `hello_heard`, which keeps the
address if the name is the one asked for (`Net.seek`). `machine_ip`
waits for it, a second at most, sleeping 10 ms at a time. One question
at a time: the kernel's shell runs one command after another.

`ping_command` asks `machine_ip` when its first word isn't an address
and doesn't start with a digit (`ping 10.0.2` is still a mistake, not a
machine). Its own name gives its own address: `ping alpha` on alpha
pings itself (step 116: packets to ourselves).

## The test

`tests/two.py`: `ping beta 1` from alpha; `ping alpha 1`, itself; `ping
gamma 1`: "ping: no machine called gamma". `udp -l 5000` on beta, then
`udp beta 5000` from alpha: the line echoed. `nc beta 7778` with a
`LIST /` typed by hand: fileserve's answer. `udp gamma 5000`: refused.

## What's next

Step 174: a command run on another machine: `on beta ls`.
