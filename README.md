# hobby_os

A small operating system for 64-bit RISC-V, written from scratch in assembly,
one step at a time, with a lesson for every step. Its programs are now
written in its own language, Hob, and compiled inside the OS itself, by a
compiler written in Hob that compiles itself. And the OS rebuilds itself:
its kernel is assembled inside it, by an assembler written in Hob, and
parts of the kernel are written in Hob too.

## Running it

You need QEMU and Python 3. hobby_os builds itself, inside QEMU, starting
from a kernel and a compiler kept in `seed/` (see
[docs/26-seed-kernel.md](docs/26-seed-kernel.md)):

```bash
sudo apt install qemu-system-misc   # Debian/Ubuntu
brew install qemu                   # macOS
```

GNU's tools for RISC-V are optional: the assembler's tests compare hobby_os's
assembler with them, `make dump` and `make disasm` use their `objdump`, and
`tools/seedcheck.py` starts from them.

```bash
sudo apt install binutils-riscv64-unknown-elf                       # Debian/Ubuntu
brew tap riscv-software-src/riscv && brew install riscv-tools       # macOS
```

Then:

```bash
make run
```

The OS talks to you through the serial console, which is your terminal.
Type `help` to see the commands. Quit with `shutdown`, or with
**Ctrl-A, then X**.

```bash
make screen
```

does the same with a screen and a keyboard: QEMU opens a window, and
hobby_os shows there what it shows in the terminal, and you can type in
either (see [docs/31-screen.md](docs/31-screen.md) and
[docs/32-keyboard.md](docs/32-keyboard.md)). There, `sketch` draws with
the arrow keys ([docs/33-graphics.md](docs/33-graphics.md)), and `rally`
is a game: two paddles and a ball, against the computer or a friend
([docs/34-rally.md](docs/34-rally.md)).

The first `make run` creates `disk.img`, the OS's disk, with the files from
the `disk/` folder and the programs from `user/`. Most of those are written
in Hob, the OS's own language, and `make` compiles them **inside hobby_os**:
it boots it in QEMU to run the compiler there (see
[docs/16-programs-in-hob.md](docs/16-programs-in-hob.md)). Their sources are
on the disk too: `edit edit.hob`, then `hobc edit.hob`, rebuilds the editor
from inside itself. Type a program's name to
run it (`ls` lists them); `edit <file>` opens the text editor, and
`tokens wc.hob` shows how the Hob compiler's lexer reads a source file,
and `hobc primes.hob` compiles a Hob program (then run it: `primes`; try
`guess.hob`, `wc.hob` (`wc hello.txt`) and `words.hob` (`words hobbyfs.txt`)
too). `hobc hobc.hob` makes the compiler compile itself: `cp hobc hobc.old`
first, then `cmp hobc hobc.old` says it's the same file. `make disasm PROG=primes` shows the machine code it produced.
`asm evil2 lib.s evil.s` assembles a program written in assembly, with
hobby_os's own assembler (`cmp evil evil2`: the same file), and
`asm @kernel.args` assembles the kernel, and `reboot` boots it: QEMU starts
a boot loader, which loads the file `kernel` from the disk (see
[docs/28-boot-loader.md](docs/28-boot-loader.md)).
`mkdir work`, then `cd work`, makes a folder and goes in (see
[docs/29-folders.md](docs/29-folders.md)).
`hobc -k dtb.hob` compiles a part of the kernel written in Hob into
`dtb.s`, for `asm @kernel.args` (see
[docs/30-kernel-in-hob.md](docs/30-kernel-in-hob.md)).
`hobc -t words.hob` compiles the tests at the end of `words.hob` into
`words_test`, which runs them (see [docs/71-tests.md](docs/71-tests.md)).
`hobc mandel.hob`, then `mandel`, draws the Mandelbrot set with floats (see
[docs/72-floats.md](docs/72-floats.md)).
`ps` shows how much memory each program has: a few pages, since its stack
grows as it's used (see [docs/73-stacks-that-grow.md](docs/73-stacks-that-grow.md)),
and its file is read as it runs; `spin &` three times, and the three share
their pages (see [docs/75-copy-on-write.md](docs/75-copy-on-write.md)).
hobby_os is on QEMU's network: `ping 10.0.2.2`, and `host example.com`
asks a DNS server for a name's address (see
[docs/41-udp.md](docs/41-udp.md)). `get 10.0.2.2:8000/` fetches a page
from a web server on your computer (`python3 -m http.server 8000`), and
`serve` is a web server: start hobby_os with
`make run NETDEV=user,id=net0,hostfwd=tcp:127.0.0.1:8080-:80`, type
`serve`, and open <http://localhost:8080/> in your browser (see
[docs/42-tcp.md](docs/42-tcp.md)).
`nc 10.0.2.2 7000` is a connection you type into, and whose answers are
printed; `nc -l 7000` waits for one (see [docs/79-nc.md](docs/79-nc.md)).
What you write on the disk from inside hobby_os is
kept across runs; when you change a program, `make run` replaces just that
file. `make newdisk` recreates the disk from scratch (erasing what you
wrote).

`make test` runs the Hob compiler's tests, the assembler's, the boot
loader's and the file system's, in hobby_os: see [tests/README.md](tests/README.md). The compiler itself is built from
`seed/hobc`, a compiler kept in the repository, in three stages: see
[docs/19-self-hosting.md](docs/19-self-hosting.md).

## The lessons

Each step has a lesson in `docs/`:

