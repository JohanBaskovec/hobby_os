# =============================================================================
# boot.s - the boot loader: loads the file "kernel" from the disk, and runs it
# =============================================================================
#
# Until step 27, QEMU loaded the kernel itself ("-kernel build/kernel"), so
# a kernel that hobby_os assembled ("asm @kernel.args") had to be copied out
# of the disk before it could run. Now QEMU loads THIS program instead, at
# 0x80200000, and OpenSBI jumps here as it jumped to the kernel, with:
#   a0 = the hart id
#   a1 = the address of the device tree
# This program reads the file "kernel" from the disk's file system, puts it
# at 0x80200000, and jumps to it with a0 and a1 unchanged: the kernel can't
# tell that it didn't come straight from QEMU. So a kernel written by asm,
# inside hobby_os, boots with "reboot".
#
# Steps:
#   1. Move out of the way: the kernel goes where we are, 0x80200000. We copy
#      ourselves to HIGH and jump into the copy. The code is position-
#      independent (la, branches and jumps are relative to pc), so the copy
#      runs as well as the original.
#   2. Set up the virtio disk, as src/disk.s does, but without interrupts:
#      we wait for each request by watching the used ring ("polling").
#   3. Read the superblock, then the root folder, to find "kernel".
#   4. Read its blocks, following the FAT, straight to 0x80200000.
#   5. Reset the disk, so the kernel finds it as OpenSBI left it, and jump.
#
# Since step 54, the file system has a journal (src/journal.hob): after a
# power cut, a change may be decided (in the journal's header) but only
# half in its places. The kernel finishes it when it boots; but we read
# the disk before the kernel: the root folder and the FAT. So we read
# those through the journal: a block its header lists, we read from the
# journal. (The kernel's contents never go through it: read as they are.)
#
# Everything the loader uses lives near HIGH: its code, then the virtio
# queue, a block buffer, the request header and the stack. Nothing is in
# .data or .bss: the whole loader is one section, copied in one go.
# =============================================================================

.equ LOAD,      0x80200000      # Where the kernel goes (its linker.ld says so)
.equ HIGH,      0x81000000      # Where the loader moves to: 14 MiB further.
.equ MAX_SIZE,  HIGH - LOAD - 512   # The biggest kernel that fits below us
                                # (- 512: the last block is read whole).

# The loader's memory, after its code at HIGH:
.equ QUEUE,     HIGH + 0x1000   # The virtio queue (one page)
.equ BUFFER,    HIGH + 0x2000   # One block, for the superblock, root, FAT
.equ HEADER,    HIGH + 0x2200   # A request's header (16 bytes)
.equ STATUS,    HIGH + 0x2210   # A request's status byte
.equ JOURNAL_AT, HIGH + 0x2400  # Where the journal's blocks start, less
                                # one (8 bytes), and its header (3 blocks
.equ JOURNAL,   HIGH + 0x2800   # at most, step 165)
.equ STACK_TOP, HIGH + 0x4000

# --- The virtio disk (see src/disk.s for the whole story) --------------------
.equ VIRTIO0,           0x10001000
.equ VIO_MAGIC,         0x000
.equ VIO_VERSION,       0x004
.equ VIO_DEVICE_ID,     0x008
.equ VIO_DRV_FEATURES,  0x020
.equ VIO_DRV_FEAT_SEL,  0x024
.equ VIO_QUEUE_SEL,     0x030
.equ VIO_QUEUE_NUM_MAX, 0x034
.equ VIO_QUEUE_NUM,     0x038
.equ VIO_QUEUE_READY,   0x044
.equ VIO_QUEUE_NOTIFY,  0x050
.equ VIO_STATUS,        0x070
.equ VIO_QUEUE_DESC,    0x080
.equ VIO_QUEUE_DRIVER,  0x090
.equ VIO_QUEUE_DEVICE,  0x0a0

.equ QUEUE_SIZE,        8
.equ Q_DESC,            0       # 8 descriptors x 16 bytes
.equ Q_AVAIL,           128     # flags (2), idx (2), ring (8 x 2)
.equ Q_USED,            256     # flags (2), idx (2), ring (8 x 8)
.equ DESC_F_NEXT,       1
.equ DESC_F_WRITE,      2

