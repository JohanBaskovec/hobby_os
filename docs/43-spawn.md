# Step 43: programs start programs

**Goal:** until now, only the shell could start a program. Now any program
can: it **spawns** one, with the descriptors it chooses as the new
program's input and output, and **waits** for it to end. This is the first
step of a new arc, whose end is a shell that is an ordinary program, which
you can log into over the network.

Two first uses: `time`, which runs a command and says how long it took,
and `serve`, which now answers each connection with a program of its own.

```
hobby> time wc hello.txt
1 lines, 10 words, 67 bytes
time: 0.003 s
```

**Code:** [`src/spawn.hob`](../src/spawn.hob) (new),
[`src/proc.s`](../src/proc.s) (`P_PARENT`, `proc_wait_child`, and
`proc_exit`'s orphans), [`src/file.hob`](../src/file.hob)
(`file_spawn_fds`), [`src/syscall.s`](../src/syscall.s) (calls 18 and 19),
[`disk/std.hob`](../disk/std.hob) (`spawn`, `spawn_detached`, `wait`),
[`user/time.hob`](../user/time.hob), [`user/serve.hob`](../user/serve.hob),
[`tests/programs/spawning.hob`](../tests/programs/spawning.hob)

## Two system calls

```
18  spawn   a0 = a Spawn, in the program's memory   -> a PID, or < 0
19  wait    a0 = a PID                              -> its exit code, or < 0
```

A `Spawn` says what to start, and how:

```
struct Spawn {
    command: []const u8,    // "wc notes.txt": the program, its arguments
    input: i64,             // one of our descriptors: its 0
    output: i64,            // another (or the same one): its 1
    wait: bool,             // will we wait for it?
}
```

Its 2, the error output, is ours. In `std.hob`:

```
pid: i64 = spawn("wc notes.txt", STDIN, STDOUT);   // as we read and print
code: i64 = wait(pid);
```

Why a structure? A system call gets its arguments in 4 registers, `a0` to
`a3`, and there are five things to say, two of them for the command
(its address and its length). So the kernel gets the structure's
address, checks that all 40 bytes are the program's (`check_user_range`),
and reads it.

Unix does it differently, in two steps: `fork` makes a copy of the
running program, then the copy changes its descriptors itself, and calls
`exec` to become the other program. Two simple calls, which do anything
together, but copying a program to throw the copy away at once is a lot
of work (modern Unix shares the pages instead, until one side writes).
Ours is one call that does the common case. (Windows' `CreateProcess`
is the same idea. POSIX added `posix_spawn` too.)

## What the kernel does

`spawn_program`, in `spawn.hob`:

1. copies the command into the kernel, refusing a length of 0 or more
   than 127, and zero bytes in it;
2. cuts it in two: the name (the first word) and the arguments (the
   rest), each followed by a 0, as `proc_spawn` takes them;
3. prepares the new process's descriptors: 0 and 1 are the caller's
   `input` and `output`, 2 is the caller's 2 (`file_spawn_fds`). They
   must be open;
4. sets the group: the caller's, so Ctrl-C stops them both;
5. calls `proc_spawn`, the shell's own, which looks for the program, then
   in the root folder, as the shell does;
6. puts everything back as the shell expects it.

`proc_spawn` now writes down who started the process: its **parent**
(`P_PARENT`, the shell's PID, 0, or a program's).

Nothing runs between these steps: the kernel is never preempted, and the
disk driver waits without sleeping. So the shell, which uses the same
`t.spawn` and group for its own programs, can't find them changed.

## Waiting, and orphans

`wait(pid)` is for the caller's own children: the kernel checks that the
process's parent is the caller, and that it was spawned with `wait`.
Then, as the shell does, it sleeps until the child is a zombie, takes its
exit code, and frees its slot. A second `wait` for the same PID: -21, "not
a program of ours". A killed parent stops waiting.

And if nobody waits?

- **Detached** children, spawned with `wait` false
  (`spawn_detached`): their slot is freed as soon as they're done, by the
  scheduler, as for the shell's background programs. But quietly: the
  shell's background programs say "[hello (pid 4) exited with code 0]";
  these don't (`P_DETACHED` = 2).
- **Orphans**: when a program ends, its children nobody waited for yet
  become detached. Those already done are freed at once; the others when
  they end. (Unix gives orphans to process 1, `init`, which waits for them.
  We have no init: the scheduler does it.)

The process table still has 8 slots: the shell and 7 programs. A spawn
with no free slot: -22, "too many programs running".

## time

`time` takes everything after its name as the command, spawns it with
its own 0 and 1, and waits:

```
start: i64 = uptime();
pid: i64 = spawn(args, STDIN, STDOUT);
...
code: i64 = wait(pid);
ms: i64 = uptime() - start;
```

It prints its line on the error output, so `time count 3 > c.txt` keeps
it out of the file. Its exit code is the command's.

## A server per connection

Step 42's `serve` answered one browser at a time: a slow one, which sends
its request slowly, or reads the page slowly, kept the others waiting.
Now, for each connection, it spawns a copy of itself, `serve -c`, with
the connection as its standard input and output, detached:

```
fd: i64 = accept(server);
if spawn_detached("serve -c", fd, fd) < 0 {
    answer(fd, fd);         // no free slot: answer it ourselves
}
_ = close(fd);              // the copy has its own descriptors
```

The copy reads the request from 0, writes the page to 1, and ends; ending
closes its descriptors, and closing the last one closes the connection.
That's how Unix's `inetd`, the "Internet super-server", started servers:
one program listening on many ports, starting the right server for each
connection, with the connection as its standard input and output. A
server written that way doesn't even know it's on a network.

Its log line ("GET /hello.txt 200") now goes to the error output: its
standard output is the browser.

## Testing

- [`tests/programs/spawning.hob`](../tests/programs/spawning.hob), with
  `tests/run.py`: a program that spawns copies of itself, which exit with
  a code it checks; its output into a file, and `cat` reading that file as
  its input; then every error: no such program, no name, too long, a
  descriptor that isn't open, waiting for a PID that isn't ours, or twice,
  or for a detached program; and spawning until the table is full.
- `tests/shell.py`: `time hello`, `time count 3 > c.txt` (time's line on
  the screen, count's output in the file), the exit code passed on, and
  Ctrl-C during `time cat`: both stop, and `ps` shows nothing left.
- `tests/net.py`: a browser that sends half a request and waits, while
  another one is served.

## The cost

| | |
|---|---|
| `spawn.hob` | 118 lines |
| `time` | 47 lines of Hob |

## Try it

```
hobby> time hello
hobby> time hobc primes.hob
hobby> time time hello
hobby> time grep Hob hello.txt > found.txt
```

### Exercises

- **`xargs`**: run a command once per line of the standard input, with
  the line as its arguments: `ls | grep .txt | xargs wc`.
- **`wait` for any child**: `wait(-1)`, the first of our children that
  ends. What does the kernel need to keep?
- **`nice`**: let a program start another with a lower priority. What
  would the scheduler do with it?
- **A pipe for programs**: a system call that makes a pipe and gives the
  program its two descriptors. Then a program could do what the shell does
  with `|`: spawn two programs, the first one's output being the second
  one's input. (Step 44 needs it.)

## Next

The rest of what the shell does, as system calls: pipes, listing and
changing folders, removing files. Then the shell itself, as a program.
