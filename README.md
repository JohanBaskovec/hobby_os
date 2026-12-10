# hobby_os

A small operating system written from scratch in x86 assembly, one step at a
time, with a lesson for every step.

## Running it

You need [NASM](https://nasm.us) (the assembler) and
[QEMU](https://www.qemu.org) (the virtual machine):

```bash
sudo apt install nasm qemu-system-x86     # Debian/Ubuntu
brew install nasm qemu                    # macOS
```

Then:

```bash
make run          # build and boot in a QEMU window
make run-term     # same, but inside your terminal
```

## The lessons

Each step is a commit in this repository and has a lesson in `docs/`:

| Step | What it adds | Lesson |
|------|--------------|--------|
| 1 | A 512-byte boot sector that prints a message | [docs/01-boot-sector.md](docs/01-boot-sector.md) |

## Design decisions (and why)

**32-bit x86 (i386), booted by the BIOS.** It's the best-documented platform
for hobby OSes, and it's the only one the in-browser emulator
[v86](https://github.com/copy/v86) supports, which is what lets this OS run on
a phone. 64-bit (x86-64) and UEFI could come later; they add complexity
without teaching much more at the start.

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

**File system: later, and simple first.** We'll start with a tiny flat file
system of our own (a table of names, sizes and start sectors), which takes an
afternoon to understand. Afterwards we can implement FAT12/16, the format of
floppies and USB sticks, so that files can be prepared on your computer.

## Roadmap

- [x] 1. Boot sector: hello world (BIOS, real mode)
- [ ] 2. Bootloader: load a kernel from disk, enter 32-bit protected mode
- [ ] 3. Run in the browser (v86), including on a phone
- [ ] 4. Interrupts: IDT, CPU exceptions, the timer
- [ ] 5. Keyboard driver
- [ ] 6. A small shell (type commands)
- [ ] 7. Memory management: physical page allocator, paging
- [ ] 8. A simple file system
- [ ] 9. User mode and system calls
- [ ] 10. Multitasking: running several programs at once
