# Step 155: a profiler, prof

**Goal:** where does a program spend its time? Not where we think:

```
hobby> hobc -g busy.hob
hobc: wrote busy (1661 bytes)
hobc: wrote busy.dbg
hobby> prof busy
busy: done
[the program ended, exit code 6]
prof: 81 samples (and 0 while it waited)

   SELF   TOTAL  FUNCTION
   100%    100%  work, busy.hob:7
     0%    100%  main, busy.hob:23
     0%     89%  slow, busy.hob:15
     0%     11%  quick, busy.hob:19

the busiest lines:
    96%  busy.hob:8  for i: i64 in 0..n {
     4%  busy.hob:9  x = (x * 31 + i) % 1000003;
```

## Sampling

`prof` doesn't count every instruction (that would make the program a
hundred times slower). It looks now and then: every 10 ms, it stops the
program, reads its `pc`, and lets it go on. Each look is a *sample*. A
function the program spends 80% of its time in is where the `pc` is in
about 80% of the samples: the more samples, the closer. Unix's `prof`
(1973) did it so, with the clock's interrupt; Linux's `perf` still
does, with the processor's counters.

- **SELF**: the samples where the `pc` was in the function.
- **TOTAL**: where it was in the function or in one it called: every
  function on the stack, walked through the frames as `bt` does (step
  154), counted once (a recursive one is on it many times).
- **the busiest lines**: the samples by statement, from the `L` notes.

`work` has all the SELF, but `slow` has 89% of the TOTAL: it's the one
to call less, or to make cheaper.

The busiest line is a surprise: line 8, the loop's test, not line 9's
multiplication and division. That's QEMU's doing, not the program's:
QEMU translates the code a block at a time (from a jump's target to the
next jump), and looks for interrupts only between blocks. So a timer's
interrupt comes, nearly always, at a block's start: the loop's top. A
real processor takes it at any instruction. A profile is a measure, and
any measure has its instrument's bias.

81 samples in 2.2 seconds: one every 27 ms, not 10. `sleep(10)` wakes
at the timer's next tick after 10 ms, and the program stops at its own
next tick after that.

Since step 80, `tools/profile.py` measured from outside, with QEMU's
help, the kernel's time and the programs'. `prof` works from inside, as
any program can: with step 153's debugging and step 154's notes.

## Stopping a program where it is: DEBUG_STOP

Step 153's program stopped only where it chose to: an `ebreak`, a
fault. `prof` needs it to stop wherever it is. A new operation:

```
debug_stop(pid)       its next trap from its own code: it stops there
debug_wait(pid, ms)   -> STOP_ASKED
```

The kernel sets a flag, `asked`, in the program's slot of the debugging
table. Every trap from a program ends in `trap_handler`; at its end,
`debug_asked` looks at the flag: set, the program stops right there,
its registers in its trap frame, as for a breakpoint. When will it trap?

- running its own code: at the timer's next tick, 10 ms at most. Its
  `pc` is the instruction it was about to run: a fair sample.
- asleep in a system call (reading a key, a pipe, `sleep`): when it
  wakes up, at the system call's end. Meanwhile `debug_wait` says it
  didn't stop in time (200 ms): `prof` counts it as waiting (`and 3
  while it waited`), and asks again.

The flag is checked at the end of the trap, after the timer's `yield`:
the program stops when it's its turn again, not in the middle of the
kernel's work for it.

## The loop

```
debug_next(); spawn ...         (step 153: it starts stopped)
debug_continue(pid)
while true {
    sleep(10)
    debug_stop(pid)
    why = debug_wait(pid, 200)
    if why == 0 { break }       it ended
    if why < 0 { waited += 1; continue }
    debug_regs(pid, &regs)      a sample: regs.pc, the frames
    debug_continue(pid)
}
```

A sample costs the program a stop, two switches, and the reads of its
stack: little, every 10 ms.

`disk/debugger.hob` does the rest, as for `dbg`: `function_at(pc)`,
`line_at(pc)`, `frames`. A `pc` in none of the program's functions is in
the runtime's code (step 33's memory, a division): `(the runtime)`.

## The test

`tests/shell/busy.hob`: `slow` asks `work` for 9 times what `quick` does
(81 million turns of its loop, and 9 million: about two seconds, for
enough samples). `tests/shell.py` profiles it: `work` comes first, with
nearly all the SELF; `slow`'s TOTAL is above `quick`'s; at least 20
samples; and the program's own output and exit code come through.

## What's next

Step 156: all of it in the Editor. F9 a breakpoint at a line, F5 to
start, F10... no, F6, a line at a time (desk keeps F10 for the menus),
the line it's at, yellow, and the variables below.
