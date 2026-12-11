# Step 32: a keyboard

**Goal:** type in the window. `make screen` gives the machine a virtio
keyboard too. Its keys become characters for the shell, exactly as if
they'd been typed in the terminal, so everything works with it: the shell,
the programs, Ctrl-C, the editor and its arrows.

**Code:** [`src/virtio.hob`](../src/virtio.hob) (the keyboard's driver,
at the end), [`src/keyboard.s`](../src/keyboard.s) (its state, and the
glue), [`src/plic.s`](../src/plic.s) (its interrupt),
[`src/screen.hob`](../src/screen.hob) (an answer for the editor),
[`tools/machine.py`](../tools/machine.py) (typing, from a test),
[`tests/screen.py`](../tests/screen.py)

## What you'll see

```bash
make screen
```

Click in the window and type. The boot messages have one more line:

```
Screen: 1024 x 768 pixels (virtio-gpu)
Keyboard: QEMU Virtio Keyboard
Disk: 2048 KiB (virtio)
```

The terminal still works too, at the same time: a character typed in
either place goes to the same shell. Try `edit hello.txt` in the window:
the editor now uses the whole screen, 85 columns by 42 rows.

## Keys, not characters

A serial port sends characters: the terminal on your computer has already
turned your keys into `A`, `a` or `\x03`. A keyboard sends **keys**: "key
30 went down", "key 42 went down", "key 30 went up". Which character that
makes is the operating system's business. Key 30 is the key where an
American keyboard has an A, whatever your keyboard prints on it; and
whether it makes `a`, `A` or Ctrl-A depends on the other keys held down.

QEMU's virtio keyboard sends **events** of 8 bytes, the same as Linux's
input events:

| field | size | |
|---|---|---|
| `type` | 16 bits | `EV_KEY` (1) for a key; `EV_SYN` (0), "that's all for now" |
| `code` | 16 bits | which key: Linux's numbers, `KEY_A` = 30, `KEY_LEFTSHIFT` = 42 |
| `value` | 32 bits | 1 pressed, 0 released, 2 repeated while held down |

Typing a capital A sends four events, plus an `EV_SYN` after each:

```
EV_KEY 42 1     Shift down
EV_KEY 30 1     A down          -> 'A'
EV_KEY 30 0     A up
EV_KEY 42 0     Shift up
```

## A device that talks first

The disk and the GPU only answer: we put a request in the queue, the
device writes its answer, done. A keyboard talks when *it* wants, when
you press a key. But a virtio device can only write into memory we gave
it, in a buffer from its queue. So the driver gives it buffers in advance:

1. At boot, `kbd_init` puts 16 descriptors in the queue, each pointing at
   an 8-byte `InputEvent` in the `Keyboard` structure, marked
   `DESC_F_WRITE` (the device writes there), and offers all 16 in the
   available ring.
2. On a key, the device takes the next buffer, writes the event into it,
   puts its number in the used ring, and interrupts.
3. `kbd_interrupt` acknowledges the interrupt, then takes each used
   buffer (`virtio_take`, the same function the GPU uses), handles its
   event, and offers it again (`virtio_submit`).

16 buffers are 16 events: four keys, each down and up with an `EV_SYN`
after each. If the driver were slow,
the device would keep the next events for later. It isn't: each event
takes a few hundred instructions.

It's the same `Device` and `Queue` as the GPU's, from the same
`virtio_start`, in the same file. The keyboard part is 200 lines of Hob.

## Which device is the keyboard?

An input device is virtio device 18, and so are a mouse and a tablet. Its
**configuration space** says which: write a question in its first two
bytes (`select`, `subsel`), and read the answer's size and the answer.

- `select = 0x01` (`ID_NAME`): its name, `QEMU Virtio Keyboard`, which
  the kernel prints at boot.
- `select = 0x11` (`EV_BITS`), `subsel = EV_KEY`: which keys it can
  send, one bit per key code.

`kbd_init` takes the first device 18 with an A key: a keyboard, not a
mouse.

## From keys to characters

`kbd_event` keeps one `bool` per key code, `down`, so that it knows
whether Shift and Ctrl are held when a key arrives. Then, for a key going
down:

- **Caps Lock** flips `caps`, and types nothing.
- **The keys a terminal sends a sequence for** send that sequence:
  the arrows `ESC [ A` to `ESC [ D`, Home `ESC [ H`, End `ESC [ F`,
  Delete `ESC [ 3 ~`, Page Up and Down `ESC [ 5 ~` and `ESC [ 6 ~`. The
  editor already understands those, from the terminal.
- **The other keys** are looked up in a table, `kbd_layout`: one string
  for the codes 0 to 57 (the space bar), another with Shift. It's an
  American layout. Enter gives `\r` and Backspace 127, as a terminal does.