# --- HobbyFS (see src/fs.s) --------------------------------------------------
.equ BLOCK_SIZE,    512
.equ SB_FAT_START,  12          # Superblock fields (32 bits each)
.equ SB_DIR_START,  20
.equ SB_DIR_BLOCKS, 24
.equ SB_LOG_START,  32          # The journal (step 54): its first block,
.equ SB_LOG_BLOCKS, 36          # and how many (0: none)
.equ LOG_SLOTS,     272         # A change in it: 272 blocks at most
.equ LOG_HEAD_MAX,  3           # Its header: 3 blocks at most (step 165)
.equ ENTRY_SIZE,    64          # An entry: name (48 bytes, "" for
.equ E_FIRST,       48          # a free entry), first block (16 bits),
.equ E_TYPE,        50          # type (8 bits: 0 = file, 1 = folder),
.equ E_SIZE,        52          # size in bytes (32 bits)
.equ FAT_END,       0xffff      # In the FAT: the last block of a file

.equ UART_BASE,     0x10000000  # The serial port (see src/uart.s)
.equ UART_LSR,      5
.equ LSR_TX_IDLE,   0x20

.section .text.entry
.global _start
_start:
    # --- 1. Move to HIGH ------------------------------------------------------
    mv      s0, a0              # Keep the hart id and the device tree address
    mv      s1, a1              # for the kernel (the loader never uses s0, s1).
    la      t0, _start          # Where we are (0x80200000)...
    la      t1, loader_end      # ...up to the end of the loader.
    li      t2, HIGH
1:  ld      t3, 0(t0)           # Copy 8 bytes at a time.
    sd      t3, 0(t2)
    addi    t0, t0, 8
    addi    t2, t2, 8
    bltu    t0, t1, 1b
    fence.i                     # Instructions were written: make sure the
                                # CPU doesn't run stale ones from its cache.
    la      t0, moved           # Jump to "moved" in the copy: its address
    la      t1, _start          # here, plus the distance from here to HIGH.
    li      t2, HIGH
    sub     t2, t2, t1
    add     t0, t0, t2
    jr      t0

moved:                          # From here on, we run at HIGH.
    li      sp, STACK_TOP
    la      a0, msg_hello
    call    puts

    # --- 2. The disk ----------------------------------------------------------
    call    disk_init

    # --- 3. The superblock, then the root folder ------------------------------
    li      t0, JOURNAL         # No change in the journal, until we read
    sw      zero, 0(t0)         # its header.
    li      a0, 0
    call    read_buffer
    li      t0, BUFFER
    ld      t1, 0(t0)           # The magic: "HOBBYFS2", read as one
    li      t2, 0x3253465942424f48  # little-endian number.
    la      a0, msg_not_hobbyfs
    bne     t1, t2, fail
    lwu     s2, SB_FAT_START(t0)    # s2 = first block of the FAT
    lwu     s3, SB_DIR_START(t0)    # s3 = the root block being read
    lwu     s4, SB_DIR_BLOCKS(t0)
    add     s4, s4, s3              # s4 = the block after the root
    lwu     s6, SB_LOG_START(t0)    # The journal's header, if there's one:
    lwu     s7, SB_LOG_BLOCKS(t0)   # s6 = its first block, s7 = its blocks.
    beqz    s7, 1f
    addi    s8, s7, 1           # s8 = the header's blocks: room for a
    slli    s8, s8, 2           # number for each block of the journal,
    addi    s8, s8, 511         # and the count. (1 until step 164, 3 now.)
    srli    s8, s8, 9
    li      t2, LOG_HEAD_MAX
    bgtu    s8, t2, 1f
    add     t2, s6, s8          # The journal's blocks: 1, 2... from there.
    addi    t2, t2, -1
    li      t3, JOURNAL_AT
    sd      t2, 0(t3)
    mv      a0, s6
    li      a1, JOURNAL
    call    read_block
    li      t0, JOURNAL         # (A header that makes no sense: ignored.
    lwu     t1, 0(t0)           # The kernel will stop on it.)
    li      t2, LOG_SLOTS
    bgtu    t1, t2, 2f
    sub     t2, s7, s8
    bgtu    t1, t2, 2f
    li      s9, 1               # Its other blocks, as many as the
