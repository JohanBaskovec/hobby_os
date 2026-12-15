# Step 176: three machines

**Goal:** a network of three hobby_os's: everything that worked between
two works between any two of them, and lists of machines stay in order.

```
hobby> machines
alpha    10.0.2.11  (this one)
beta     10.0.2.12
gamma    10.0.2.13
hobby> on all hostname
== beta ==
beta
== gamma ==
gamma
```

## The test's network

`tests/two.py` (its name stays: it began with two) starts three QEMUs
now, alpha, beta and gamma, with MACs ending in `0b`, `0c`, `0d`:
10.0.2.11 to 10.0.2.13. Its hub sends each frame to the two others, as
an Ethernet hub does: every card sees every frame, and keeps the ones
for its MAC (or for everyone: a broadcast). A switch would learn which
port each MAC is behind and send a frame there only; with three
machines, a hub is enough.

## In any order

With two machines, "hobby?" had one answer. With three, beta's and
gamma's come in whatever order their kernels and the hub get to them:
`machines` would list them one way, then the other. So
`find_machines` (netfiles.hob) sorts what it found by name, and
`machines` uses it rather than its own loop (the Network in Files did
already, and Files sorts its rows anyway).

## on all

`on all hostname` runs the command on each of the others, in that
order, its output after a line with its name. The exit code is 1 if it
failed on any of them.

## Nothing else to change

The kernel keeps 8 ARP entries (step 39) and answers each "hobby?" from
the interrupt (step 161); `machine_ip` (step 173) takes the answer with
the name it asked for and ignores the others; fileserve answers each
connection with a copy of itself (step 162). Two machines or three, the
code is the same: what the test checks is that nobody counted on there
being exactly one other.

## The test

`tests/two.py`: three machines named; `machines` on alpha lists beta,
then gamma, and on beta alpha, then gamma (in name order, whoever
answered first); `ping gamma` from alpha; fileserve and a password on
gamma too, then `on all hostname` from alpha: `== beta ==`, `beta`,
`== gamma ==`, `gamma`. The Network in Files has both, beta then
gamma. The machine that isn't there is `delta` now.

## What's next

Steps 177 to 180: the desktop, further. Step 177: notifications missed
are kept.
