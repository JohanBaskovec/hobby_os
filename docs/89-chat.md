# Step 89: a chat server

**Goal:** `chat`, a server that several people connect to at once. Each
line one of them types reaches all the others:

```
$ nc localhost 7000                       $ nc localhost 7000
Welcome, guest1. Nobody else is here.     Welcome, guest2. Here: guest1.
Commands: /nick name, /who, /quit         Commands: /nick name, /who, /quit
* guest2 joined                           * guest1 is now alice
/nick alice                               alice: hello
* guest1 is now alice                     hi!
hello
guest2: hi!
```

No new system call: `poll` (step 85) is enough. This step is a program,
and what it takes to serve several connections with one.

## One program, or one per connection?

A program that reads one connection waits for it: while alice thinks,
`read` on her connection waits, and bob isn't heard.

`serve`, the web server, gives each connection a program of its own
(step 43: a copy of itself, `serve -c`, whose input and output are the
connection), as `inetd` did. Since step 87, `fork` would do too. Each
copy waits on its own connection. That's right for a web server, whose
connections have nothing to say to each other. A chat's must: alice's
copy would have to write to bob's connection, which is in another
process. Possible (pipes between the copies, or a parent that relays),
and complicated.

One process with all the connections is simpler: everything is in one
place, the list of who's here too. All it needs is a way to wait for any
of them, and that's `poll`. Unix servers did this with `select` for
decades, before threads were cheap; event loops (nginx, Node.js) still
do.

## The loop

```
while true {
    count = 0
    the listening socket, unless we're full
    our console (what's typed there goes to everyone)
    each client
    ready = poll(watched[0..count], -1)
    for each bit of ready: accept, or read the console, or read a client
}
```

The list is made again each round: clients come and go. `who[k]` says
what `watched[k]` is: a client's place, -1 for the listening socket,
-2 for the console. A ready listening socket means a newcomer: `accept`
won't wait. A ready client means a line, or a piece of one, or the end:
`read` returns 0 when the other end has closed.

## Full

A process has 8 descriptors (step 35): 0, 1, 2, the listening socket,
and 4 clients. When all 4 are taken, `accept` would fail, and the
listening socket would stay ready: `poll` would return at once, again
and again, a busy loop. So when it's full, chat stops watching the
listening socket. A fifth one is still connected: the kernel finished
the handshake (step 42), and the connection waits for `accept` with
the listening socket as its parent. It doesn't get a word until someone
leaves; then the next round watches the listening socket again, and it's
let in.

## Lines come in pieces

TCP carries bytes, not lines (step 42). A line can arrive in two
segments ("hel", then "lo\n"), and two lines in one. So each client has
a buffer, `line`, where bytes wait for their `\n` (`take`). A `\r` is
dropped: telnet, and nc on some systems, end lines with `\r\n`. A line
longer than 200 bytes is cut.

## The program

The parts the language gave it:

- `Client`, a structure with arrays in it: its descriptor, its name and
  its unfinished line. Four of them, in a global array (the bss: no
  data page, step 88);
- `Text`, with methods (step 64): `t.add("* ")`, `t.add(name(c))`,
  `t.add_int(guests)`. A message is written once, then sent to everyone;
- `send_all(text, but)`: `but` is a `?*Client` (step 66), the one not to
  send to, or `null` for nobody. A `/nick` goes to everyone, the one who
  changed their name too; a message, to the others.

Everything said is printed on chat's console too: a log.

## Tests

`tests/net.py` connects five times, through a port forwarded to 7000
(step 79):

- the first gets "Welcome, guest1", the second "Here: guest1", and the
  first hears "* guest2 joined";
- `/nick alice` is heard by both; `/nick alice` again: "That name is
  taken";
- "hel", then, 0.3 seconds later, "lo\r\n": alice hears "guest2: hello",
  once; guest2 doesn't hear their own line;
- `/who`; a line typed on chat's console reaches both, as "server";
- four clients: the fifth waits, connected, and hears nothing for a
  second. guest2's `/quit`: "Bye.", the connection closes, and the
  fifth is let in, as guest5;
- a connection closed without a word: "* guest3 left";
- Ctrl-D on the console: everyone hears "The server is closing", and
  every connection is closed.

## Try it

With port 7000 forwarded to hobby_os's (step 79):

```
make run NETDEV=user,id=net0,hostfwd=tcp:127.0.0.1:7000-:7000
```

then `chat` in hobby_os. On your computer, in two terminals: `nc
localhost 7000`. Talk. Then `/quit` in one, and Ctrl-D in hobby_os.

### Exercises

- **A slow reader**: `write` to a client whose window is full (step 42)
  waits, and while it waits, everyone does. Find out with a client that
  never reads (`nc localhost 7000 > /dev/null` won't do: it reads. A
  Python script that connects and sleeps will). Then: keep what can't be
  sent yet, and ask `poll` for "ready to write" (step 85's exercise).
- **More people**: 4 clients is the descriptors' limit, and the kernel
  has 8 sockets in all. Raise both. What else is sized for 8?
- **/msg bob hello**: a private message. And `/me waves`.
- **History**: a newcomer gets the last 10 lines said.
- **Fork, after all**: write it with a process per connection, and pipes
  to a parent that relays. Compare the code.

## Next

Step 90: `uniq`, `sort -k` and `wc -l`: small tools for pipes.