3:  lwu     t1, 0(t0)           # count needs: 128 numbers in each.
    addi    t1, t1, 1
    slli    t2, s9, 7
    bleu    t1, t2, 1f
    add     a0, s6, s9
    slli    a1, s9, 9
    li      t0, JOURNAL
    add     a1, a1, t0
    call    read_block
    li      t0, JOURNAL
    addi    s9, s9, 1
    j       3b
2:  sw      zero, 0(t0)
1:

.Lnext_dir_block:
    la      a0, msg_no_kernel
    bgeu    s3, s4, fail        # The whole root, and no "kernel".
    mv      a0, s3
    call    read_buffer
    li      s5, BUFFER          # s5 = the entry
.Lnext_entry:
    lbu     t0, 0(s5)
    beqz    t0, 1f              # A free entry: no name.
    lbu     t0, E_TYPE(s5)
    andi    t0, t0, 15          # (Its low 4 bits: step 207.)
    bnez    t0, 1f              # A folder (step 29): not a kernel.
    mv      a0, s5
    la      a1, name_kernel
    call    streq
    bnez    a0, .Lfound
1:  addi    s5, s5, ENTRY_SIZE
    li      t0, BUFFER + BLOCK_SIZE
    bltu    s5, t0, .Lnext_entry
    addi    s3, s3, 1
    j       .Lnext_dir_block

    # --- 4. Read the kernel ---------------------------------------------------
.Lfound:
    lhu     s3, E_FIRST(s5)     # s3 = the block to read
    lwu     s4, E_SIZE(s5)      # s4 = the bytes still to read
    la      a0, msg_empty
    beqz    s4, fail
    li      t0, MAX_SIZE
    la      a0, msg_too_big
    bgtu    s4, t0, fail

    la      a0, msg_loading     # "Loading kernel (21234 bytes)"
    call    puts
    mv      a0, s4
    call    put_decimal
    la      a0, msg_bytes
    call    puts

    li      s5, LOAD            # s5 = where the next block goes
.Lnext_block:
    li      t0, FAT_END         # The chain ends before the size does: the
    la      a0, msg_broken      # file system is damaged.
    beq     s3, t0, fail
    beqz    s3, fail
    mv      a0, s3              # Read the block where it belongs. (The last
    mv      a1, s5              # one is read whole, so up to 511 bytes after
    call    read_block          # the kernel get overwritten: its .bss, which
                                # it clears anyway.)
    addi    s5, s5, BLOCK_SIZE
    li      t0, BLOCK_SIZE
    bleu    s4, t0, .Lloaded
    sub     s4, s4, t0

    # The next block: entry s3 of the FAT, 2 bytes each, 256 per block.
    srli    a0, s3, 8
    add     a0, a0, s2
    call    read_buffer         # The FAT block with entry s3...
    andi    t0, s3, 255
    slli    t0, t0, 1
    li      t1, BUFFER
    add     t0, t0, t1
    lhu     s3, 0(t0)           # ...and the entry.
    j       .Lnext_block

    # --- 5. Run it ------------------------------------------------------------
.Lloaded:
    li      t0, VIRTIO0         # Reset the disk: the kernel sets it up from
    sw      zero, VIO_STATUS(t0)    # scratch, as after OpenSBI.
    fence.i                     # The kernel's code was just written.
    mv      a0, s0              # The hart id and the device tree, as OpenSBI
    mv      a1, s1              # gave them to us.
    li      t0, LOAD
    jr      t0

# fail: print the message a0 is the address of, and stop.
fail:
    call    puts
1:  wfi                         # Nothing more to do: wait forever.
    j       1b                  # (Quit QEMU with Ctrl-A then X.)

