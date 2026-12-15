# Step 174: a remote shell: on beta ls

**Goal:** one command, run on another machine, its output here.

```
hobby> write /password open sesame        (on both machines)
hobby> on beta hostname
beta
hobby> on beta ls /public
hello.txt               67 bytes
1 file
hobby> on beta ls /public | wc -l
2
```

## Not remote's way

`remote` (step 46) is a login: it asks for the password, then starts a
shell for the connection, as telnet did. A program could talk to it,
but it would have to wait for "Password: ", type it, read the prompts
`sh> ` and pick the command's output out of them. That's how scripts
drove telnet (`expect`, 1990), and it breaks when a prompt changes.

## RUN, a request of fileserve's

fileserve (step 162) already answers one request a connection, from
other machines. A fourth one:

```
RUN ls /public
open sesame
```

The command, then the password on a line of its own (it may have
spaces). fileserve compares it with the first line of its `/password`,
as login does; a wrong one costs a second, and none at all means
nobody may. Then `OK`, and the command runs with the connection as its
input and outputs: what it prints goes straight to the other machine,
as it's printed. The connection closes when it ends.

It runs as `sh -c ls /public`, a new option of sh: one line, then sh
ends with its exit code. So the line can have `|`, `<`, `>` and sh's
own commands: everything a line at sh's prompt can.

## on

`on beta ls /public` resolves beta (`find_machine`), sends the request
and this machine's password (machines that share a password trust each
other), closes its sending half (step 86: the command reads nothing
from us), and copies what comes to its standard output. A `|` in the
line is this machine's shell's: `on beta ls /public | wc -l` counts here
what beta's ls printed.

## Not safe on a real network

The password crosses the network as it is, as remote's and telnet's
did. And a machine that has a `/password` runs anything for anyone who
knows it, with all its files. SSH (1995) encrypts the connection and
uses keys rather than one shared password; that's for another day.

## The test

`tests/two.py`, after step 162's: `on beta hostname` without a password
here, then without one on beta; then both `open sesame`: `beta`. `on
beta ls /public`: what alpha sent it. `on beta ls /public | wc -l`: a
number. A command beta hasn't: sh's error, from beta. A wrong password:
refused, after a second. `on gamma`: no such machine. `on beta`: how to
use it.

## What's next

Step 175: folders in /public, and a file dragged onto a machine.
