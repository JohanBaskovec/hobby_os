# Step 124: Make, then Restart, from the desktop

**Goal:** change the kernel without leaving hobby_os's desktop. Open a
kernel file in the Editor, change it, press F7, fix what's wrong, press
F7 again, then Start, Shut Down, Restart: hobby_os boots the kernel it
just made.

```
hobby_os 0.11, made by itself - booted on hart 0
RAM: 128 MiB at 0x0000000080000000, 31349 pages of 4 KiB free
...
```

That banner comes from `kernel.s`, changed in the Editor; the kernel was
assembled by hobby_os, from the files on its disk, and loaded by the boot
loader on the restart.

## Make, in the Editor

Step 114 gave the Editor a Build menu: Build (Ctrl-B) runs `hobc` on the
file being edited. That's one program, from one file. The kernel is 36
assembly files, 13 of them made by `hobc -k` first, then an `asm`:
what step 123's Mkfile is for.
The Build menu gets a third item:

| Build | key | what it does |
|---|---|---|
| Build | Ctrl-B | save the file, run `hobc` on it |
| Run | Ctrl-R | build, then run the program in a Terminal |
| Make | F7 | save the file, run `mk` in its folder |
| Next Error | F8 | go to the next error in the list |

Make runs `mk -C src` for `src/fs.s`, plain `mk` for a file in the
current folder. `-C` is new in mk: go to that folder first, then read its
Mkfile, so the Editor needn't be started there.

Everything else is Build's: mk's output comes through the same pipe,
into the same buffer. mk prints the commands it runs, and the commands
print what they print; hobc's errors are among them, in the same form:

```
hobc -k traps.hob
traps.hob:156:1: error: a part of the kernel has no global variables ...
mk: traps.s: the command failed (exit code 1)
```

`find_errors` finds `traps.hob:156:1:` as it would have from hobc alone.
The status bar's message at the end, when there are no errors, is mk's
last line, "mk: nothing to do" or what the last command said, with one
exception: if mk's output has `asm: wrote kernel (`, the Editor says

```
A new kernel: Restart to start it (Start, Shut Down)
```

## An error in another file

With Build, every error was in the file being edited, or in one it
imports. With Make, the error is anywhere: you changed `kernel.s` and
the error is in `traps.hob`, which you didn't touch. (The test puts it
there on purpose, with `echo oops >> traps.hob`.)

So `go_to_error` opens it. If the error's file isn't the one being
edited, and the one being edited is saved (Make saved it), the Editor
loads the error's file and goes to the line. If the text has changes
since, it doesn't throw them away: the status bar says where the error
is, "(in traps.hob)", and stays.

The file's name in hobc's message is from where mk ran: `traps.hob`,
in `src`, is `src/traps.hob` from the Editor. `error_file` puts the
folder back in front. Before, the Editor kept a flag per error, "in this
file", decided when the errors were found; with another file opened, it
was wrong. Now `go_to_error` asks each time: is the error's file the
one being edited, now?

## Restart

Start, Shut Down, Restart has existed since step 95: desk calls
`power(1)`, the kernel asks the firmware, OpenSBI, for a reset
(`sbi_reboot`), and QEMU starts the machine again. "Again" means
from the beginning: OpenSBI, then what `-kernel` named. `make run` names
the boot loader (step 28), and the boot loader reads the file `kernel`
from the disk. Which is now the one mk wrote.

So the restart needed no change at all. What step 28 made possible, a
kernel that's a file like any other, this step uses: hobby_os writes its
next kernel, and the machine starts it.

Two things about the outside:

- `make run` puts `build/kernel` on the disk when it's newer than the
  disk (`mkfs.py disk.img $?`): a `make` outside, after a
  change outside, replaces the kernel made inside.
- If the kernel made inside doesn't boot, the boot loader has no other.
  `make run BOOT=build/kernel` starts the one made outside directly,
  without the loader, and from there you can fix the one on the disk.

## The test

`tests/rebuild.py`, after step 123's checks, on a new disk, with the
screen and the boot loader:

- `mk`, so that everything is made once; `echo oops >> traps.hob`;
- desk, the Editor, Ctrl-O `kernel.s`; Ctrl-F finds `0.11 -`, typed over
  with `0.11, made by itself -`;
- F7: mk stops at `hobc -k traps.hob`; the Editor shows `traps.hob` at
  line 156, "Error 1 of 1";
- Shift-End, Backspace, Ctrl-S, F7: "A new kernel: Restart to start it";
- Start, Shut Down, Restart: the loader loads a kernel of the new size,
  and it says "hobby_os 0.11, made by itself - booted on hart";
- `check`: the disk is whole.

`tests/mk.py`: `mk -C sub` runs `sub/Mkfile`'s commands in `sub`; a
folder that isn't there, and `-C` with no folder, are said so.

## Exercises

- After Make writes a kernel, keep the old one as `kernel.old`, and teach
  the boot loader to load `kernel.old` when a key is held at boot.
- Make the status bar say how long mk took.
- Make, then Run: `mk`, then run the program the file belongs to. How
  does the Editor know which one that is? (The Mkfile knows.)