| Step | What it adds | Lesson |
|------|--------------|--------|
| 1 | A kernel that prints a message on the serial port | [docs/01-hello-riscv.md](docs/01-hello-riscv.md) |
| 2 | Traps: exceptions, a timer interrupt, keyboard input | [docs/02-traps.md](docs/02-traps.md) |
| 3 | A shell: line editing, a command table, exploring memory | [docs/03-shell.md](docs/03-shell.md) |
| 4 | Memory: reading the device tree, a page allocator | [docs/04-memory.md](docs/04-memory.md) |
| 5 | Virtual memory: Sv39 page tables, memory protection | [docs/05-paging.md](docs/05-paging.md) |
| 6 | A virtio disk driver and HobbyFS, a FAT-style file system | [docs/06-disk.md](docs/06-disk.md) |
| 7 | User mode: programs on the disk, system calls, protection | [docs/07-user-mode.md](docs/07-user-mode.md) |
| 8 | Multitasking: processes, a scheduler, background programs | [docs/08-multitasking.md](docs/08-multitasking.md) |
| 9 | A full-screen text editor (escape sequences, a gap buffer) | [docs/09-editor.md](docs/09-editor.md) |
| 10 | The Hob lexer: cutting source code into tokens | [docs/10-lexer.md](docs/10-lexer.md) |
| 11 | Expressions: precedence, and the first machine code | [docs/11-expressions.md](docs/11-expressions.md) |
| 12 | Statements and functions: two passes, stack frames, calls | [docs/12-statements.md](docs/12-statements.md) |
| 13 | Types: integer sizes, type checking, constants, pointers | [docs/13-types.md](docs/13-types.md) |
| 14 | Arrays, slices and strings; `import`, and a library in Hob | [docs/14-slices.md](docs/14-slices.md) |
| 15 | Structures: fields, layout and alignment, a linked list | [docs/15-structs.md](docs/15-structs.md) |
| 16 | The OS's programs in Hob (the editor too), compiled inside hobby_os | [docs/16-programs-in-hob.md](docs/16-programs-in-hob.md) |
| 17 | The compiler in Hob, part 1: the lexer, and `tokens` | [docs/17-lexer-in-hob.md](docs/17-lexer-in-hob.md) |
| 18 | The compiler in Hob, part 2: all of it, writing the same bytes (`hobc1`) | [docs/18-compiler-in-hob.md](docs/18-compiler-in-hob.md) |
| 19 | The compiler compiles itself: a seed, three stages, the assembly compiler removed | [docs/19-self-hosting.md](docs/19-self-hosting.md) |
| 20 | A better code generator: temporaries in registers, immediates, a peephole | [docs/20-temporaries.md](docs/20-temporaries.md) |
| 21 | Variables in registers: callee-saved registers, choosing them, one epilogue; a profiler | [docs/21-registers.md](docs/21-registers.md) |
| 22 | A hash table for names: hash functions, collisions, linear probing, load factor | [docs/22-hash-table.md](docs/22-hash-table.md) |
| 23 | Compare and branch: conditions as jumps, && and || as jumps, branches that don't reach | [docs/23-branches.md](docs/23-branches.md) |
| 24 | An assembler in Hob: instruction formats, two passes, `li`, sections and layout, the same bytes as GNU | [docs/24-assembler.md](docs/24-assembler.md) |
| 25 | The kernel assembled inside hobby_os: `.include`, linker scripts, flat binaries, response files | [docs/25-kernel.md](docs/25-kernel.md) |
| 26 | hobby_os boots the kernel it built: a seed kernel, two stages, no GNU tools needed | [docs/26-seed-kernel.md](docs/26-seed-kernel.md) |
| 27 | Compressed instructions: 2-byte forms, branches sized by their distance, measure passes, ties | [docs/27-compressed.md](docs/27-compressed.md) |
| 28 | A boot loader: the kernel loaded from HobbyFS, position-independent code, polling the disk | [docs/28-boot-loader.md](docs/28-boot-loader.md) |
| 29 | Folders: entries with a type, paths normalized as text, a current folder per process | [docs/29-folders.md](docs/29-folders.md) |
| 30 | Parts of the kernel in Hob: `hobc -k`, a `.s` file instead of an object file, calling conventions, panics in the kernel | [docs/30-kernel-in-hob.md](docs/30-kernel-in-hob.md) |
| 31 | A screen: a virtio GPU driver in Hob, a framebuffer, a font, a text console that draws later, escape sequences | [docs/31-screen.md](docs/31-screen.md) |
| 32 | A keyboard: a device that talks first, key codes to characters, Shift, Caps Lock and Ctrl, two terminals answering one question | [docs/32-keyboard.md](docs/32-keyboard.md) |
| 33 | Graphics for programs: the framebuffer in a program's memory, a page it doesn't own, key events, a graphics library, frames | [docs/33-graphics.md](docs/33-graphics.md) |
| 34 | A game, rally: a game loop, states, moving in pixels per frame, collisions without tunnelling, a beatable computer, random numbers | [docs/34-rally.md](docs/34-rally.md) |
| 35 | File descriptors: open, read, write, close; a table per process and one for the kernel; standard input and output; a line discipline | [docs/35-file-descriptors.md](docs/35-file-descriptors.md) |
| 36 | Redirection: `<`, `>`, `>>`; the command line parsed in Hob; quotes; the shell's own commands captured into files | [docs/36-redirection.md](docs/36-redirection.md) |
| 37 | Pipes: a ring buffer between two Files, readers and writers that sleep, broken pipes; process groups for Ctrl-C | [docs/37-pipes.md](docs/37-pipes.md) |
| 38 | Small tools that fit together: `cat` becomes a program, `grep`, `head`, `sort` (a merge sort), `tee` | [docs/38-tools.md](docs/38-tools.md) |
| 39 | A network card: virtio-net, Ethernet frames, ARP and its cache; QEMU's user-mode network | [docs/39-network-card.md](docs/39-network-card.md) |
| 40 | IP and ping: packets, the Internet checksum, routing through the gateway; ICMP echo, both ways | [docs/40-ping.md](docs/40-ping.md) |
| 41 | UDP and sockets: ports, datagrams through file descriptors; `host` asks a DNS server, `udp` talks and listens | [docs/41-udp.md](docs/41-udp.md) |
| 42 | TCP: the handshake, sequence numbers, acknowledgments, windows, sending again; `accept`; HTTP: `get` fetches pages, `serve` is a web server | [docs/42-tcp.md](docs/42-tcp.md) |
| 43 | Programs start programs: `spawn` and `wait`, parents and orphans; `time`, and a `serve` per connection | [docs/43-spawn.md](docs/43-spawn.md) |
| 44 | Folders and pipes for programs: `pipe`, `chdir`, `getcwd`, `list`, `mkdir`, `remove`; `ls`, `mkdir`, `rm`, `echo`, `pwd`; a 4 MiB disk | [docs/44-folders.md](docs/44-folders.md) |
| 45 | `sh`, a shell in Hob: job control (a group of its own, the keyboard, catching Ctrl-C), `kill`, `processes`; `ps` | [docs/45-sh.md](docs/45-sh.md) |
| 46 | Logging in over the network: `remote` and `login` start `sh` on a connection; a program's error output; a broken connection stops its writer | [docs/46-remote.md](docs/46-remote.md) |
| 47 | Waking the other harts (SBI's HSM), a stack and `tp` for each, parked until an IPI; atomic instructions in `asm`; spinlocks; `harts`, `race` | [docs/47-harts.md](docs/47-harts.md) |
| 48 | Programs on every hart: a scheduler per hart, the big kernel lock, idle harts nudged; `make test` on 4 harts | [docs/48-big-lock.md](docs/48-big-lock.md) |
| 49 | Measured: what each hart did (`harts`, system call 29); `burn` and `bench`: computing scales, system calls don't (Amdahl's law); a lost wakeup, a thundering herd, tickless idle harts | [docs/49-measured.md](docs/49-measured.md) |
| 50 | A block cache: sectors read stay in memory (1 MiB, a hash table, LRU), writes go through; `cache`; `tests/cache.py` | [docs/50-block-cache.md](docs/50-block-cache.md) |
| 51 | A disk that sleeps: the file system's own lock (a recursive sleep lock), the disk waited for without the kernel lock, a woken process run at once; names on the stack; `tests/sleeps.py` | [docs/51-disk-sleeps.md](docs/51-disk-sleeps.md) |
| 52 | System calls without the big lock: `uptime`, `sbrk`, `getcwd` skip it; the page allocator's own spinlock; `burn -l`, `burn -m` | [docs/52-without-the-lock.md](docs/52-without-the-lock.md) |
| 53 | Pulling the plug: `powercut` (the power goes out after n disk writes), `check` (is the file system whole?, in Hob); what a crash breaks, cut after cut; `tests/crash.py` | [docs/53-pulling-the-plug.md](docs/53-pulling-the-plug.md) |
| 54 | A journal: the file system's blocks written to the disk twice, first into a journal, then a header that decides; replayed at boot, by `mkfs.py` and read through by the boot loader; file contents directly, never into blocks freed by the change | [docs/54-journal.md](docs/54-journal.md) |
| 55 | The journal's cost: only the FAT's blocks that changed are written (a new file: 69 writes -> 7); `journal`; many changes, then a boot | [docs/55-journal-cost.md](docs/55-journal-cost.md) |
| 56 | `enum` and `switch`: types whose values have names; no fall-through, every value's case or `else`, compares or a jump table; the compiler's constants become enumerations | [docs/56-enum-and-switch.md](docs/56-enum-and-switch.md) |
| 57 | `for x: T in s`: each element of a slice or an array, or a pointer to each; loops with names, for `break` and `continue` | [docs/57-for-each-and-loop-names.md](docs/57-for-each-and-loop-names.md) |
| 58 | `defer`: a statement run when its block is left (its end, `return`, `break`, `continue`), compiled again at each way out from the lexer's saved state; interrupts restored once in `net.hob` | [docs/58-defer.md](docs/58-defer.md) |
| 59 | `try`: a function's last result is its error (negative, or a "why not" text); `try f(...)` gives the other results, or passes the error on; in the kernel's files and `dns.hob` | [docs/59-try.md](docs/59-try.md) |
| 60 | Structures as values: copied with `=`, passed, returned (the caller's place in `t2`), literals `Point { x: 1, y: 2 }`, `for` by value; in `words.hob` | [docs/60-struct-values.md](docs/60-struct-values.md) |
| 61 | Constant expressions: `const HALF: i64 = SIZE / 2;`, constants in any order and from any file, read when needed; arrays' lengths and globals' values as calculations; tables `[_]T` whose length is counted | [docs/61-constant-expressions.md](docs/61-constant-expressions.md) |
| 62 | Tagged unions: `union Shape { circle: i64, empty }`, made with `Shape.circle(2)`, read with `match` (every variant, or an `else`); the editor's keys | [docs/62-unions-and-match.md](docs/62-unions-and-match.md) |
| 63 | Functions as values: `fn(i64) -> i64` types, a function's name without `(` is its address, any such value can be called (`jalr`), tables of functions in globals; the shell's commands | [docs/63-function-values.md](docs/63-function-values.md) |
| 64 | Methods: `fn Point.move_by(p: *Point, ...)`, called `p.move_by(1, 2)` with the address taken for you; on structures, unions and enumerations; `try` on any call; the screen's and the editor's helpers as methods | [docs/64-methods.md](docs/64-methods.md) |
| 65 | More than 8 registers: arguments and results past `a7` go through slots of the caller's frame (`t1`, `t2` give their address); 16 parameters and 16 results at most | [docs/65-many-args.md](docs/65-many-args.md) |
| 66 | Pointers that can't be null: `*T` never is, `?*T` can be and must be checked first (`if p != null`: the compiler narrows it); `p as *T` checks at run time; `-> !` for functions that never return. hobc, the kernel and the programs move to `?*T` | [docs/66-non-null-pointers.md](docs/66-non-null-pointers.md) |
| 67 | Error messages show the line and a `^` under the column; a missing `;` is reported after the token before it; type errors don't stop hobc: one per line, 20 at most | [docs/67-error-messages.md](docs/67-error-messages.md) |
| 68 | A panic prints the calls that led to it, with each function's file and line: the frames are a chain, and the compiler adds a table of its calls to the program | [docs/68-stack-traces.md](docs/68-stack-traces.md) |
| 69 | `hobc -k` writes the structures' sizes and offsets for the assembly, which drops its copies and their checks; `static_assert` checks at compile time | [docs/69-offsets-and-checks.md](docs/69-offsets-and-checks.md) |
| 70 | `csr_read`, `csr_write`, `csr_set`, `csr_clear`: the control registers from Hob; the kernel's trap handler and its frame move to Hob, the entry stays assembly | [docs/70-control-registers.md](docs/70-control-registers.md) |
| 71 | `test "..." { ... }` blocks in a file, `expect(condition)`; `hobc -t` writes a program that runs them, with `disk/testing.hob`; `words.hob` gets tests | [docs/71-tests.md](docs/71-tests.md) |
| 72 | `f64`: literals read exactly with big integers, `+ - * /`, comparisons, `as`; the kernel turns the floating-point unit on and saves each program's registers; asm learns `fld` and `fsd`; `math.hob`, `mandel.hob` | [docs/72-floats.md](docs/72-floats.md) |
| 73 | Stacks that grow: one page at the start, the others mapped at a page fault, up to 8 MiB; "stack overflow"; `fault.hob`; a frame of 1 MiB; `ps` shows each program's memory | [docs/73-stacks-that-grow.md](docs/73-stacks-that-grow.md) |
| 74 | Programs read from the disk as they run: a page of the file at its first touch; a file replaced while its program runs keeps its old blocks until the program ends; `check` counts them | [docs/74-programs-on-demand.md](docs/74-programs-on-demand.md) |
| 75 | Copies of a program share their file's pages, marked COW: a write copies the page; `check_user_write` for the kernel's writes; `ps` counts a shared page's share | [docs/75-copy-on-write.md](docs/75-copy-on-write.md) |
| 76 | Namespaces: each file has its own names, `io.print` is io.hob's; a plain name is the file's own, or the only file's that has it; the lexer reads `io.print` as one name | [docs/76-namespaces.md](docs/76-namespaces.md) |
| 77 | `f32`: floats in 4 bytes, with the f64's instructions in their `.s` form; `as` between the floats; a constant f64 becomes the nearest f32 where one is expected, rounded with integers | [docs/77-f32.md](docs/77-f32.md) |
| 78 | Generic functions: `fn max[T](a: T, b: T) -> T`, one copy per set of types (`max[i64]`), the types said or found from the arguments; hobc gets room for 2048 names, and a new seed | [docs/78-generics.md](docs/78-generics.md) |
| 79 | `nc`, "netcat": a TCP connection typed into and printed, `nc 10.0.2.2 7000` or `nc -l 7000`; two things at once with two programs: cat sends, nc prints | [docs/79-nc.md](docs/79-nc.md) |
| 80 | `sort`, again: `disk/order.hob`, one generic merge sort for any type, called as `order.sort`; `sort -n` and `sort -c`; `words` uses it too, next to its own `sort` | [docs/80-sort.md](docs/80-sort.md) |
| 81 | Generic structures: `struct List[T]`, `List[i64]` a structure of its own, laid out when it's first written; methods `fn List[T].push`, made for each instance that calls them | [docs/81-generic-structures.md](docs/81-generic-structures.md) |
| 82 | Private names: one that starts with `_` is its file's own; `import "lexer" as lx;`, a file's name of our choice, in the file that says it | [docs/82-private-names.md](docs/82-private-names.md) |
| 83 | Unused code left out: hobc walks the calls from `main` and keeps only the functions it reaches (hello: 11,911 bytes, now 1,381) | [docs/83-unused-code.md](docs/83-unused-code.md) |
| 84 | Floats in float registers: a float variable in `fs1`-`fs11`, operands read where they are, results waiting in `ft2`-`ft5`; `sqrt` built in (`fsqrt.d`). The Mandelbrot loop: 68 instructions a round, now 23 | [docs/84-float-registers.md](docs/84-float-registers.md) |
| 85 | `poll`: wait until one of several descriptors can be read (a pipe, a socket, the keyboard, whose line is edited while poll waits); `wakeup` wakes every poller, which looks again. nc becomes one loop | [docs/85-poll.md](docs/85-poll.md) |
| 86 | TCP's half-close: `shutdown(fd)` sends FIN and keeps reading until the other end's; a socket its program still holds isn't freed under it. nc tells the other end when your input ends | [docs/86-half-close.md](docs/86-half-close.md) |
| 87 | `fork()`: a copy of the running program, its memory shared copy on write (heap and stack too, now), its registers, its descriptors; the child gets 0, the parent its PID | [docs/87-fork.md](docs/87-fork.md) |
| 88 | Read-only code: hobc's programs start with a header, their data apart, their code from a page boundary on; the kernel maps it R X, never W, and a store there kills the program. (And a hobc bug: a slice of a constant pointer) | [docs/88-read-only-code.md](docs/88-read-only-code.md) |
| 89 | A chat server: `chat`, one program serving up to 4 connections with `poll`, lines that arrive in pieces, names, `/who`, and its own console; newcomers wait while it's full | [docs/89-chat.md](docs/89-chat.md) |
| 90 | `uniq` (`-c`, `-d`, `-u`), `sort -k` (by a line's Nth word on, with `-n` too) and `wc -l` (`-w`, `-c`): small tools for pipes, `sort \| uniq -c \| sort -n -r` | [docs/90-uniq.md](docs/90-uniq.md) |
| 91 | A mouse: QEMU's virtio tablet, where the pointer is (system call 33) and its buttons and wheel as key events; programs draw the pointer, `gfx_pointer_show`/`hide`; `sketch` draws with it | [docs/91-mouse.md](docs/91-mouse.md) |
| 92 | A font for windows: DejaVu Sans drawn in pixels by FreeType (`tools/mkfont.py`), as text files of `#` and `.`, `sans.font` and `sans_bold.font`; `gfx_font_load`, `f.draw`, `f.width`: letters as wide as they need | [docs/92-fonts.md](docs/92-fonts.md) |
| 93 | A desktop: `desk`, windows in a list bottom first, each part of the screen painted again from the bottom up inside a clip (`gfx_clip`); drag by the title, click to raise, the X to close; a taskbar with a start button and a clock: QEMU's real-time clock (system call 34), `calendar.hob`, and `date` | [docs/93-desktop.md](docs/93-desktop.md) |
| 94 | Windows that change: minimize (a taskbar button for each window, in the order they opened), maximize and restore (its button or a double click), resize by its edges and corners, the pointer a double arrow there (pointer shapes with hot spots in gfx.hob); the active window | [docs/94-windows.md](docs/94-windows.md) |
| 95 | A start menu: menus as data, a stack of open menus, submenus that open on hover, text written upward; a system call to power off or restart | [docs/95-start-menu.md](docs/95-start-menu.md) |
| 96 | Buttons, and a calculator: a window's events (press, move, release, keys) and capture, push buttons that act on release, a layout that shares the room; the arithmetic in `disk/calc.hob`, tested without a screen | [docs/96-calculator.md](docs/96-calculator.md) |
| 97 | A text editor in a window: `disk/text.hob` (one array, lines found when needed), a cursor in a proportional font, a menu bar with File, a dialog for a file's name, a scroll bar, a status bar; windows found by their program, buttons in any window | [docs/97-editor.md](docs/97-editor.md) |
| 98 | Memory that processes share: `share(key, size)` and `unshare` (system calls 36 and 37), regions in a kernel table that says which slot has each where, freed when the last one unshares or ends; `mem` counts them | [docs/98-shared-memory.md](docs/98-shared-memory.md) |
| 99 | 16 file descriptors a process (in its record's end now), 64 open files, `poll` on up to 16; `gfx_surface(pixels, w, h)`: gfx.hob draws into any memory, a window's shared with desk for example | [docs/99-surfaces.md](docs/99-surfaces.md) |
| 100 | Windows for other programs: desk starts a program with two pipes, events in and requests out, messages of `disk/window.hob`, 128 bytes each; the window's inside in memory shared with desk, drawn with gfx.hob, copied to the screen with `gfx_copy`; desk waits in `poll`; `greeter`, the first; the kernel reuses shared memory's room | [docs/100-window-server.md](docs/100-window-server.md) |
| 101 | The Calculator, a program of its own: `user/calculator.hob`; its buttons and boxes in `disk/widgets.hob`, shared with desk (a widget says what changed, the caller draws it); desk brings a running program's window to the front instead of starting it again | [docs/101-calculator.md](docs/101-calculator.md) |
| 102 | The Editor and Processes, programs of their own: desk draws a program's menu bar and menus and says which item was chosen; a dialog, a program's second window, in front of its first; Ctrl and Shift sent with the keys; Processes waits for events a second at most | [docs/102-editor-and-processes.md](docs/102-editor-and-processes.md) |
| 103 | A program that crashes doesn't take the desktop down: the end of its requests pipe closes its windows; `try_write` (system call 38) never waits and never ends the writer, so a program that hangs is "Not Responding" and its close button kills it; desk's end, by Ctrl-C or Back to the shell, ends its programs; `desk greeter calculator` starts programs | [docs/103-crashes.md](docs/103-crashes.md) |
| 104 | Room for more: 32 processes (8 before), 32 descriptors each, `poll` on 32, 128 open files; desk takes 12 programs and 16 windows; what fixed tables cost, and the four copies of `MAX_PROCS` | [docs/104-more-processes.md](docs/104-more-processes.md) |
| 105 | A terminal: `sh` in a window, through two pipes; a grid with the console's escape sequences, drawn row by row as it changes; line mode; desk catches Ctrl-C and gives it to the window in front, its programs in groups of their own; `kill` reaches a child's children; `clear` | [docs/105-terminal.md](docs/105-terminal.md) |
| 106 | A clipboard between programs: desk keeps it in shared memory that any program maps to paste; a copy reaches desk in pieces (`REQUEST_COPY`), desk the only writer; the Editor selects (Shift, the mouse), with an Edit menu and Ctrl-X/C/V/A; the Terminal selects cells with the mouse and copies with Ctrl-Shift-C; the Calculator copies its display and takes a paste as keys | [docs/106-clipboard.md](docs/106-clipboard.md) |
| 107 | A file browser: `files` lists a folder (folders first, a picture, a size), opens a folder in place, a text in the Editor, a program in its own window or in a Terminal; New Folder, Delete with a dialog, Terminal Here; a program asks desk to start another (`REQUEST_START`); `editor` and `terminal` take an argument | [docs/107-files.md](docs/107-files.md) |
| 108 | sketch and rally in windows: window.hob's frames (`frame_open`, `frame_key`, `frame_show`...) run a program drawn in frames on the screen or in a window, the same code; desk tells a window a key went up (`EVENT_KEY_UP`), to the one it went down in; rally's title placed from the middle; Sketch and Rally in Programs | [docs/108-games-in-windows.md](docs/108-games-in-windows.md) |
| 109 | desk, more patient: it pings each program once a second (`EVENT_PING`, answered by `window_next`), and a program that hasn't answered for 5 seconds is Not Responding; its close button asks (End It, Wait); a program that ends with an error leaves a notice; a size a busy program missed is sent again | [docs/109-desk-polish.md](docs/109-desk-polish.md) |
| 110 | `rename`, system call 39: a file or a folder gets another name, or moves to another folder; only its entry moves, through the journal; `mv`; in Files, Rename (F2) in the row, and Cut, Copy, Paste: a file's path on the clipboard, copied or moved where it's pasted | [docs/110-rename.md](docs/110-rename.md) |
| 111 | the Terminal keeps 500 lines above its grid: the wheel and Shift-Page Up scroll back, typing comes down, a selection is by line number; colours (`ESC [ 31 m`...); system call 40 marks a Terminal's pipe, so that `ls` (folders in blue) and `grep` (matches in red) know they may use them | [docs/111-scrollback.md](docs/111-scrollback.md) |
| 112 | full-screen programs in the Terminal: `getc` reads the standard input when it isn't the console; `ESC [ ? 60 h` asks the Terminal for each key at once, the special ones as escape sequences (std.hob's `keys_at_once`); sh puts it back to lines before each prompt; `edit` works in a window | [docs/112-full-screen.md](docs/112-full-screen.md) |
| 113 | Undo and Find in the Editor: text.hob notes each change (what was put in or taken away, and where) in a log of 256, in groups (a word, a run of Backspaces, a paste), and takes the last group back; `find` looks from the cursor, round to the start; Ctrl-Z, Ctrl-F, F3 | [docs/113-undo-and-find.md](docs/113-undo-and-find.md) |
| 114 | Build from the Editor: Ctrl-B saves and runs hobc with its output to a pipe, polled with desk's messages; its errors listed under the text, a click or F8 goes to one; Ctrl-R runs the program in a Terminal | [docs/114-build.md](docs/114-build.md) |
| 115 | desk's settings, kept: `/desk.txt`, a text a line a setting, read when desk starts and written when one changes: the desktop's colour, window places (Keep window places), the programs it starts with (Start these programs); Edit settings opens it in the Editor | [docs/115-settings.md](docs/115-settings.md) |
| 116 | A chat window: the kernel delivers packets to our own address itself (loopback: 127.0.0.1 too), in a ring, so that TCP to ourselves works (it found TCP counting a segment as sent after sending it); `talk`, Start, Programs, Chat, joins `chat` running in a Terminal | [docs/116-chat-window.md](docs/116-chat-window.md) |
| 117 | A page viewer: `view` (Page Viewer) fetches a page with HTTP (from `serve` on this computer, through the loopback, or a file), turns its HTML into words, breaks and links, lays them out at the window's width, and follows a clicked link; Back, an address bar, scrolling | [docs/117-page-viewer.md](docs/117-page-viewer.md) |
| 118 | `min`, `max`, `clamp` and `abs` in std.hob, generic (step 78), for any type `<` works on; the eleven programs that had their own copies, and math.hob's `abs` and order.hob's `min`, lose them; a new seed first, since hobc imports std.hob and the seed knew no generics | [docs/118-min-max.md](docs/118-min-max.md) |
| 119 | Putting text together: std.hob's `Builder` writes pieces (`add`, `add_char`, `add_int`, `add_padded`) one after the other into room it's given, and cuts what doesn't fit (`cut`), never writing past it; the Editor, the Page Viewer, desk's settings, chat, get and serve use it instead of their own `put`s and `say`s | [docs/119-builder.md](docs/119-builder.md) |
| 120 | Every function's error at once: hobc compiles the bodies in a copy of itself (fork); a copy that stops at an error says in which function, through a pipe, and the next copy skips it and goes on, without printing the same errors again; without fork (the seed's kernel), as before; the Editor lists them all | [docs/120-errors-in-copies.md](docs/120-errors-in-copies.md) |
| 121 | `mk`, a make for hobby_os: a Mkfile's rules (target, prerequisites, commands), the prerequisites made first; HobbyFS has no dates, so a target is made again when the FNV-1a fingerprint of its prerequisites' bytes and commands differs from the one kept in `.mkstate` (a prerequisite made into the same bytes stops there: early cutoff); `mk -n`; `hobc -o` names the program | [docs/121-mk.md](docs/121-mk.md) |
| 122 | An 8 MiB disk, so hobby_os can rebuild itself: 16384 blocks, a FAT of 64 blocks (the most `fs_fat_dirty`'s 64 bits can mark), the root at 65, a journal of 80 blocks a change (deleting a file as big as the disk touches all 64 FAT blocks); `check` within its page; 4 MiB disks still read, and upgraded by `make run` | [docs/122-bigger-disk.md](docs/122-bigger-disk.md) |
| 123 | hobby_os's Mkfile: one `mk`, inside hobby_os, makes the kernel (each Hob part by `hobc -k`, then `asm @kernel.args`), the compiler twice (hobc2, then hobc3, compared) and every program; `tools/mkfile.py` writes `disk/Mkfile` from the Makefile and the import lines; all of it comes out byte for byte as the Makefile made it outside | [docs/123-mkfile.md](docs/123-mkfile.md) |
| 124 | Make and Restart from the desktop: the Editor's Make (F7) runs `mk -C` in the file's folder, its errors listed like hobc's and the file they're in opened; "A new kernel: Restart to start it"; Start, Shut Down, Restart, and the boot loader starts the kernel hobby_os just made | [docs/124-make-and-restart.md](docs/124-make-and-restart.md) |
| 125 | An address from DHCP: `dhcp`, a program, asks the network (DISCOVER, OFFER, REQUEST, ACK) from 0.0.0.0 to everyone; the kernel sends to 255.255.255.255, takes what reaches its card while it has no address, checks UDP against the packet's own destination; system call 41, `network`, reads and sets the address, mask, gateway and DNS server, which `host`, `get` and `view` now ask | [docs/125-dhcp.md](docs/125-dhcp.md) |
| 126 | TCP when packets are lost: segments after a hole are kept, 3 duplicate ACKs bring a lost one at once (fast retransmit), the wait for an ACK comes from the measured round trip (RFC 6298, Karn), a timer sends a lost SYN ACK or FIN again, a 16 KiB window; two hobby_os through a relay that loses 1 frame in 10: 100 KB in 2 s, not 8 | [docs/126-tcp-loss.md](docs/126-tcp-loss.md) |
| 127 | Pages from outside: `disk/http.hob`, shared by `get` and `view`: HTTP/1.1 with `Host` and `Connection: close`, redirections (301 to 308, 5 at most), Content-Length and chunked pages, headers in any case, relative addresses (`url_join`), https said impossible; `/hosts` names addresses without DNS; the Page Viewer reads UTF-8 and entities, accents taken off | [docs/127-pages-from-outside.md](docs/127-pages-from-outside.md) |
| 128 | Pictures: `disk/bmp.hob` reads BMP (1, 4, 8 bits with a palette; 16 and 32 with bitfields; 24; top down or bottom up), draws it made to fit (nearest pixel), saves it; Pictures, a viewer (its real size, the folder's next one); Sketch saves its page (S); the Page Viewer shows `<img>`, from the disk or a server, a box with its alt text for what it can't; `tools/picture.py` draws the disk's `hills.bmp` | [docs/128-pictures.md](docs/128-pictures.md) |
| 129 | Icons on the desktop: the programs' pictures, twice as big (`icon_rect`, a scale), with their names, in a column on the right, under the windows; a click chooses one, a double click starts its program, a drag moves it, and `/desk.txt` keeps where | [docs/129-desktop-icons.md](docs/129-desktop-icons.md) |
| 130 | Drag and drop: a file dragged out of Files (6 pixels from the press), its path carried by desk (`REQUEST_DRAG`, a pointer with a page), dropped on a program's window (`EVENT_DROP`): the Editor opens it (a new Editor if the text has changes), a Terminal types it, the Page Viewer and Pictures show it, Files copies it; on a desktop icon, its program starts with it | [docs/130-drag-and-drop.md](docs/130-drag-and-drop.md) |
| 131 | Bigger text, a setting: the font drawn again at 15 pixels (`sans_big.font`, `sans_bold_big.font`); desk says so in `EVENT_HELLO` and, when it changes, `EVENT_TEXT_SIZE`; `window_text_font` gives the font; the Editor, Files and the Page Viewer work out their lines' height from it, and change at once | [docs/131-bigger-text.md](docs/131-bigger-text.md) |
| 132 | About, the system as it is: system call 42 (`system`) gives the memory's pages and the disk's blocks, used and free (`fs_space`, with the file system's lock); About shows the harts and how busy they are, memory and disk with bars, the processes, the network's address, the time up, measured again each second | [docs/132-about.md](docs/132-about.md) |
| 133 | `free`, and a heap allocator in std: blocks with their size at both ends (boundary tags), free blocks on lists by size, joined with free neighbours when given back; `alloc`'s bytes still 0 (dirty blocks zeroed); `resize`; `heap_used`, `heap_size`; a block given back twice stops the program | [docs/133-free.md](docs/133-free.md) |
| 134 | Programs give memory back: the Editor's text on the heap, its room doubling as it grows and given back for a smaller one (files bigger than 64 KiB); Pictures gives back each file once it's decoded, and a room much too big; the page viewer its pictures' memory; `edit`, fonts, desk's settings | [docs/134-giving-back.md](docs/134-giving-back.md) |
| 135 | The kernel takes memory back: `sbrk` with a negative size unmaps the heap's pages past its new end (not below its start, `P_HEAP`), freeing those no fork shares, with the kernel lock; std's `free` gives back a big free block at the heap's end, but 64 KiB; the Editor's old room given back first | [docs/135-heap-shrinks.md](docs/135-heap-shrinks.md) |
| 136 | A long test, memory comes back to where it was: 4000 random allocs, frees and resizes, each block checked; three sessions of desk, as many pages free after each. Two bugs found: clean blocks joined kept their seams (a new block not all 0), and small blocks taken from the heap's top kept it from shrinking: the top is now taken last | [docs/136-memory-comes-back.md](docs/136-memory-comes-back.md) |
| 137 | Longer names, a new disk format: entries of 64 bytes, names of 47 characters (23 before), the magic "HOBBYFS2". The kernel refuses an older disk, with a message; mkfs.py makes it again with its files. The seed kernel still gets disks of the old format | [docs/137-longer-names.md](docs/137-longer-names.md) |
| 138 | When a file was changed: the time in each entry (seconds since 1970, from the clock), set when a file is written or a folder made, kept by a move; `ls -l` and a Changed column in Files show it; mkfs.py gives a file its file's time | [docs/138-file-times.md](docs/138-file-times.md) |
| 139 | Several files chosen in Files: Shift and Ctrl with a click, Shift with the arrows, Ctrl-A; Delete, Cut, Copy, Paste and a drag do all of them. The clipboard holds their paths, a line each; a drag goes to desk in pieces, kept in memory it shares, so it can carry several long paths | [docs/139-several-files.md](docs/139-several-files.md) |
| 140 | A Trash: Delete in Files moves what's chosen into /trash (std's move_to_trash, a rename under a free name); an icon at the desktop's bottom, full or empty, takes files dropped on it and opens Files there; Empty Trash and Shift-Delete delete for good, folders with all they hold. Menus go to desk in pieces: Files' Close and the Editor's Find Next show again | [docs/140-trash.md](docs/140-trash.md) |
| 141 | A sound card: virtio-sound's stream out, 44100 16-bit samples a second, one channel; five buffers of 20 ms, given back by the card as it plays them, taken back at each tick. sound_write (SYS_SOUND) waits for room; wave plays a sine wave, with math.hob's new sin. Tests read what QEMU's card played, from a WAV file | [docs/141-sound-card.md](docs/141-sound-card.md) |
| 142 | Tones: tone(hz, ms) (SYS_TONE) queues a note and returns at once; the kernel makes its samples from the timer, a parabola for each half wave (no floats, no tables in the kernel), phase moved on by hz * 2^32 / 44100, 2 ms to rise and fall. beep plays the beep or a tune; a Terminal rings on BEL | [docs/142-tones.md](docs/142-tones.md) |
| 143 | A WAV player: play reads a RIFF file's fmt and data chunks; 8 or 16 bits, any number of channels (their average), any rate (linear interpolation to 44100). chime.wav on the disk, made by tools/chime.py; Files opens a .wav with play, in a Terminal | [docs/143-wav-player.md](docs/143-wav-player.md) |
| 144 | Sounds in Rally and desk: walls, paddles, points and a tune at the end; desk's tunes when it starts and leaves, a ding for its dialogs, Settings, Turn sounds off (kept in /desk.txt). And a fix: a part of a buffer of tones waits for more, not silence | [docs/144-sounds.md](docs/144-sounds.md) |
| 145 | Right-click menus: on the desktop, an icon, a window's title or taskbar button, and programs' own (Files: Open, Cut, Copy, Paste, Rename, Delete, New Folder; the Editor: Undo, Cut, Copy, Paste, Select All); the Trash's Empty Trash | [docs/145-right-click-menus.md](docs/145-right-click-menus.md) |
| 146 | Alt-Tab, and keys for windows: Alt-Tab's list of windows (Shift goes back), Alt-F4, the logo key or Ctrl-Esc for Start, F10 for a menu bar; the arrows and Enter in menus | [docs/146-keys.md](docs/146-keys.md) |
| 147 | A picture as wallpaper: desk draws a BMP file all over the desktop (its shape kept), from Pictures' right-click menu Set as Wallpaper or a .bmp dropped on the desktop; Settings, No picture; kept in /desk.txt | [docs/147-wallpaper.md](docs/147-wallpaper.md) |
| 148 | A task manager: the kernel counts each process's time on the harts (std's Process.cpu); Processes shows each one's CPU over the last second, chooses a row, and End Process asks desk to end it (REQUEST_END) | [docs/148-task-manager.md](docs/148-task-manager.md) |
| 149 | Priorities: a process's niceness, 0 to 9 (it lets that many turns go by for each one it takes, when others are ready); the nice system call, inherited by spawn and fork; the nice program; Process.nice | [docs/149-nice.md](docs/149-nice.md) |
| 150 | top: the processes every second in the Terminal or at the console, the busiest first (s: by PID), with NI, CPU and each hart's load; drawn over the last frame with ESC [ H, K and J | [docs/150-top.md](docs/150-top.md) |
| 151 | Processes, further: sorted by a click on a column's title (again: as the kernel lists them), and a right-click menu: End Process, End Process Tree (it and everything it started), and its priority (normal, low, lowest: nice through desk) | [docs/151-processes-further.md](docs/151-processes-further.md) |
| 152 | A CPU graph for each hart: Processes' Graphs button shows each hart's load over the last minute, a green bar a second; List, the table again | [docs/152-cpu-graphs.md](docs/152-cpu-graphs.md) |
| 153 | Breakpoints: system call 46, `debug`; a program spawns another stopped, writes an `ebreak` into its code, reads and changes its registers and memory, and lets it go on; a fault stops it before it's killed | [docs/153-breakpoints.md](docs/153-breakpoints.md) |
| 154 | A debugger, `dbg`: `hobc -g` writes what the compiler knew (lines, functions, variables) into `name.dbg`; dbg puts breakpoints on lines and functions, goes a line at a time, over calls or into them, prints variables, walks the stack | [docs/154-dbg.md](docs/154-dbg.md) |
| 155 | A profiler, `prof`: it stops the program every 10 ms (`debug_stop`, a new debugging operation), and counts where it was: each function's own time and its total, and the busiest lines | [docs/155-prof.md](docs/155-prof.md) |
| 156 | Debugging from the Editor: F9 a breakpoint on a line, F5 builds with `hobc -g` and runs to it; the line lit, a panel with where it is, the locals and the program's output; F6, F11, Shift-F11, Shift-F5 | [docs/156-debug-in-the-editor.md](docs/156-debug-in-the-editor.md) |
| 157 | Open and Save dialogs, shared: one dialog (`disk/filedialog.hob`) for the Editor and Pictures; folders first, a double click goes in, Up, a name typed, "No such file" | [docs/157-file-dialogs.md](docs/157-file-dialogs.md) |
| 158 | Print Screen: desk saves the screen's pixels in `/screenshots/screenN.bmp` (`bmp_save`, with a stride); Alt-Print Screen, the window in front only | [docs/158-print-screen.md](docs/158-print-screen.md) |
| 159 | Notifications: `notify(from, what)` writes in a ring desk shares; desk shows a box at the bottom right for 5 seconds, 3 at once, a click puts it away; `notify` from the shell; Print Screen says where its picture went | [docs/159-notifications.md](docs/159-notifications.md) |
| 160 | A Clock: the time in 7 segments, alarms kept in `/alarms.txt` and a timer, both ringing with a notification | [docs/160-clock.md](docs/160-clock.md) |
| 161 | Two hobby_os's on one network: `tests/two.py` relays frames between two QEMUs; an address from the card's MAC, `hostname` (system call 47), `machines`: a broadcast every kernel answers | [docs/161-two-machines.md](docs/161-two-machines.md) |
| 162 | Files sent from one machine to the other: `fileserve` shares `/public` on TCP port 7778 (LIST, GET, PUT, a line each); `fetch` and `send`, with `netfiles.hob` finding a machine by its name; the root folder holds 512 entries | [docs/162-files-between-machines.md](docs/162-files-between-machines.md) |
| 163 | The other machine's folders in Files: Up from `/` is the Network (`//`), the machines `machines` finds; a machine's `/public` listed, a file opened from there comes into `/downloads`, Paste sends a file there | [docs/163-network-in-files.md](docs/163-network-in-files.md) |
| 164 | A shared Sketch: `sketch -share` serves the page on TCP, `sketch alpha` joins it from the other machine; each stroke, colour change and clear goes to the other side | [docs/164-shared-sketch.md](docs/164-shared-sketch.md) |
| 165 | A 32 MiB disk, as big as 16-bit FAT entries can number: a FAT of 256 blocks in memory, a journal of 272 blocks whose header takes 3, older disks keeping their journals | [docs/165-a-bigger-disk.md](docs/165-a-bigger-disk.md) |
| 166 | Compressed pictures: bmp.hob reads RLE8 and RLE4 BMPs (runs, ends of rows, skips, pixels as they are), for Pictures, the Page Viewer and the wallpaper; bmp.hob gets tests of its own | [docs/166-compressed-pictures.md](docs/166-compressed-pictures.md) |
| 167 | Local time: `zone +01:00 eu` writes /zone.txt (an offset, and the EU's or the US's summer time, or none); calendar.hob's zone_load, zone_offset, local_of; date, ls -l, Files, the Clock and the taskbar show the time here | [docs/167-local-time.md](docs/167-local-time.md) |
| 168 | Every key: the kernel follows key codes up to 511, the keypad types (at the shell and in programs, as the main keys), the Calculator key opens the Calculator, Home the Page Viewer, Print takes a screenshot | [docs/168-every-key.md](docs/168-every-key.md) |
| 169 | String constants: `const NAME: []const u8 = "text";`, its bytes in the program once, used in expressions, globals' and tables' values; the Clock's alarms file is one | [docs/169-string-constants.md](docs/169-string-constants.md) |
| 170 | return f(x) in a function giving several results: the call's results passed on as they are, in registers and past a7; errors that say how many results | [docs/170-return-call.md](docs/170-return-call.md) |
| 171 | Programs may reuse std's names: a plain name looks first in the files the current file imports, so a library gets std's print and open whatever the program declares; calendar.hob imports std, and its std.open is plain open again | [docs/171-reuse-std-names.md](docs/171-reuse-std-names.md) |
| 172 | Clearer errors when a name is taken: what has it already (a parameter, a variable, a global, a function...) and on which line, then what to do | [docs/172-name-taken.md](docs/172-name-taken.md) |
| 173 | Machines by name wherever an address goes: ping beta (the kernel asks "hobby?"), udp beta, nc beta, chat beta (dns.hob tries the machines on the network for a name without a dot) | [docs/173-machines-by-name.md](docs/173-machines-by-name.md) |
| 174 | A remote shell: on beta ls runs a command on another machine, its output here; fileserve's RUN, a password in /password, sh -c | [docs/174-remote-shell.md](docs/174-remote-shell.md) |
| 175 | Folders on other machines: send pics beta sends a folder and all it holds (fileserve's MKDIR); New Folder in Files on another machine; a file dropped on a machine in the Network goes to its /public | [docs/175-folders-and-drops.md](docs/175-folders-and-drops.md) |
| 176 | Three machines: two.py's network has alpha, beta and gamma; machines lists the others by name, whoever answers first; on all runs a command on each | [docs/176-three-machines.md](docs/176-three-machines.md) |
| 177 | Notifications kept: the last 16, a badge by the taskbar's clock says how many weren't seen, a click on the clock lists them (Clear, Close) | [docs/177-notification-history.md](docs/177-notification-history.md) |
| 178 | A calendar: Start, Programs, Calendar (user/agenda.hob): a month's grid, today framed, events typed on a day, kept in /events.txt; desk turns them into notifications at their minute | [docs/178-calendar.md](docs/178-calendar.md) |
| 179 | Several desktops: four, each with its windows; Ctrl-Alt-Left and -Right go from one to the next (with Shift, the window in front comes along), a pager on the taskbar, Alt-Tab goes to a window's desktop | [docs/179-desktops.md](docs/179-desktops.md) |
| 180 | Themes: Settings' first item goes through Classic, Forest, Plum and Slate, which colour the window titles and the start button's mark; kept in /desk.txt | [docs/180-themes.md](docs/180-themes.md) |
| 181 | History, and the line edited: sh reads each key itself, at the console and in a Terminal; Up and Down for the lines typed before, Left, Right, Home, End, Delete; history | [docs/181-history.md](docs/181-history.md) |
| 182 | Tab completion: a program's name (sh's own commands, then the current folder and the root), or a file's or a folder's; several: what they have in common, then their list | [docs/182-tab-completion.md](docs/182-tab-completion.md) |
| 183 | Wildcards: * and ? in sh, the names that match, sorted; in quotes or matching nothing, as typed. A command's arguments: 1023 characters (were 127), the kernel's copy in a page of its own | [docs/183-wildcards.md](docs/183-wildcards.md) |
| 184 | Variables, `$?`, `&&`, `\|\|` and `;` in sh: `name=value` sets a variable, `$name` and `${name}` are replaced before wildcards, `set` lists them and `unset` forgets one; `$?` is the last exit code; `a && b` runs b only if a succeeded, `a \|\| b` only if it failed; `sh -c` runs a whole line | [docs/184-variables.md](docs/184-variables.md) |
| 185 | A generic map in std: `Map[K, V]`, open addressing with linear probing, given a hash and an equality for its keys (`hash_text`, `same_text`, `hash_int`, `same_int`); put, get, has, remove (a slot marked gone, so the runs stay whole), iterate with `next`; grows at 3/4 full; `text_copy` for keys that must outlive their buffer | [docs/185-map.md](docs/185-map.md) |
| 186 | Formatted strings in std: `b.format("Ln {}, Col {}")` gives a Format that fills a Builder's text, hole by hole: `.int`, `.str`, `.char`, then `.done()` says whether every hole had its value; holes take a width (`{5}`), `-` for the left, `0` to pad with zeros, `x` for hexadecimal; `{{` and `}}`; top rewritten with them | [docs/186-format.md](docs/186-format.md) |
| 187 | A list that grows, in std: `List[T]` keeps its items on the heap and doubles its room when it's full (8 at first): push, append, pop, get, set, insert, remove, all (a slice, for `for`), clear, free; sort reads its lines into Lists | [docs/187-list.md](docs/187-list.md) |
| 188 | Enumerations by name: hobc's built-in `name_of(value)` gives a value's name as a text (a constant's at compile time, else a chain of compares made for that enum), and `values_of(T)`, all of an enum's values as a slice, kept in the constant pool (aligned to 8 when it holds them); std's `value_named[T](name)` goes the other way | [docs/188-enum-names.md](docs/188-enum-names.md) |
| 189 | Symbolic links: a third kind of entry (type 2), whose contents are a path; `ln -s target link` (system call 48, `symlink`), `read_link` (49); links.hob's `fs_follow` follows them in any path, a name at a time, from the link's folder when the target is relative, at most 8 ("too many links"); rm, mv and `ls` act on the link itself, ls shows where it points | [docs/189-symbolic-links.md](docs/189-symbolic-links.md) |
| 190 | find: the files and folders under some folders, a folder before its contents, sorted by name; `-name pattern` with sh's wildcards (now std's `name_matches`, which sh uses too), `-type f\|d\|l`; links are listed but not followed | [docs/190-find.md](docs/190-find.md) |
| 191 | df and du: df prints the disk's size, used and free room from `system_info` (in K, or blocks with `-b`), the use rounded up; du adds up the blocks the files under folders take, a folder's own entries included, a line for each folder after the folders in it, `-s` for totals only; why the two don't agree | [docs/191-df-and-du.md](docs/191-df-and-du.md) |
| 192 | Search in Files: Edit, Find (Ctrl-F) looks in the folder shown and every folder below it, a queue of folders, for names with a part typed (or a pattern with `*` and `?`), capitals or not; what it finds becomes the rows, by their paths from the folder, to open, go into, copy or delete; Esc goes back | [docs/192-search-in-files.md](docs/192-search-in-files.md) |
| 193 | Shapes and fill in Sketch: tools on keys (P pen, L line, B box, O oval, F fill) named on the bar; a shape follows the drag from a copy of the page made when the button went down, and is drawn for good when it is let go (Esc: not at all); the oval from its box with sqrt; fill floods the area of one colour from a list of pixels to look at | [docs/193-shapes-and-fill.md](docs/193-shapes-and-fill.md) |
| 194 | drift, a sliding puzzle of our own: the arrows tilt the board, and every loose stone slides until it meets a wall or another stone; bring the gold stone to rest on the ring, in as few tilts as you can (U undoes a tilt, R starts again, N skips); 8 levels, their pars found by a search through every board a level can reach | [docs/194-drift.md](docs/194-drift.md) |
| 195 | tunes, a tune editor: 32 steps of two octaves on a grid, a note a step, each note its colour; a click or Space puts one in (or takes it out), the arrows move; P plays it on the kernel's tones and lights the step playing, + and - change the tempo; S saves it as text, a word a step, and it reads that back | [docs/195-tunes.md](docs/195-tunes.md) |
| 196 | A screensaver, in desk: after 5 minutes without a key or the mouse (the `saver` setting; 0 is never), or at once from Programs, a ring of dots following a curve that turns (sines from math.hob), drawn over everything, the taskbar too; the mouse or a key brings the desktop back; desk's menus hold 24 items now | [docs/196-screensaver.md](docs/196-screensaver.md) |
| 197 | Scripts: `sh greet.sh ada grace` runs a file's lines one after another, as typed, then ends with the last one's code; a command named `*.sh` is run that way; `$0` to `$9`, `$#`, `$@`; `#` starts a comment; a mistake says the script and the line; an unquoted word that comes out empty is no word | [docs/197-scripts.md](docs/197-scripts.md) |
| 198 | `if`, `elif`, `else` and `end` in sh, on a command's exit code (0: it worked), nested in each other, in scripts or typed (sh asks for the lines up to the `end`); `test` and `[ ]`, sh's own: `-e -f -d` a path, `-z -n` a text, `= !=`, numbers with `-eq -ne -lt -le -gt -ge`, `!`; a condition that fails says nothing | [docs/198-if.md](docs/198-if.md) |
| 199 | while and for in sh: loops in scripts or typed, break and continue, $(( )) arithmetic, true and false; Ctrl-C stops a loop | [docs/199-loops.md](docs/199-loops.md) |
| 200 | jobs in sh: `jobs` lists the lines run with &, running or done; `wait [n]` waits for them (Ctrl-C stops waiting); `fg [n]` gives one the keyboard and Ctrl-C, with a new system call, set_foreground (50), then takes it back | [docs/200-jobs.md](docs/200-jobs.md) |
| 201 | diff: the lines two files differ in, as a unified diff (hunks with 3 lines of context, `@@ -8,3 +8,4 @@`), `-q`, exit codes 0, 1, 2; disk/compare.hob, a longest common subsequence by dynamic programming, for diff, patch and the Editor | [docs/201-diff.md](docs/201-diff.md) |
| 202 | patch: a diff's changes, made to a file (or the one its --- names); each hunk looked for where it says, or the nearest place its lines are; all of them or none; `-R` undoes; "made already" | [docs/202-patch.md](docs/202-patch.md) |
| 203 | Find and Replace in the Editor: Edit, Replace... (Ctrl-H), what to find and what to put there (Tab between them); Replace, one at a time, each found first; All, from the start, one change for Undo (text.hob's replace_all) | [docs/203-replace.md](docs/203-replace.md) |
| 204 | Changed lines in the Editor's margin: green, a line added; blue, one changed; red, between two lines, lines removed there; from comparing the text with it as opened or saved (compare.hob), so Save, or Undo back, and they go | [docs/204-changed-lines.md](docs/204-changed-lines.md) |
| 205 | Users: a number in each process (0, root), inherited by what it starts; user() and set_user() (only root may: no way back up); /users, a name, a number and a salted, slow hash of the password (users.hob); whoami, adduser, su | [docs/205-users.md](docs/205-users.md) |
| 206 | Owners: a byte of each folder entry, unused until now (0, root, on older disks): a new file or folder is its maker's, a file written again or moved keeps its owner; ls -l shows it; chown NAME PATH... (root only); adduser gives a user her home | [docs/206-owners.md](docs/206-owners.md) |
| 207 | Permissions: two bits above a file's type, what others (not its owner, not root) may not do: read it, change it (a folder: list it, change the names in it); 0 on older disks, open to all; fs_may checks them in fs.s; chmod -r\|-w\|+r\|+w PATH... (its owner or root); ls -l shows rw, r-, -w or --; a new home is r- | [docs/207-permissions.md](docs/207-permissions.md) |
| 208 | Remote logins as a user: with anyone in /users, login asks a name and a password (users.hob's hash), the same answer for a wrong name or a wrong one; the shell it starts is that user's, in her home; root logs in with the machine's /password; nobody in /users: the password only, as before | [docs/208-logins.md](docs/208-logins.md) |
| 209 | Closures: fn literals, `fn(x: i64) -> i64 { return x + n; }`, a value; the locals they use copied into a record on the heap; every function value now points to a record whose first word is the code's address (a named function's: an 8-byte cell before its code), so a call through a value is mv t6, ld t5, jalr; a literal's body compiled at the end, like a generic's instance; desk paints what a program drew once a frame, not once a request | [docs/209-closures.md](docs/209-closures.md) |
| 210 | Interfaces: `interface Shape { fn area() -> i64; }`; a pointer to any structure with those methods becomes a Shape: a box on the heap with the object and each method's value; s.area() calls through it, the object first; hobc checks the methods are there and fit; methods an interface names are kept by mark_used | [docs/210-interfaces.md](docs/210-interfaces.md) |
| 211 | Iterators: `for x: T in it`, where it is a pointer to a structure with a next method giving (T, bool), an interface with one, or a fn() -> (T, bool); std's Lines (lines_of) and Words (words_of); the lexer reads x.text.len as a field's length even with text.hob imported | [docs/211-iterators.md](docs/211-iterators.md) |
| 212 | sort rewritten with closures and iterators: its options are main's locals, the order a closure made from them once (reversed: a closure around another), the lines read with lines_of; 15 lines shorter; hobc keeps a next called only by a for | [docs/212-sort.md](docs/212-sort.md) |

The code keeps growing. To see it exactly as a lesson describes it, check out
that step's commit (`git checkout main` to come back):

| Step | Commit |
|------|--------|
| 1 | `git checkout 9e5e7bc` |
| 2 | `git checkout 781d4e3` |
| 3 | `git checkout 7c62cad` |
| 4 | `git checkout 92cb833` |
| 5 | `git checkout 98b7c8d` |
| 6 | `git checkout b188be7` |
| 7 | `git checkout 133bee0` |
| 8 | `git checkout 76c3630` |
| 9 | `git checkout 82983db` |
| 10 | `git checkout 68e5037` |
| 11 | `git checkout 7233e17` |
| 12 | `git checkout b6e568c` |
| 13 | `git checkout 47a2525` |
| 14 | `git checkout dfbd933` |
| 15 | `git checkout d38418e` |
| 16 | `git checkout 849ae3e` |
| 17 | `git checkout 4bbd92b` |
| 18 | `git checkout 1e6140a` |
| 19 | `git checkout 2edd8a4` |
| 20 | `git checkout 072b781` |
| 21 | `git checkout c76d140` |
| 22 | `git checkout d1d8aec` |
| 23 | `git checkout c3fa10e` |
| 24 | `git checkout 2eb9386` |
| 25 | `git checkout c697e20` |
| 26 | `git checkout d8d257b` |
| 27 | `git checkout c3b6e5c` |
| 28 | `git checkout 203095f` |
| 29 | `git checkout 9e4cac4` |
| 30 | `git checkout 4151873` |
| 31 | `git checkout e49f615` |
| 32 | `git checkout 9b66004` |
| 33 | `git checkout 3f3a44e` |
| 34 | `git checkout 069d754` |
| 35 | `git checkout 9787691` |
| 36 | `git checkout 4edf6de` |
| 37 | `git checkout 57fe52f` |
| 38 | `git checkout dd48b82` |
| 39 | `git checkout ddb05ab` |
| 40 | `git checkout 0190af2` |
| 41 | `git checkout 7606170` |
| 42 | `git checkout 0df8431` |
| 43 | `git checkout 28489eb` |
| 44 | `git checkout 65f52eb` |
| 45 | `git checkout 392f337` |
| 46 | `git checkout efffed7` |
| 47 | `git checkout 532fe1c` |
| 48 | `git checkout f526266` |
| 49 | `git checkout f94249a` |
| 50 | `git checkout 7a50725` |
| 51 | `git checkout 80eff7c` |
| 52 | `git checkout 315bcbe` |
| 53 | `git checkout 87cc3b8` |
| 54 | `git checkout b5f0823` |
| 55 | `git checkout ccf8b8f` |
| 56 | `git checkout c92f2ab` |
| 57 | `git checkout fcf4c38` |
| 58 | `git checkout 255d23c` |
| 59 | `git checkout 976f454` |
| 60 | `git checkout 5931c1d` |
| 61 | `git checkout c13c34d` |
| 62 | `git checkout 106f451` |
| 63 | `git checkout 931e6ba` |
| 64 | `git checkout 9ce452a` |
| 65 | `git checkout 569b992` |
| 66 | `git checkout adedc86` |
| 67 | `git checkout 97f4f96` |
| 68 | `git checkout a8827ff` |
| 69 | `git checkout 15c12d9` |
| 70 | `git checkout d71be64` |
| 71 | `git checkout 6cf48f8` |
| 72 | `git checkout 3e550dd` |
| 73 | `git checkout 3f11361` |
| 74 | `git checkout 733f00c` |
| 75 | `git checkout f995346` |
| 76 | `git checkout 3ac7dc5` |
| 77 | `git checkout 1bbec33` |
| 78 | `git checkout e87a258` |
| 79 | `git checkout 4d56805` |
| 80 | `git checkout 889cd78` |
| 81 | `git checkout be05f79` |
| 82 | `git checkout 9f44996` |
| 83 | `git checkout cc3935d` |
| 84 | `git checkout 6e89a42` |
| 85 | `git checkout c233400` |
| 86 | `git checkout f1a5bc5` |
| 87 | `git checkout 8d940ed` |
| 88 | `git checkout 07091be` |
| 89 | `git checkout 9cb54b2` |
| 90 | `git checkout cfafa4c` |
| 91 | `git checkout 43756c0` |
| 92 | `git checkout 1fc258a` |
| 93 | `git checkout 0b76a03` |
| 94 | `git checkout 2ff21ab` |
| 95 | `git checkout 6bf3185` |
| 96 | `git checkout 6202c94` |
| 97 | `git checkout 9797ce5` |
| 98 | `git checkout b2226a1` |
| 99 | `git checkout d6ed862` |
| 100 | `git checkout bda745a` |
| 101 | `git checkout b1be5fb` |
| 102 | `git checkout 3429c93` |
| 103 | `git checkout 97f8896` |
| 104 | `git checkout 312ff82` |
| 105 | `git checkout 8a991ac` |
| 106 | `git checkout 78214cb` |
| 107 | `git checkout a8ae81e` |
| 108 | `git checkout 1016e36` |
| 109 | `git checkout 8eabfa0` |
| 110 | `git checkout 261143c` |
| 111 | `git checkout c665187` |
| 112 | `git checkout 7562090` |
| 113 | `git checkout 225d1ad` |
| 114 | `git checkout 5fb03c7` |
| 115 | `git checkout bb5d34c` |
| 116 | `git checkout df05f56` |
| 117 | `git checkout e5168bd` |
| 118 | `git checkout c076b67` |
| 119 | `git checkout c14df78` |
| 120 | `git checkout c64f810` |
| 121 | `git checkout 682f8df` |
| 122 | `git checkout 86930f2` |
| 123 | `git checkout 53b6166` |
| 124 | `git checkout 24de498` |
| 125 | `git checkout d357a4d` |
| 126 | `git checkout 530d175` |
| 127 | `git checkout f065124` |
| 128 | `git checkout 2385c6f` |
| 129 | `git checkout 7c2a7b1` |
| 130 | `git checkout ef7aca8` |
| 131 | `git checkout 40f6a0b` |
| 132 | `git checkout 46575b1` |
| 133 | `git checkout c088806` |
| 134 | `git checkout b05d403` |
| 135 | `git checkout e43596a` |
| 136 | `git checkout 5626876` |
| 137 | `git checkout 0f56c3d` |
| 138 | `git checkout c42b45a` |
| 139 | `git checkout 7cb9291` |
| 140 | `git checkout d50f88d` |
| 141 | `git checkout 53bf9dd` |
| 142 | `git checkout 54b38ab` |
| 143 | `git checkout 3200298` |
| 144 | `git checkout 8f32f37` |
| 145 | `git checkout 201f43f` |
| 146 | `git checkout 6b48e5b` |
| 147 | `git checkout d18598d` |
| 148 | `git checkout a83f97c` |
| 149 | `git checkout 8462359` |
| 150 | `git checkout 34a02a4` |
| 151 | `git checkout dbc2a6f` |
| 152 | `git checkout 63cd739` |
| 153 | `git checkout 55975c8` |
| 154 | `git checkout 2a82f7b` |
| 155 | `git checkout 4e97ace` |
| 156 | `git checkout 88ee64e` |
| 157 | `git checkout 228bcdc` |
| 158 | `git checkout 85a8558` |
| 159 | `git checkout daed546` |
| 160 | `git checkout 357ffde` |
| 161 | `git checkout dab17c9` |
| 162 | `git checkout ebd1be3` |
| 163 | `git checkout 35f923e` |
| 164 | `git checkout 05a7c93` |
| 165 | `git checkout d7f6524` |
| 166 | `git checkout a60070a` |
| 167 | `git checkout 3fdacbe` |
| 168 | `git checkout faaf790` |
| 169 | `git checkout 9e969c8` |
| 170 | `git checkout 35618af` |
| 171 | `git checkout d05866a` |
| 172 | `git checkout a69804b` |
| 173 | `git checkout bda180b` |
| 174 | `git checkout 97306a6` |
| 175 | `git checkout 3e48409` |
| 176 | `git checkout 0e8e222` |
| 177 | `git checkout 31669bb` |
| 178 | `git checkout c3b14c1` |
| 179 | `git checkout 3dc01e2` |
| 180 | `git checkout 42faead` |
| 181 | `git checkout 79805f3` |
| 182 | `git checkout 893b090` |
| 183 | `git checkout 0330c89` |
| 184 | `git checkout 150f4d8` |
| 185 | `git checkout f618ebc` |
| 186 | `git checkout 6b2c311` |
| 187 | `git checkout 1440239` |
| 188 | `git checkout c4b16a3` |
| 189 | `git checkout 3d2f498` |
| 190 | `git checkout b6abc48` |
| 191 | `git checkout 4c93b2e` |
| 192 | `git checkout 470d442` |
| 193 | `git checkout 126356a` |
| 194 | `git checkout ef30a35` |
| 195 | `git checkout 16b399c` |
| 196 | `git checkout 63f5698` |
| 197 | `git checkout a0bb27b` |
| 198 | `git checkout e2ede6d` |
| 199 | `git checkout 8bb553b` |
| 200 | `git checkout 3a5833b` |
| 201 | `git checkout f4b3431` |
| 202 | `git checkout 2db97a3` |
| 203 | `git checkout e900877` |
| 204 | `git checkout 1e59d1f` |
| 205 | `git checkout dd38aa3` |
| 206 | `git checkout d118038` |
| 207 | `git checkout 06c2fc2` |
| 208 | `git checkout 9a438b1` |
| 209 | `git checkout fce91d1` |
| 210 | `git checkout fd56c7f` |
| 211 | `git checkout f44c7a8` |
| 212 | `git checkout 7489ebd` |

## Design decisions (and why)

**64-bit RISC-V (RV64), on QEMU's `virt` board.** RISC-V is a modern, open
instruction set with none of x86's backward-compatibility baggage: no 16-bit
start-up mode, no segments, one simple mechanism for all interrupts and
exceptions. That lets the lessons spend their time on operating-system ideas
rather than history. The `virt` board is simple and well documented.

**Booted by OpenSBI, kernel in supervisor mode.** OpenSBI is the standard
RISC-V firmware (the equivalent of a PC's BIOS). It runs in machine mode,
then starts our kernel in supervisor mode, the privilege level designed for
kernels. Linux on RISC-V boots the same way, so the OS could later move to a
real board.

**Serial console instead of a screen.** The `virt` board has no text display
or keyboard. Everything goes through the serial port, which is far simpler to
drive than a graphics card.

**Monolithic kernel.** A *monolithic* kernel (Linux, the BSDs) runs the
drivers, the file system and the scheduler in one program with full
privileges; they call each other as ordinary functions. A *microkernel*
(MINIX 3, seL4, QNX) keeps only the bare minimum in privileged mode
(scheduling, memory, message passing) and runs drivers and file systems as
separate programs that talk by sending messages. Microkernels are more robust
(a crashed driver doesn't take the system down) but need a fast, well-designed
message system before anything else works. For a learning OS written in
assembly, monolithic is the right start: far less code before you see
results. We'll keep the parts cleanly separated so the design stays readable.

**File system: HobbyFS, a simplified FAT.** Files are chains of 512-byte
blocks, linked by a File Allocation Table, the design of the FAT file system
used by USB sticks and SD cards, minus folders, long names and dates. It's
small enough to understand in an afternoon, handles fragmentation for free,
and a Python script on your computer can prepare a disk with your own files.
Like the real FAT, it didn't survive a crash well: a power cut in the
middle of a change could leave the folders and the FAT disagreeing (step
53 shows it, and `check` finds it). Since step 54 it has a journal, as
ext4 and NTFS do: each change is written there first, then in its
places, so a power cut leaves it whole or not at all.

**Scheduling: round robin, and a kernel that is never preempted.** Programs
take turns, switched by the timer 100 times per second, so a program that
never stops computing can't keep the processor. Kernel code, though, runs
until it chooses to sleep: two pieces of kernel code never interleave, so
the file system and the drivers need no locks. That's how Linux worked
until 2003; it's simple and plenty fast with one core. With several cores
(step 48), programs run in parallel, one per core, but the kernel is still
one core at a time: a core holds the **big kernel lock** while it runs
kernel code. Linux did the same from 1996, and took its big lock apart
piece by piece until 2011. Measured (step 49): programs that compute get
done 4 times as fast on 4 cores; programs that make system calls, no
faster than on one. We're taking it apart too: since step 51 a process
waiting for the disk sleeps, and lets the others have the kernel, so the
file system has a lock of its own, a *sleep lock* that its holder keeps
while it sleeps; since step 52, the system calls that share nothing
(`uptime`, `sbrk`, `getcwd`) don't take the big lock at all.

**The compiler and the kernel are built from seeds.** hobc is written in
Hob, so building it takes a Hob compiler: `seed/hobc`, kept in the
repository as bytes, like Go's bootstrap toolchain or Rust's stage 0. And
everything is built inside hobby_os, so building it takes a hobby_os:
`seed/kernel`. `make` builds hobc in three stages and checks that it
compiles itself into the very same file, as GCC's bootstrap does; the
kernel in two, the same way. A binary in the repository has to be trusted,
so `tools/seedcheck.py` rebuilds every seed from the previous one, back to
the compiler written in assembly and the last kernel GNU's tools
assembled.

## Roadmap

- [x] 1. Hello world on the serial port
- [x] 2. Traps: exceptions and interrupts, the timer, keyboard input
- [x] 3. A small shell
- [x] 4. Memory management: a page allocator
- [x] 5. Paging: virtual memory
- [x] 6. A disk driver (virtio) and a simple file system
- [x] 7. User mode, programs and system calls
- [x] 8. Multitasking: running several programs at once
- [x] 9. A text editor inside the OS
- [x] 10-15. A compiler for **Hob, our own language**, written in assembly
  and running inside the OS. Hob is based on C, with its best-known
  mistakes fixed: slices that know their length, readable declarations,
  no undefined behavior... (design: [docs/language.md](docs/language.md)).
  Built in stages:
  - [x] 10. The lexer: cutting source code into tokens
  - [x] 11. Expressions: precedence, and the first machine code
  - [x] 12. Statements and functions
  - [x] 13. Types: integer sizes, type checking, pointers
  - [x] 14. Arrays, slices and strings; a small library written in Hob
  - [x] 15. Structures
- [x] 16. Rewrite parts of the OS in Hob, compiled inside the OS: its
  programs, the text editor included
- [x] 17-19. Rewrite the compiler in Hob: the compiler compiles itself,
  and the language can grow, in itself. In stages, each one checked
  against the assembly compiler:
  - [x] 17. The lexer in Hob, and `tokens` with it
  - [x] 18. The whole compiler in Hob, writing the same bytes as the
    assembly one
  - [x] 19. The compiler compiles itself, and the assembly one is removed
- [x] 20-23. A better code generator, so that every program, the compiler
  included, gets smaller and faster:
  - [x] 20. Temporaries in registers, constants in instructions: 25% smaller
    and faster
  - [x] 21. Variables in registers: about 10% smaller and faster
  - [x] 22. hobc's names in a hash table: hobc compiles itself almost 4
    times faster
  - [x] 23. Branches: compare and jump in one instruction, 4 to 8% smaller
- [x] 24-26. The kernel rebuilt inside the OS, with an assembler written in
  Hob:
  - [x] 24. An assembler, `asm`, for the programs in assembly: the same
    bytes as GNU's tools
  - [x] 25. The kernel assembled by `asm`: `.include`, its linker script
  - [x] 26. hobby_os boots the kernel it built, and builds without GNU's
    tools
- [x] 27-30. Beyond self-hosting:
  - [x] 27. Compressed instructions in `asm`: the kernel's code 20% smaller
  - [x] 28. A boot loader: the kernel loaded from HobbyFS, so a kernel
    assembled inside hobby_os boots with `reboot`
  - [x] 29. Folders in HobbyFS: `mkdir`, `cd`, paths, a current folder
    per process
  - [x] 30. Parts of the kernel in Hob: `hobc -k`, and the device tree
    reader, `dtb.hob`, checked by Hob's bounds
- [x] 31-34. A screen, a keyboard, and a game:
  - [x] 31. A screen: the virtio GPU, a font, the console on the screen
  - [x] 32. A keyboard: the virtio keyboard, typing in the window
  - [x] 33. Graphics for programs: the screen and the keys, as system calls
  - [x] 34. A game: two paddles and a ball
- [x] 35-38. Pipes, the Unix way:
  - [x] 35. File descriptors: open, read, write, close; standard input
    and output
  - [x] 36. Redirection: `wc < notes.txt`, `ls > list.txt`, `>>`
  - [x] 37. Pipes: `cat notes.txt | wc`, and process groups for Ctrl-C
  - [x] 38. Small tools that fit together: `cat`, `grep`, `head`, `sort`,
    `tee`
- [x] 39-42. Networking, from frames to the web:
  - [x] 39. A network card: Ethernet frames, and ARP
  - [x] 40. IP and ICMP: `ping`
  - [x] 41. UDP, through file descriptors; asking a DNS server
  - [x] 42. TCP: connections, and a web page
- [x] 43-46. The shell, a program like the others:
  - [x] 43. Programs start programs: `spawn` and `wait`
  - [x] 44. The rest of the shell's work as system calls: pipes, folders
  - [x] 45. `sh`: a shell in Hob
  - [x] 46. Logging in over the network
- [x] 47-49. Several harts (processor cores):
  - [x] 47. Waking the other harts; atomic instructions and spinlocks
  - [x] 48. Programs on every hart: one big lock for the kernel
  - [x] 49. Programs in parallel, measured
- [x] 50-52. Taking the big lock apart:
  - [x] 50. A block cache: the disk read once
  - [x] 51. A disk that sleeps: the file system's own lock, the disk
    waited for without the kernel lock
  - [x] 52. System calls without the big lock
- [x] 53-55. A file system that survives a crash:
  - [x] 53. Pulling the plug: `powercut`, and `check`, which finds the
    damage
  - [x] 54. A journal: every change to the file system whole, or not at
    all
  - [x] 55. The journal's cost: writing less
- [x] 56-72. Hob grows: the features [the design](docs/language.md#later)
  left for later, now that the compiler compiles itself:
  - [x] 56. `enum` and `switch`
  - [x] 57. `for x in slice`; `break` and `continue` that name their loop
  - [x] 58. `defer`
  - [x] 59. `try`: passing an error up in one word
  - [x] 60. Structures as values: copied, passed, returned, written in place
  - [x] 61. Constant expressions, and tables computed at compile time
  - [x] 62. Tagged unions and `match`
  - [x] 63. Function pointers
  - [x] 64. Methods
  - [x] 65. More than 8 registers' worth of parameters and results
  - [x] 66. Pointers that can't be null, and `?*T`
  - [x] 67. Better error messages: the line, a caret, several errors
  - [x] 68. Stack traces on a panic
  - [x] 69. Structures' offsets for the assembly; checks at compile time
  - [x] 70. Control registers, and the trap handler, in Hob
  - [x] 71. `test` blocks
  - [x] 72. Floating point
- [x] 73-75. Memory on demand: the kernel's page faults
  - [x] 73. Stacks that grow
  - [x] 74. Programs read from the disk as they run
  - [x] 75. Copies of a program share their pages: copy on write
- [x] 76-80. Hob grows again
  - [x] 76. Namespaces: `io.print`
  - [x] 77. `f32`
  - [x] 78. Generic functions
  - [x] 79. `nc`: a network program in Hob
  - [x] 80. `sort` rewritten with the new features
- [x] 81-90. Hob and the kernel, both ways
  - [x] 81. Generic structures: `List[T]`
  - [x] 82. Private names, and `import ... as`
  - [x] 83. Unused code left out
  - [x] 84. Floats kept in float registers, and `sqrt`
  - [x] 85. `poll`: waiting for several descriptors at once
  - [x] 86. TCP half-close: `shutdown`
  - [x] 87. `fork`
  - [x] 88. Read-only code
  - [x] 89. A chat server
  - [x] 90. `uniq`, `sort -k`, `wc -l`
- [x] 91-97. A desktop
  - [x] 91. A mouse
  - [x] 92. A font for windows
  - [x] 93. A desktop: windows to drag, a taskbar, a clock
  - [x] 94. Windows: focus, resize, minimize, maximize, close
  - [x] 95. A start menu
  - [x] 96. Buttons, and a calculator
  - [x] 97. A text editor in a window
- [x] 98-103. Programs in windows: each its own process
  - [x] 98. Memory that processes share
  - [x] 99. 16 file descriptors; gfx.hob draws into any memory
  - [x] 100. Windows for other programs: desk as a window server
  - [x] 101. The Calculator, a program of its own
  - [x] 102. The Editor and Processes: menus and dialogs across processes
  - [x] 103. A program that crashes doesn't take the desktop down
- [x] 104-109. A desktop to live in
  - [x] 104. Room for more: 32 processes, 32 descriptors
  - [x] 105. A terminal: the shell in a window
  - [x] 106. A clipboard between programs
  - [x] 107. A file browser
  - [x] 108. sketch and rally in windows
  - [x] 109. desk, more patient with programs that hang
- [x] 110-115. Developing on the desktop
  - [x] 110. Rename, and files moved and copied in Files
  - [x] 111. Terminal scrollback and colours
  - [x] 112. Full-screen programs in the Terminal
  - [x] 113. Undo and Find in the Editor
  - [x] 114. Build from the Editor
  - [x] 115. desk settings that are kept
- [x] 116-117. The network on the desktop
  - [x] 116. A chat window
  - [x] 117. A page viewer
- [x] 118-120. Hob, more comfortable
  - [x] 118. min, max, clamp and abs in std
  - [x] 119. Building strings
  - [x] 120. Several errors at once from hobc
- [x] 121-124. Rebuilding the OS from the desktop
  - [x] 121. mk: a make inside hobby_os
  - [x] 122. An 8 MiB disk
  - [x] 123. hobby_os's Mkfile: the kernel and hobc rebuilt inside, and checked
  - [x] 124. Make and restart into the new kernel, from the desktop
- [x] 125-128. The network, further
  - [x] 125. An address from DHCP
  - [x] 126. TCP when packets are lost
  - [x] 127. Pages from outside
  - [x] 128. Pictures: BMP, an image viewer, images in pages
- [x] 129-132. A friendlier desktop
  - [x] 129. Icons on the desktop
  - [x] 130. Files dragged into the Editor and the Terminal
  - [x] 131. A bigger font, as a setting
  - [x] 132. An About window
- [x] 133-136. Memory that comes back
  - [x] 133. `free`, and a heap allocator in std
  - [x] 134. Programs give memory back: pictures, pages, big files
  - [x] 135. The kernel takes it back: the heap shrinks
  - [x] 136. A long test: memory comes back to where it was
- [x] 137-140. Files, grown up
  - [x] 137. Longer names: a new disk format
  - [x] 138. When a file was changed: in Files and `ls -l`
  - [x] 139. Several files chosen, dragged and copied together
  - [x] 140. A Trash on the desktop
- [x] 141-144. Sound
  - [x] 141. A virtio-sound driver
  - [x] 142. Tones: a system call, and the first beep
  - [x] 143. A WAV player
  - [x] 144. Sounds in Rally and desk
- [x] 145-148. The desktop, by keyboard and right click
  - [x] 145. Right-click menus
  - [x] 146. Alt-Tab, and keys for windows
  - [x] 147. A picture as wallpaper
  - [x] 148. A task manager
- [x] 149-152. Processes and scheduling
  - [x] 149. Priorities: `nice`
  - [x] 150. `top` in the Terminal
  - [x] 151. Processes: sorted, a whole tree ended, a priority set
  - [x] 152. A CPU graph for each hart
- [x] 153-156. Debugging inside hobby_os
  - [x] 153. Breakpoints: one process stops and looks at another
  - [x] 154. A debugger, `dbg`: by Hob line, step, variables, the stack
  - [x] 155. A profiler, `prof`: where a program spends its time
  - [x] 156. Debug from the Editor
- [x] 157-160. Shared tools for programs
  - [x] 157. Open and Save dialogs, shared
  - [x] 158. Print Screen: screenshots as BMP files
  - [x] 159. Notifications
  - [x] 160. A clock with alarms
- [x] 161-164. Two machines
  - [x] 161. Two hobby_os's on one network
  - [x] 162. Files sent from one to the other
  - [x] 163. The other machine's folders in Files
  - [x] 164. A shared Sketch
- [x] 165-168. Room to grow
  - [x] 165. A 32 MiB disk
  - [x] 166. Compressed pictures (RLE BMPs)
  - [x] 167. Local time
  - [x] 168. Every key
- [x] 169-172. Hob, smoother
  - [x] 169. String constants
  - [x] 170. return f() for several values
  - [x] 171. Programs may reuse std's names
  - [x] 172. Clearer errors when a name is taken
- [x] 173-176. More machines
  - [x] 173. Machines by name
  - [x] 174. A remote shell: on beta ls
  - [x] 175. Folders in /public, and files dragged to a machine
  - [x] 176. Three machines
- [x] 177-180. The desktop, further
  - [x] 177. Notification history
  - [x] 178. A calendar
  - [x] 179. Several desktops
  - [x] 180. Themes
- [x] 181-184. The shell, grown up
  - [x] 181. History, and the line edited
  - [x] 182. Tab completion
  - [x] 183. Wildcards
  - [x] 184. Variables, $?, && and ||
- [x] 185-188. Hob's standard library
  - [x] 185. A generic map
  - [x] 186. Formatted strings
  - [x] 187. A list that grows
  - [x] 188. Enumerations by name
- [x] 189-192. Files, further
  - [x] 189. Symbolic links
  - [x] 190. find
  - [x] 191. df and du
  - [x] 192. Search in Files
- [x] 193-196. Things to make and play with
  - [x] 193. Shapes and fill in Sketch
  - [x] 194. A puzzle of our own
  - [x] 195. A tune editor
  - [x] 196. A screensaver
- [x] 197-200. Shell scripts
  - [x] 197. Scripts, with arguments
  - [x] 198. if, else and end
  - [x] 199. while and for
  - [x] 200. Jobs in the background
- [x] 201-204. Comparing and changing text
  - [x] 201. diff
  - [x] 202. patch
  - [x] 203. Find and Replace in the Editor
  - [x] 204. Changed lines in the Editor's margin
- [x] 205-208. Users and permissions
  - [x] 205. Users
  - [x] 206. Owners
  - [x] 207. Permissions
  - [x] 208. Remote logins as a user
- [x] 209-212. Hob, further
  - [x] 209. Closures
  - [x] 210. Interfaces
  - [x] 211. Iterators
  - [x] 212. A program rewritten with them
- [ ] 213-216. A spreadsheet
  - [ ] 213. A grid of cells
  - [ ] 214. Formulas
  - [ ] 215. Ranges and functions
  - [ ] 216. Saved, and in a window

The end goal: a **self-hosting** OS, able to rebuild itself from its own
source code with nothing but itself. Each generation is built by the previous
one: the GNU assembler builds the first OS and the first compiler (written in
assembly); from then on, the OS and the compiler are rebuilt inside the OS.
That's done. Since step 19, hobc is built by an earlier hobc, in a chain
that goes back to the assembly compiler. Since step 26, the kernel is
assembled inside hobby_os too, running on an earlier kernel, in a chain
that goes back to the last one GNU's tools assembled
([`tools/seedcheck.py`](tools/seedcheck.py) checks both chains). `make`
needs nothing but QEMU, Python (for the disk images, and to type into
hobby_os's shell), and the repository.