- **Caps Lock** then flips the case of a letter, and only a letter: Shift
  with Caps Lock gives lower case, as on your computer.
- **Ctrl** with a letter keeps its 5 lowest bits: `c` is 99, binary
  `1100011`, and `99 & 31` is 3, Ctrl-C. That's where control characters
  come from: Ctrl-A is 1, Ctrl-S is 19, Ctrl-Q is 17.

Each character goes to `console_input`, the function the UART's interrupt
calls with what arrives from the terminal (step 5). From there on, nothing
knows where it was typed: Ctrl-C stops the program in the foreground, the
shell gets its line, the editor its keys.

A key held down repeats: QEMU sends `value = 2` again and again, and a
repeat is a key going down too.

## One more interrupt

The keyboard's interrupt goes through the PLIC, like the UART's and the
disk's: number 3, its virtio slot (2) plus one. `keyboard_init` stores it
in `keyboard_irq`; `plic_init` gives it a priority and enables it;
`plic_handle_interrupt` calls `keyboard_interrupt` when it comes.

That interrupt can print: Ctrl-C while a program runs prints `^C`. If it
came while the kernel was in the middle of drawing a character of a
program's output, `screen_putc` would run twice at the same time, on the
same screen, with its half-changed state. So `display_putc` and
`display_flush` now switch interrupts off while they work (`csrrci
sstatus, SIE`, then put back what was there). They're short: a character
is a few hundred instructions, and a flush a few milliseconds at most.

## Two terminals, one question

The editor asks the terminal for its size: it moves the cursor to row
999, column 999, which a terminal stops at its last row and column, then
sends `ESC [ 6 n`, "where's the cursor?". The terminal answers as if
typed: `ESC [ 24 ; 80 R`. Without an answer within a second, the editor
uses 24 × 80.

The screen didn't answer. So the editor waited a second, and its first key
was eaten as a wrong answer. And with `make screen`, your terminal *did*
answer, with its own size: 50 rows by 200 columns, say, on a screen of 42
by 85.

Now the screen answers, at once, with its cursor (`scr_escape` in
`screen.hob`, through `console_input` too): the editor gets
`ESC [ 42 ; 85 R` first, and uses the whole screen. Your terminal's
answer comes a few milliseconds later, and the editor would read it as
keys: Esc, then `50;200R` typed into the file. So the editor's `read_key`
(`user/edit.hob`) now reads a whole `ESC [ digits ; digits R` and
ignores it.

## Testing a keyboard

QEMU's control interface can press keys too: `input-send-event`, with
QEMU's names for keys (`a`, `shift`, `ret`, `bracket_left`, `up`).
`tools/machine.py` adds:

- `press("ctrl", "c")`: press keys together, then let them go;
- `type_text("Hello!")`: type text on an American keyboard, with Shift
  for capitals and the symbols above the digits;
- `type_command("echo hi")`: type a command and Enter, then wait for the
  prompt on the serial port, like `command()`.

`tests/screen.py` types a command with every symbol and checks what
`echo` printed, then checks Backspace, Caps Lock, Ctrl-C on `spin`, and
the editor: typing, the arrows, Home and End, the size it uses, a late
answer from a second terminal, Ctrl-S and Ctrl-Q.

## The cost

| | |
|---|---|
| the kernel | 40,992 → 45,088 bytes |
| a key | 4 events (down, up, an `EV_SYN` after each) and 2 interrupts |

## Try it

```bash
make screen
```

In the window:

```
hobby> echo Hello, World!
hobby> spin
```

Ctrl-C stops `spin`. Then:

```
hobby> edit hello.txt
```

Move with the arrows, type, Ctrl-S to save, Ctrl-Q to quit. Type in the
terminal too, at the same time.

### Exercises

- **Your layout**: if your keyboard isn't American, `@` isn't where
  `kbd_layout` thinks. Add your layout, and a command to choose it.
- **Alt**: a terminal sends Alt-x as `ESC x`. Add it, and an Alt shortcut
  to the editor.
- **Function keys**: F1 is code 59, and a terminal sends `ESC O P` for
  it. Add F1 to F4, and make F1 show the editor's help.
- **Num Lock and the keypad**: codes 71 to 83. Which characters, with and
  without Num Lock?
- **A lost key**: what happens if you type faster than the shell reads?
  Where are characters kept, and where would they be lost first: in the
  device's 16 buffers or in the console's 256 bytes?

## Next

The shell has a screen and a keyboard. Next, programs get them too: a
system call that hands a program the screen's pixels to draw on, and one
that gives it the keys as they go down and up, not as characters. A game
needs to know that a key is *held*.
