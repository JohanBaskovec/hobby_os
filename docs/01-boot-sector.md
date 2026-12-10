# Step 1: A boot sector that says hello

**Goal:** get our own code running on a (virtual) PC with nothing else
underneath: no Linux, no Windows, no DOS.

**Code:** [`src/boot.asm`](../src/boot.asm) (about 30 instructions)

## What happens when a PC boots

1. The power comes on and the CPU starts running the **BIOS**, a small
   program stored in a chip on the motherboard (or, in a VM, provided by the
   emulator: QEMU and v86 both use one called *SeaBIOS*).
2. The BIOS checks the hardware, then looks at the boot disk.
3. It reads the disk's **first sector** (a sector is 512 bytes) into memory at
   address `0x7C00`.
4. If the last two bytes of that sector are `0x55 0xAA` (the "boot
   signature"), the BIOS jumps to `0x7C00`, and our code is now in charge.

That's the whole contract. Our OS starts out as 512 bytes, of which 510 can be
code and data.

## Real mode

The CPU starts in **16-bit real mode**, a mode that imitates the 1981
Intel 8086 so that old software still boots:

- Registers are 16 bits wide (`ax`, `bx`, `si`, `sp`, ...).
- Memory is reached as `segment * 16 + offset`, which gives just over 1 MiB.
- There is no memory protection: any code can read or write anything.
- The BIOS offers helper routines (print a character, read the disk, read the
  keyboard) that we call with the `int` instruction.

We'll leave real mode in step 2. For now it's convenient, because the BIOS
can print text for us.

## Walking through the code

```nasm
[bits 16]
[org 0x7C00]
```
Instructions to the assembler (NASM), not to the CPU: generate 16-bit code,
and compute every label's address as if the code starts at `0x7C00`, because
that's where the BIOS puts it.

```nasm
cli
xor ax, ax
mov ds, ax
mov es, ax
mov ss, ax
mov sp, 0x7C00
sti
```
We don't know what the BIOS left in the segment registers, so we zero them:
then an address is just its offset. We also give ourselves a **stack** (needed
by `call`/`ret`). The stack grows *downward*, so starting it at `0x7C00` uses
the free memory just below our code. `cli`/`sti` turn interrupts off and back
on so that nothing interrupts us halfway through moving the stack.

```nasm
mov ah, 0x0E
.next_char:
    lodsb
    test al, al
    jz .done
    int 0x10
    jmp .next_char
```
`int 0x10` is the BIOS video service. With `ah = 0x0E` ("teletype output") it
prints the character in `al`. `lodsb` loads the byte at `si` into `al` and
moves `si` forward. We loop until we reach the `0` that ends the string.

```nasm
.hang:
    hlt
    jmp .hang
```
There's nothing to return to, so we stop. `hlt` puts the CPU to sleep until
the next interrupt (the timer fires about 18 times a second), and the `jmp`
puts it back to sleep.

```nasm
times 510 - ($ - $$) db 0
dw 0xAA55
```
Pad with zeros up to byte 510, then write the signature. x86 stores numbers
"little-endian" (lowest byte first), so `0xAA55` lands on disk as `55 AA`.

## Try it

```bash
make run
```

You should see the BIOS messages, then:

```
Hello from hobby_os!
I am 512 bytes of assembly, running on bare metal.
```

Things to try:
- Change the message. What happens if it's too long to fit in 512 bytes?
  (NASM refuses: `times` gets a negative count.)
- Remove the `dw 0xAA55` line. The BIOS no longer considers the disk
  bootable.
- Look at the raw bytes: `xxd build/boot.bin | head`. Those bytes *are* the
  program; you can find your string in there.

## Next

512 bytes isn't enough for an OS. In [step 2](02-protected-mode.md) the boot
sector becomes a **bootloader**: it loads a bigger kernel from the disk and
switches the CPU into 32-bit protected mode.
