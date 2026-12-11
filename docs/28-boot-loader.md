# Step 28: a boot loader

**Goal:** the kernel that runs is a file on hobby_os's disk. QEMU starts a
small program, the **boot loader**, which reads the file `kernel` from
HobbyFS and runs it. So a kernel that hobby_os assembles boots with a plain
`reboot`: no copying it out to your computer any more.

**Code:** [`src/boot.s`](../src/boot.s), [`src/boot.ld`](../src/boot.ld),
[`src/boot.args`](../src/boot.args), [`Makefile`](../Makefile),
[`tests/boot.py`](../tests/boot.py)

## What you'll see

```
$ make run
...
hobby_os boot loader
Loading kernel (21234 bytes)

hobby_os 0.11 - booted on hart 0
RAM: 128 MiB at 0x0000000080000000, 32239 pages of 4 KiB free
...
hobby> edit kernel.s
```

Change the banner, `msg_banner` near the end of `kernel.s` (say "hobby_os
0.11 (mine)"), save with Ctrl-S, quit with Ctrl-Q. Then:

```
hobby> asm @kernel.args
asm: wrote kernel (21242 bytes)
hobby> reboot
Rebooting...
...
hobby_os boot loader
Loading kernel (21242 bytes)

hobby_os 0.11 (mine) - booted on hart 0
```

hobby_os changed its kernel, from inside, and runs the new one. Before this
step, that took `make kernel-out`, then `make run BOOT=build/disk-kernel`:
a trip through your computer.

## Who loads what

When QEMU starts, three programs run, one after another:

1. QEMU's own few instructions at 0x1000, which jump to
2. OpenSBI, the firmware, at 0x80000000. It prepares the machine and
   jumps, in supervisor mode, to 0x80200000, where QEMU put the file given
   with `-kernel`. Until now that was the kernel. Now it's
3. the boot loader, `build/boot`, 1,432 bytes. It loads the kernel and
   jumps to it.

A real computer does the same in more stages: firmware in a chip, which
loads a loader from the disk (often in two parts, since the first one must
fit in 446 bytes of the disk's first sector), which loads the kernel.
QEMU spares us that: it puts our loader in memory itself.

The kernel must not see the difference. OpenSBI jumps to it with two values
in registers: `a0`, the hart's number, and `a1`, the address of the
**device tree** (the description of the machine, step 4). The loader keeps
them in `s0` and `s1`, which it never uses for anything else, and gives
them back in `a0` and `a1` when it jumps to the kernel.

## Moving out of the way

The kernel must be at 0x80200000: its linker script says so, and every
address in it was computed from there. But that's where the loader is. So
the first thing the loader does is copy itself elsewhere, to `HIGH`
(0x81000000), and jump into the copy:

```
    la      t0, _start          # Where we are (0x80200000)...
    la      t1, loader_end      # ...up to the end of the loader.
    li      t2, HIGH
1:  ld      t3, 0(t0)           # Copy 8 bytes at a time.
    sd      t3, 0(t2)
    addi    t0, t0, 8
    addi    t2, t2, 8
    bltu    t0, t1, 1b
    fence.i
```

Memory then looks like this (with 128 MiB):

| Address | What |
|---------|------|
| 0x80000000 | OpenSBI (the kernel can't even read it) |
| 0x80200000 | the loader, then the kernel, read over it |
| 0x81000000 | the loader's copy: its code, then the disk's queue, a block buffer, the stack |
| 0x87e00000 | the device tree |

How can the copy run at another address than the one it was assembled
for? Because nothing in it depends on where it is. Branches and jumps say
"so many bytes forward" (step 24). And `la` isn't "load this address", it's
`auipc` + `addi`: "pc plus so many bytes". Run at 0x80200000 or at
0x81000000, `la t0, msg_hello` finds `msg_hello`, which moved too. Such
code is called **position-independent**. The loader only uses absolute
addresses for what doesn't move: `LOAD`, `HIGH` and what's above it, the
devices.

Jumping into the copy, then, means computing where `moved` is in it: where
it is here, plus the distance from here to `HIGH`.

```
    la      t0, moved
    la      t1, _start
    li      t2, HIGH
    sub     t2, t2, t1
    add     t0, t0, t2
    jr      t0
```

Why `fence.i`? A CPU may keep instructions it read in a cache, apart from
the data it reads and writes. We wrote instructions with `sd`: `fence.i`
tells the CPU to forget what it may have read before at those addresses.
QEMU doesn't need it, a real CPU does. The loader does it again after
loading the kernel.

The loader has no `.data` or `.bss`: strings and code, in one section
([`boot.ld`](../src/boot.ld)), so one copy moves everything. Its variables
are at fixed addresses above `HIGH` (`.equ QUEUE, HIGH + 0x1000`, ...).

## The disk, without interrupts

The loader reads the disk as the kernel's driver does (step 6): the same
handshake with the virtio device, the same queue, the same three
descriptors per request (the header, the 512 bytes, the status byte). But
it waits differently. The kernel's driver sleeps (`wfi`) until the disk's
interrupt: meanwhile, other programs can run. The loader has nothing else
to do, and no trap handler: it just looks at the used ring until the
device has moved its counter:

```
1:  fence   rw, rw
    lhu     t3, Q_USED + 2(t1)
    bne     t3, t2, 1b
```

That's **polling**. A trap handler, the interrupt controller (the PLIC),
interrupts in `sie`: none of that is needed. The descriptors are the same
for every request, but for the address of the data, so `disk_init` fills
them in once, and `read_block` only changes that address and the sector.

Before jumping to the kernel, the loader resets the device (`STATUS = 0`):
the kernel then finds it as OpenSBI left it, and sets it up from scratch.

## Finding the kernel

The rest is HobbyFS, as step 6 describes it, read by hand:

1. **The superblock**, block 0. It starts with "HOBBYFS" and a zero byte:
   8 bytes, which `ld` reads as one number to compare with
   0x0053465942424f48. That's the string backwards: RISC-V is
   little-endian, the first byte ('H', 0x48) is the lowest. (The first
   version of the loader had 'Y' and 'F' the wrong way round, and said
   "the disk isn't HobbyFS".) Then where the FAT and the directory are.
2. **The directory**: its blocks, 16 entries of 32 bytes in each. An entry
   whose name is "" is free. We compare the others with "kernel".
3. **The file**: its first block and its size are in its entry. Each
   block is read straight to its place, from 0x80200000 on: no copying.
   The next block is in the FAT, 2 bytes per block, 256 per FAT block:
   entry `b` is in FAT block `b / 256`, at byte `(b % 256) * 2`.

```
    srli    a0, s3, 8           # b / 256
    add     a0, a0, s2          # + the FAT's first block
    call    read_buffer
    andi    t0, s3, 255         # (b % 256) * 2
    slli    t0, t0, 1
    ...
    lhu     s3, 0(t0)           # the next block
```

For a 21 KiB kernel: 42 blocks, and 41 FAT blocks read to find them (the
same FAT block, again and again: see the exercises), plus the superblock
and the directory. A virtual disk does that in a blink.

The last block is read whole, 512 bytes, even if the file ends earlier: up
to 511 bytes after the kernel get overwritten. That's the start of its
`.bss`, which the kernel clears before using it anyway (step 1).

The file mustn't reach the loader either: the loader checks that it isn't
bigger than `HIGH - LOAD - 512`, 14 MiB. And if the chain of blocks ends
before the size does, the disk is damaged: the loader says so rather than
jump into half a kernel.

## When it can't boot

The loader prints what's wrong, then waits forever (`wfi`):

```
boot: there is no disk
boot: the disk isn't HobbyFS
boot: there is no file "kernel" on the disk
boot: the file "kernel" is empty
boot: the file "kernel" is too big
boot: the file "kernel" is damaged (its FAT chain is too short)
```

Quit QEMU with Ctrl-A then X. The worst case is a kernel that loads but
doesn't work: `asm` wrote it, but your change broke it. Then the machine
can't run the tools that would fix it. Two ways out, from your computer:

- `make run BOOT=build/kernel`: QEMU loads the kernel `make` built, itself,
  without the loader. Fix `kernel.s` and assemble it again from there.
- Change `src/kernel.s` on your computer: `make run` builds it, and puts
  `build/kernel` on the disk in place of the broken one. (`make run` also
  puts it back if the disk has no `kernel` at all: `tools/mkfs.py
  --if-missing`.)

Real systems keep the previous kernel for this: see the exercises.

## Why `reboot` loads the new kernel

`reboot` asks OpenSBI to reset the machine (step 3). QEMU then starts over:
it writes OpenSBI and the file given with `-kernel` into memory again, as
when it started. So the loader is back at 0x80200000, over the kernel that
was running, and it loads the file `kernel` again: the new one.

The loader is assembled by asm too, in hobby_os, as the kernel is:
`asm @boot.args`. Once, not twice: the kernel is assembled again by
itself, to check it works well enough to do it (step 26), but the loader
doesn't run asm. `tests/asm.py` checks that asm writes the same loader as
GNU's tools, and [`tests/boot.py`](../tests/boot.py) runs it: it loads the
kernel, then a kernel assembled in hobby_os (with its banner changed) after
`reboot`, and it must refuse the broken disks above (all but the too big
kernel: a 2 MiB disk can't hold one).

The seeds don't change: `seed/kernel` is still booted directly by the
build, without the loader. The builds start with a disk that holds only
what they need, and no kernel.

## Try it

```bash
make run
```

```
hobby> asm @kernel.args
hobby> reboot
```

With another file than `kernel`, the loader says what it misses:

```
hobby> cp kernel kernel.old
hobby> rm kernel
hobby> reboot
```

(`make run` puts `build/kernel` back.) The tests:

```bash
python3 tests/boot.py
```

### Exercises

- **The FAT block**: the loader reads a FAT block for each block of the
  kernel, the same one 42 times. Keep the number of the block in the
  buffer, and read it only when it changes.
- **A fallback**: if a key is pressed while the loader starts (read the
  UART's line status, `LSR_RX_READY`), load `kernel.old` instead.
  `cp kernel kernel.old` before trying a new kernel, and a broken one is
  no longer a problem.
- **A check**: `asm` could write a checksum at the end of the kernel, and
  the loader refuse a kernel whose checksum is wrong.
- **The device tree**: the loader assumes the disk at 0x10001000 and the
  serial port at 0x10000000. The kernel reads the RAM's size from the
  device tree; the loader could find the devices there too.

## Next

Folders in HobbyFS: all files are in one directory of 128 entries, which
`ls` already fills to more than half. A folder will be a file holding
directory entries.
