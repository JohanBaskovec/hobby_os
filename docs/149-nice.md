# Step 149: priorities, with nice

**Goal:** a process that can wait, nicer to the others. A long build
in the background shouldn't make the Editor slow to type in. Each
process gets a *niceness*, 0 to 9: 0 is as before, 9 lets the others
run 9 turns for each one of its own. The scheduler respects it; a
system call sets it; the `nice` program uses it:

```
hobby> nice 9 hobc big.hob &
hobby> nice -p 12 5
```

## Round robin, until now

The scheduler (`hart_scheduler` in `proc.s`, step 47) looks at the
process table from the slot after the one given a turn last, and gives
the next turn to the first process that's ready and that no hart runs.
Everyone gets a turn in order: round robin. A turn ends when the
process waits for something (a key, a pipe, time), or when the timer
takes the hart back (`yield`, at each tick).

That's fair, and fairness is the problem: a build that never waits gets
as many turns as the program you're typing in.

## Letting turns go by

Each process gets two numbers in its slot:

```
.equ P_NICE,        984         # How nice it is to the others (step
                                # 149): 0 to NICE_MOST. With others
                                # ready, it lets this many turns go by
                                # before it takes one
.equ P_SKIP,        992         # ... turns it still lets go by
```

When the scheduler gives a process a turn, it sets `P_SKIP` to
`P_NICE`. Later, when the scan finds it ready, a skip left means "not
this time": one less, and the scan goes on to the next slot.

```
    ld      t3, P_SKIP(a0)      # Nice (step 149): it lets this turn go
    beqz    t3, .Lsched_found   # by, for the others. (If there are
    addi    t3, t3, -1          # none, it's the one: below.)
    sd      t3, P_SKIP(a0)
    bnez    s5, 4f
    mv      s5, a0
```

But being nice must cost nothing when nobody else wants the hart. So
the scan remembers the first nice process it passed over (`s5`); if it
gets to the end with nobody else ready, that one runs after all, rather
than the hart going idle:

```
.Lsched_idle:
    mv      a0, s5              # Nobody else: the nice one it passed
    bnez    a0, .Lsched_found   # over, after all.
```

With one plain process and one at 9 both spinning on one hart, the
plain one takes 10 turns for every one of the nice one's: in the test,
1359 ms against 140 ms in a second and a half. With four harts, the
passes over a nice process come from every hart's scans, and the
nice ones get a little more: 5153 ms against 873 for four of each.

This is a very simple kind of priority: no process ever starves (the
nice one still gets a turn in ten), and nothing is computed but a
counter. Real schedulers weigh how long each one ran; ours weighs
turns, which the timer keeps about the same length.

## Inherited

A program started by a nice one is as nice: `spawn` and `fork` copy the
parent's `P_NICE`. That's what makes the `nice` program work: it makes
itself nice, then starts the command.

## The system call

`nice(pid, value)` is system call 45 (`proc_nice`):

- `pid` 0 is the caller; otherwise it must be one of the caller's
  programs, or one they started, and so on down: the same rule as
  `kill` (step 105, `proc_descendant`). Else -21, "not a program of
  ours".
- the value is kept between 0 and 9: -5 is 0, 20 is 9.

Unix lets anyone be nicer, and only the system's owner be less nice.
hobby_os has no owner to ask: any program may make itself, or its
children, 0 again.

`processes` (step 45) tells it too: std's `Process` has a new field,
`nice`, after `cpu` (step 148). Its entries are 80 bytes now.

## nice, the program

```
nice <0 to 9> <command>      the command, that nice
nice -p <PID> <0 to 9>       a process running already
```

Like `time` (step 43), it spawns the command and waits for it; its exit
code is the command's.

## The test

`tests/programs/nice_turns.hob`: the rules (0 at first; a child as nice
as its parent; 20 is 9 and -5 is 0; our own PID is us; a PID nobody has
is refused), then twice as many spinning children as there are harts,
every other one at 9. A second and a half later, the nice ones together
ran less than a third as long as the others, but not never. And
`tests/shell.py` runs `nice 5 grep`, the exit code through it, a value
out of range, and `-p` on a process that isn't ours.

## What's next

Step 150: `top`, the processes in the Terminal, every second, with
their CPU and their niceness.
