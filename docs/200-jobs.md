# Step 200: Jobs in the background

Since step 45, `&` at the end of a line runs it in the background:

```
sh> nap 5000 &
[started in the background: pid 7]
sh>
```

The prompt comes back at once, and the program goes on. But once it
had started, sh forgot it. There was no way to ask what was still
running (other than `ps`), to wait for it, or to bring it back to the
keyboard. This step adds all three:

```
sh> nap 5000 &
[started in the background: pid 7]
sh> count 100000 | wc > n.txt &
[started in the background: pid 8 9]
sh> jobs
[1] running  nap 5000
[2] running  count 100000 | wc
sh> wait 2
sh> jobs
[1] running  nap 5000
sh> fg
nap 5000
^C
sh>
```

## The list

A line run with `&` is a **job**. sh keeps up to 8 of them in a list,
numbered from 1, each with the PIDs of its programs and the line as it
ran:

```
struct Job {
    used: bool,
    order: i64,                         // the higher, the later it started
    pids: [COMMANDS]i64,                // its programs (0: none)
    text: [JOB_TEXT]u8,                 // "nap 500 | wc", as it ran
    text_len: i64,
}
```

`run` adds the job right after it says `[started in the background:
...]`, into the first free place. A job's number is its place, so the
numbers stay small: once job 1 is over, the next one is 1 again.
`order` remembers which one started last, for `fg` and `wait` without a
number.

## Is it still running?

The jobs' programs are still detached, as before: sh starts them with
spawn's `wait` false (step 43), so nobody waits for them, nobody is
told when one ends, and the kernel frees its slot at once. So sh can't
`wait` for them the way it waits for a line in the foreground: the
kernel refuses to wait for a detached program.

It looks instead. The system call `processes` (step 45, what `ps`
reads) lists the process table; a job is running while one of its PIDs
is in it, and not a zombie:

```
fn job_running(j: *Job) -> bool {
    list: [32]Process;
    n: i64 = processes(list[..]);
    ...
        if list[i].state != ZOMBIE {
            for k: i64 in 0..COMMANDS {
                if j.pids[k] != 0 && j.pids[k] == list[i].pid {
                    return true;
                }
    ...
}
```

PIDs only count up, so a PID that's gone won't come back as some other
program.

## jobs and wait

`jobs` prints the list. A job that has ended shows once as `done`, and
is then dropped from it:

```
sh> nap 100 &
[started in the background: pid 11]
sh> jobs
[1] done     nap 100
sh> jobs
sh>
```

`wait 1` waits until job 1 is done; `wait` alone waits for all of
them. Both look at the process table again every 50 ms. In a script
that's how to start several things at once and go on when they're all
finished:

```
count 100000 > a.txt &
count 200000 > b.txt &
wait
wc a.txt b.txt
```

While sh waits, it still has the keyboard, and Ctrl-C is a key for it:
sh catches Ctrl-C (step 45), so the kernel doesn't stop it. `wait_for`
reads keys with a timeout of 50 ms instead of just sleeping, and stops
waiting on Ctrl-C. The jobs go on.

## fg, and a new system call

`fg 2` brings job 2 to the foreground: it gets the keyboard, and Ctrl-C
stops it, as if it had been run without `&`. `fg` alone takes the job
started last.

The keyboard belongs to the kernel's `fg_group` (step 37): the group
of programs that gets the keys, and that Ctrl-C stops. Until now only
`spawn` could set it, as it starts a program in the foreground, and
`wait` gave it back to the shell (`foreground_back`, step 45). A
program already running in the background had no way in. So there's a
new system call, number 50:

```
// set_foreground: give the keyboard, and Ctrl-C, to a program we
// ... pid 0: take it back, once it's over -> 0, or an error
fn set_foreground(pid: i64) -> i64 {
    return syscall(SYS_FOREGROUND, pid, 0, 0, 0);
}
```

In the kernel, `proc_give_foreground` (src/proc.s) checks two things
before it changes `fg_group`:

- With a PID: the caller has the keyboard now (only who has it can
  give it), and the PID is a program it started, or one that program
  started, and so on down, as `kill` checks (step 105). `fg_group`
  becomes that program's group: all the programs of a pipe come
  forward together.
- With 0: the caller takes it back. It may if it has it already, or if
  every program left in the group that has it is one of the caller's,
  or if none is left. Without that check any program could take the
  keyboard from the one using it.

Otherwise it answers -21 (not a program of ours) or -23 (not in the
foreground).

`fg` then does what `wait` does, without reading keys: the keys are
the job's now. When the job is gone, sh calls `set_foreground(0)` and has
the keyboard again.

```
fn fg_command(rest: []const u8) -> i64 {
    ...
    print(j.text[0..j.text_len]);       // (What's now in the foreground.)
    ...
        if !given && j.pids[i] != 0 && set_foreground(j.pids[i]) == 0 {
            given = true;
    ...
    while job_running(j) {
        sleep(50);
    }
    if given {
        _ = set_foreground(0);
    }
```

A shell on the network (step 46) never has the keyboard, so it can't
give it: there `set_foreground` says -23, and `fg` just waits.

## What jobs don't do

- A job's exit code isn't sh's to know: the kernel frees a detached
  program's slot, code and all. `wait` and `fg` end with 0.
- sh doesn't say when a job ends, by itself, before its next prompt, as
  Unix shells do: `jobs` tells.
- A program in the background that reads the keyboard gets "no more"
  at once (step 45), so `cat &` ends straight away, rather than waiting
  to be brought forward as in Unix shells.
- There's no Ctrl-Z to pause a program and send it to the background:
  that would need the kernel to stop a process without ending it, and
  to start it again.

## Trying it

```
sh> nap 60000 &
[started in the background: pid 9]
sh> jobs
[1] running  nap 60000
sh> fg
nap 60000
^C
sh> jobs
sh>
```

## What's next

Step 201 begins comparing and changing text: `diff`, the lines two
files differ in.