# -----------------------------------------------------------------------------
# disk_init: set up the virtio disk, as src/disk.s does: the handshake, then
# queue 0. The queue's page is at QUEUE.
# -----------------------------------------------------------------------------
disk_init:
    li      t0, VIRTIO0
    la      a0, msg_no_disk
    lw      t1, VIO_MAGIC(t0)   # Is there a virtio device, version 2, and is
    li      t2, 0x74726976      # it a block device?
    bne     t1, t2, fail
    lw      t1, VIO_VERSION(t0)
    li      t2, 2
    bne     t1, t2, fail
    lw      t1, VIO_DEVICE_ID(t0)
    bne     t1, t2, fail        # (2 = block device, too)

    sw      zero, VIO_STATUS(t0)    # Reset,
    li      t1, 1
    sw      t1, VIO_STATUS(t0)      # "I see you" (ACKNOWLEDGE),
    li      t1, 1 | 2
    sw      t1, VIO_STATUS(t0)      # "I can drive you" (DRIVER),
    sw      zero, VIO_DRV_FEAT_SEL(t0)  # features: none of bits 0-31,
    sw      zero, VIO_DRV_FEATURES(t0)
    li      t1, 1
    sw      t1, VIO_DRV_FEAT_SEL(t0)    # bit 32 (VERSION_1, "modern"),
    sw      t1, VIO_DRV_FEATURES(t0)
    li      t1, 1 | 2 | 8
    sw      t1, VIO_STATUS(t0)      # "Agreed?" (FEATURES_OK)
    lw      t1, VIO_STATUS(t0)
    andi    t1, t1, 8
    la      a0, msg_disk_setup
    beqz    t1, fail

    li      t1, QUEUE           # Clear the queue's page: it's only RAM, with
    li      t2, QUEUE + 4096    # whatever was there before.
1:  sd      zero, 0(t1)
    addi    t1, t1, 8
    bltu    t1, t2, 1b

    sw      zero, VIO_QUEUE_SEL(t0) # Queue 0.
    lw      t1, VIO_QUEUE_NUM_MAX(t0)
    li      t2, QUEUE_SIZE
    bltu    t1, t2, fail
    sw      t2, VIO_QUEUE_NUM(t0)
    li      t1, QUEUE + Q_DESC  # Where its three parts are. (Below 4 GiB:
    sw      t1, VIO_QUEUE_DESC(t0)  # the high halves stay 0.)
    sw      zero, VIO_QUEUE_DESC + 4(t0)
    li      t1, QUEUE + Q_AVAIL
    sw      t1, VIO_QUEUE_DRIVER(t0)
    sw      zero, VIO_QUEUE_DRIVER + 4(t0)
    li      t1, QUEUE + Q_USED
    sw      t1, VIO_QUEUE_DEVICE(t0)
    sw      zero, VIO_QUEUE_DEVICE + 4(t0)
    li      t1, 1
    sw      t1, VIO_QUEUE_READY(t0)
    li      t1, 1 | 2 | 8 | 4
    sw      t1, VIO_STATUS(t0)      # "Ready" (DRIVER_OK).

    # The three descriptors, the same for every request but the data's
    # address: the header (the device reads it), the data, the status byte
    # (the device writes them).
    li      t1, QUEUE + Q_DESC
    li      t2, HEADER
    sd      t2, 0(t1)
    li      t2, 16
    sw      t2, 8(t1)
    li      t2, DESC_F_NEXT
    sh      t2, 12(t1)
    li      t2, 1
    sh      t2, 14(t1)          # next: descriptor 1
    li      t2, BLOCK_SIZE
    sw      t2, 16 + 8(t1)
    li      t2, DESC_F_NEXT | DESC_F_WRITE
    sh      t2, 16 + 12(t1)
    li      t2, 2
    sh      t2, 16 + 14(t1)     # next: descriptor 2
    li      t2, STATUS
    sd      t2, 32 + 0(t1)
    li      t2, 1
    sw      t2, 32 + 8(t1)
    li      t2, DESC_F_WRITE
    sh      t2, 32 + 12(t1)
    ret

# -----------------------------------------------------------------------------
# read_block: read a block of the disk.
#   a0 = the block (a HobbyFS block is a disk sector: 512 bytes)
#   a1 = where to put it
# read_buffer: the same, to BUFFER, for the file system's own blocks:
# through the journal (step 54). If its header lists the block, it's read
# from the journal: the newest version, maybe not in its place yet.
# -----------------------------------------------------------------------------
read_buffer:
    li      a1, BUFFER
    li      t0, JOURNAL
    lwu     t1, 0(t0)           # t1 = blocks in the journal's change
    li      t2, 0               # t2 = the one we look at
1:  bgeu    t2, t1, read_block  # Not there: read it as it is.
    addi    t2, t2, 1
    slli    t3, t2, 2
    add     t3, t3, t0
    lwu     t3, 0(t3)           # Where it goes...
    bne     t3, a0, 1b
    li      t0, JOURNAL_AT      # ...ours: read it from the journal, block
    ld      a0, 0(t0)           # start + head - 1 + its number (1, 2...).
    add     a0, a0, t2
