# Step 3: A shell

**Goal:** type commands and get answers. Our OS becomes something you can
use and explore.

**Code:**
[`src/shell.s`](../src/shell.s) (the shell and its commands),
[`src/console.s`](../src/console.s) (the keyboard buffer),
[`src/string.s`](../src/string.s) (string helpers),
[`src/sbi.s`](../src/sbi.s) (firmware calls: timer, reboot, power off),
[`src/kernel.s`](../src/kernel.s) (start-up, now ends by starting the shell)

## What you'll see

```
hobby_os 0.3 - booted on hart 0, device tree at 0x0000000087e00000

Welcome to hobby_os! Type 'help' to see the commands.

hobby> help
Commands:
  help              show this list
  echo <text>       print the text
  uptime            time since boot
  clear             clear the screen
  peek <address>    show 64 bytes of memory (hex address)
  reboot            restart the computer
  shutdown          power off (this quits QEMU)
hobby> uptime
Up for 0 min 42 s
hobby> peek 0x80200000
0x0000000080200000: 17 51 00 00 13 01 01 e9  .Q......
0x0000000080200008: 2a 84 ae 84 97 12 00 00  *.......
...
```

## A shell needs no screen

A shell reads characters and writes characters. It never draws anything:
your terminal app draws the letters it receives, and sends the keys you
press. The OS and the terminal are linked only by bytes going back and forth
on the serial line, exactly like the terminals of the 1970s, or like a server
you reach over SSH today.

The terminal also understands **escape sequences**: bytes starting with ESC
(character 27) that are commands rather than text. `clear` sends `ESC [2J`
(clear the window) and `ESC [H` (cursor to the top left). In the other
direction, the arrow keys send sequences like `ESC [A`.

## Part 1: getting characters from the interrupt to the shell

In step 2, the UART interrupt echoed characters itself. Now the shell needs
them, and the shell is a long-running loop: it can't run inside an interrupt
handler. (A handler must be short: interrupts are off while it runs, so the
timer would stop ticking while you type, and a crashing command would crash
inside a trap.)

So the work is split:

- The **interrupt handler** only stores each character in a buffer. Fast,
  done.
- The **shell** runs normally, and takes characters from the buffer when it
  wants them.

### The ring buffer

The buffer is a 256-byte array used in a circle, with two indexes:

```
input_buf:  [ . . . h e l l o . . . . . . ]
                    ^tail     ^head
```

- The interrupt handler (the *producer*) writes at `head` and moves it
  forward.
- The shell (the *consumer*) reads at `tail` and moves it forward.
- `head == tail` means empty.
- At the end of the array, an index wraps around to 0. Since 256 is a power
  of two, wrapping is a single instruction: `andi t3, t3, 255`.

Each index is written by only one side, so the two never overwrite each
other's work. This is one of the most common data structures in OS code:
keyboard input, network packets, audio and logs all use ring buffers.

### Sleeping without missing a wakeup

`console_getc` waits for a character. If the buffer is empty, it sleeps with
`wfi` until an interrupt. But look at this sequence:

1. the shell sees that the buffer is empty,
2. **right then**, you press a key: the interrupt handler puts it in the
   buffer,
3. the shell executes `wfi` and goes to sleep, with a character waiting.

It would stay asleep until the next interrupt (the timer, up to a second
later). This bug is called a **lost wakeup**, and it's a classic. The
window is only one instruction wide, so it happens rarely, which makes it
hard to track down.

The fix is to turn interrupts off (with the master switch in `sstatus`)
*before* checking the buffer:

```asm
1:  csrc    sstatus, t5         # interrupts off
    ...check the buffer...
    bne     t1, t2, 2f          # not empty: take a character
    wfi                         # empty: sleep
    csrs    sstatus, t5         # interrupts on: the handler runs now
    j       1b                  # check again
```

Now no interrupt can sneak in between the check and the `wfi`. And `wfi`
still wakes up when an interrupt is *pending*, even with the master switch
off. When we turn interrupts back on, the pending interrupt is handled
immediately, and the loop checks again.

## Part 2: reading a line

`read_line` collects characters in `line_buf` until Enter:

| Key | Sends | What we do |
|-----|-------|------------|
| a letter | its ASCII code | add it to the buffer and echo it |
| Enter | 13 (carriage return) | end the line |
| Backspace | 127 (or 8) | remove the last character, send `\b \b` |
| Ctrl-C | 3 | abandon the line |
| an arrow | `ESC [ A` ... | skip the whole sequence |

Echoing is our job: the terminal doesn't display what you type, it only
sends it. If the OS doesn't echo, you type blind. That's how password
prompts hide what you type: they just don't echo.

Backspace sends `\b \b`: move back one column, print a space over the
character, move back again.

Skipping escape sequences needs a little **state machine**: a variable that
remembers what we've seen so far.

```
                ESC                 '['
   NORMAL  ───────────►  GOT_ESC ───────►  IN_SEQ
     ▲                     │                  │
     │    anything else    │                  │ a character from '@' to '~'
     └─────────────────────┴──────────────────┘   (the end of the sequence)
```

Without it, pressing the up arrow would insert `[A` into your command.

## Part 3: running the command

### Splitting the line

`execute_line` skips leading spaces, finds the end of the first word, and
writes a 0 byte there. The line becomes two strings in the same buffer:

```
before:  "peek 0x80200000\0"
after:   "peek\00x80200000\0"
          ^cmd  ^args
```

No copying, just one byte changed. C's `strtok` works the same way.

### The command table

Instead of a long chain of "is it help? is it echo? ...", the commands are
**data**: a table of records, one per command, each holding four addresses:

```asm
commands:
    .dword name_help,  name_help,  desc_help,  cmd_help
    .dword name_echo,  usage_echo, desc_echo,  cmd_echo
    ...
    .dword 0
```

| Offset | Field | Example |
|--------|-------|---------|
| 0 | name to type | `"peek"` |
| 8 | usage, for `help` | `"peek <address>"` |
| 16 | description, for `help` | `"show 64 bytes of memory"` |
| 24 | function to run | `cmd_peek` |

`execute_line` walks the table comparing names, and calls the matching
function through its address:

```asm
    ld      t0, CMD_FUNC(s2)    # t0 = the function's address
    mv      a0, s1              # a0 = the arguments
    jalr    t0                  # call it
```

`jalr` ("jump and link register") is `call` for an address held in a
register. That's a **function pointer**: the same idea behind C++ virtual
methods, and the way the kernel will later call the right driver for a file.

The benefits: `help` builds its list by walking the same table, so it is
never out of date, and adding a command means writing a function and adding
one line.

## The commands

- **`echo <text>`** prints its arguments.
- **`uptime`** reads `ticks`, which the timer interrupt increases every
  second. Two independent pieces of code sharing one variable.
- **`clear`** sends the escape sequence.
- **`peek <address>`** shows raw memory, in hex and as text. `parse_hex` in
  [`string.s`](../src/string.s) converts the typed text into a number. This
  is your microscope for exploring the machine (see below).
- **`reboot`** and **`shutdown`** ask the firmware through the SBI's
  "system reset" extension, with `ecall`, like the timer.

## Explore the machine with `peek`

- `peek 0x80200000`: the start of our kernel, as raw machine code. Compare
  with `make dump`: the first instruction, `auipc sp,0x5`, is the bytes
  `17 51 00 00` (stored lowest byte first, *little-endian*: the instruction
  is `0x00005117`).
- `peek` the device tree address shown at boot: it starts with
  `d0 0d fe ed`, the "magic number" of every device tree. Further in, you'll
  find text like `riscv-virtio` and `ns16550a` (our UART). This is how
  real kernels discover the hardware, instead of hard-coding addresses like
  we do.
- `peek 0x1000`: QEMU's boot ROM, the very first code the CPU runs at power
  on, before OpenSBI. A few instructions, followed by data where you can
  spot three addresses, stored little-endian: `00 00 00 80` is `0x80000000`
  (where OpenSBI is), `00 00 e0 87` is `0x87e00000` (the device tree), and
  `00 00 20 80` is `0x80200000` (our kernel). That's the whole hand-over
  chain: ROM → OpenSBI → us.
- `peek 0x80000000`: OpenSBI's memory, which supervisor mode isn't allowed
  to touch. **Kernel panic** with a load access fault. Because the shell
  runs inside the kernel, one bad memory access takes down the whole system.
  Once we have user mode (step 7), a misbehaving program will be stopped
  while the OS carries on. That's the main reason operating systems
  separate the kernel from programs.

A word of warning: reading a device's registers can have **side effects**.
`peek 0x10000000` reads the UART's receive register, which takes a waiting
character out of it. For hardware, a read isn't always "just looking".

## Try it

```bash
make run
```

Things to try:

- **Add a command.** Write `cmd_hello` that prints a greeting, add a line
  to the table, and run `help`. The new command shows up by itself.
- **`add <a> <b>`**: add two hex numbers. `parse_hex` stops at a space, so
  call it, then `skip_spaces` past the first number, then call it again.
- **Command history**: keep the previous line, and bring it back when the
  up arrow (`ESC [A`) arrives, instead of ignoring it.
- **Find the lost wakeup**: remove the `csrc sstatus, t5` in
  `console_getc`. Does typing still work? Almost always: the window is one
  instruction wide. That's why these bugs are dangerous.

## Next

The kernel has been using memory freely: a fixed stack, fixed buffers. In
step 4 we'll start **managing memory**: work out how much RAM there is, and
hand it out in 4 KiB pages, the building block for everything that follows
(running programs, file buffers, virtual memory).