read_block:
    li      t0, HEADER          # The header: type 0 = read, a reserved
    sw      zero, 0(t0)         # word, the sector.
    sw      zero, 4(t0)
    sd      a0, 8(t0)
    li      t1, QUEUE
    sd      a1, 16 + 0(t1)      # Descriptor 1: the data goes there.
    li      t0, STATUS
    li      t2, 0xff            # The device overwrites it with 0.
    sb      t2, 0(t0)

    lhu     t2, Q_AVAIL + 2(t1) # Offer descriptor 0: ring[idx % 8] = 0,
    andi    t3, t2, QUEUE_SIZE - 1  # then idx + 1.
    slli    t3, t3, 1
    add     t3, t3, t1
    sh      zero, Q_AVAIL + 4(t3)
    fence   rw, rw
    addi    t2, t2, 1
    sh      t2, Q_AVAIL + 2(t1)
    fence   rw, rw
    li      t0, VIRTIO0
    sw      zero, VIO_QUEUE_NOTIFY(t0)

    # Wait until the device has done it: its count of finished requests, in
    # the used ring, reaches ours (t2). Nothing else to do meanwhile, so we
    # just keep looking: "polling". (The kernel can't afford that: other
    # programs could run meanwhile. It waits for the disk's interrupt.)
1:  fence   rw, rw
    lhu     t3, Q_USED + 2(t1)
    bne     t3, t2, 1b

    li      t0, STATUS
    lbu     t0, 0(t0)
    la      a0, msg_disk_error
    bnez    t0, fail
    ret

# -----------------------------------------------------------------------------
# streq: are two zero-terminated strings the same? a0, a1 = their addresses.
# Returns a0 = 1 if so, else 0.
# -----------------------------------------------------------------------------
streq:
1:  lbu     t0, 0(a0)
    lbu     t1, 0(a1)
    bne     t0, t1, 2f
    beqz    t0, 3f              # Both ended together.
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       1b
2:  li      a0, 0
    ret
3:  li      a0, 1
    ret

# -----------------------------------------------------------------------------
# puts: print the zero-terminated string a0 is the address of.
# putc: print the character a0. Both straight to the serial port.
# -----------------------------------------------------------------------------
puts:
    mv      t2, a0
1:  lbu     a0, 0(t2)
    beqz    a0, 2f
    li      t0, UART_BASE
3:  lbu     t1, UART_LSR(t0)    # Wait until the UART can take a byte...
    andi    t1, t1, LSR_TX_IDLE
    beqz    t1, 3b
    sb      a0, 0(t0)           # ...and give it one.
    addi    t2, t2, 1
    j       1b
2:  ret

# -----------------------------------------------------------------------------
# put_decimal: print a0 in decimal. The digits come out last one first, so
# they're written backwards into a small buffer on the stack, then printed.
# -----------------------------------------------------------------------------
put_decimal:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    addi    t2, sp, 23
    sb      zero, 0(t2)         # The end of the string.
    li      t1, 10
1:  remu    t0, a0, t1          # The last digit...
    addi    t0, t0, '0'
    addi    t2, t2, -1
    sb      t0, 0(t2)           # ...goes before the others.
    divu    a0, a0, t1
    bnez    a0, 1b
    mv      a0, t2
    call    puts
    ld      ra, 24(sp)
    addi    sp, sp, 32
    ret

msg_hello:          .asciz "\r\nhobby_os boot loader\r\n"
msg_loading:        .asciz "Loading kernel ("
msg_bytes:          .asciz " bytes)\r\n"
name_kernel:        .asciz "kernel"
msg_no_disk:        .asciz "boot: there is no disk\r\n"
msg_disk_setup:     .asciz "boot: setting up the disk failed\r\n"
msg_disk_error:     .asciz "boot: the disk reported an error\r\n"
msg_not_hobbyfs:    .asciz "boot: the disk isn't HobbyFS\r\n"
msg_no_kernel:      .asciz "boot: there is no file \"kernel\" on the disk\r\n"
msg_empty:          .asciz "boot: the file \"kernel\" is empty\r\n"
msg_too_big:        .asciz "boot: the file \"kernel\" is too big\r\n"
msg_broken:         .asciz "boot: the file \"kernel\" is damaged (its FAT chain is too short)\r\n"

.balign 8                       # The copy goes 8 bytes at a time.
loader_end:
