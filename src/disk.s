# =============================================================================
# disk.s - driver for the virtio block device (QEMU's virtual disk)
# =============================================================================
#
# VIRTIO is a standard way for a virtual machine to offer devices (disks,
# network cards, keyboards...) to the OS running inside it. Instead of
# imitating a real disk controller, with all its quirks, the device and the
# driver simply share data structures in RAM.
#
# On QEMU's virt board, virtio devices sit at 0x10001000, 0x10002000, ...
# Each has a few registers (memory-mapped, like the UART). We use the first
# slot, where the Makefile attaches the disk. Its interrupt line is 1.
#
# How a request works:
#
#   1. The driver describes the request with three DESCRIPTORS (entries in a
#      table in RAM, each pointing to a buffer):
#        - a header: "read" or "write", and which sector (512-byte block);
#        - the data buffer (512 bytes);
#        - a status byte, which the device fills in (0 = OK).
#      The three are chained together: each says which one comes next.
#   2. It puts the first descriptor's number in the AVAILABLE ring ("here's
#      a new request"), and writes to the device's QueueNotify register.
#   3. The device does the work, copying the data straight to or from RAM
#      by itself (DMA, "direct memory access"), puts the descriptor number
#      in the USED ring ("done"), and raises an interrupt.
#
#   desc table     ┌──────────┐   ┌──────────┐   ┌──────────┐
#                  │ 0 header │──►│ 1 data   │──►│ 2 status │
#                  └──────────┘   └──────────┘   └──────────┘
#   available ring: [0, ...]   driver → device: "request 0 is ready"
#   used ring:      [0, ...]   device → driver: "request 0 is done"
#
# Devices don't go through the CPU's page tables: the addresses we give them
# are physical. Our kernel's memory is identity-mapped (virtual = physical),
# so we can pass our addresses as they are.
#
# We handle one request at a time, so we always use descriptors 0, 1, 2.
# (Since step 51, the process waiting for one sleeps, and another may run:
# the file system's lock, which every user of the disk holds, keeps it
# from sending a second request meanwhile.)
#
# Since step 50, disk_read and disk_write go through the block cache
# (cache.hob): a sector read once stays in memory. disk_device_read and
# disk_device_write are the device itself.
#
# Since step 53, the shell's "powercut n" lets n more writes reach the
# disk, then cuts the power: the next write never happens, and the machine
# stops there, as if unplugged. What the file system wrote until then is
# on the disk; what it meant to write after, isn't. "check" (check.hob),
# after a reboot, says what that broke. (docs/53-pulling-the-plug.md)
# =============================================================================

.include "riscv.inc"
.include "hart.inc"

.equ VIRTIO0,           0x10001000

# virtio-mmio registers (offsets)
.equ VIO_MAGIC,         0x000   # Reads "virt" (0x74726976)
.equ VIO_VERSION,       0x004   # 2 = modern virtio-mmio
.equ VIO_DEVICE_ID,     0x008   # 2 = block device, 0 = empty slot
.equ VIO_DEV_FEATURES,  0x010   # Features the device offers...
.equ VIO_DEV_FEAT_SEL,  0x014   # ...bits 0-31 (sel 0) or 32-63 (sel 1)
.equ VIO_DRV_FEATURES,  0x020   # Features the driver accepts
.equ VIO_DRV_FEAT_SEL,  0x024
.equ VIO_QUEUE_SEL,     0x030   # Which queue the next registers talk about
.equ VIO_QUEUE_NUM_MAX, 0x034   # Max number of descriptors in that queue
.equ VIO_QUEUE_NUM,     0x038   # Number of descriptors we'll use
.equ VIO_QUEUE_READY,   0x044
.equ VIO_QUEUE_NOTIFY,  0x050   # Write a queue number: "new request"
.equ VIO_INT_STATUS,    0x060   # Why the device interrupted
.equ VIO_INT_ACK,       0x064   # Write the same bits: "interrupt seen"
.equ VIO_STATUS,        0x070   # Driver/device handshake (see below)
.equ VIO_QUEUE_DESC,    0x080   # Physical address of the descriptor table
.equ VIO_QUEUE_DRIVER,  0x090   # ... of the available ring
.equ VIO_QUEUE_DEVICE,  0x0a0   # ... of the used ring
.equ VIO_CONFIG,        0x100   # Device-specific: disk size in sectors

# Status bits: the driver sets them one after the other during start-up.
.equ STATUS_ACKNOWLEDGE, 1      # "I see you're there"
.equ STATUS_DRIVER,      2      # "I know how to drive you"
.equ STATUS_DRIVER_OK,   4      # "Ready: let's go"
.equ STATUS_FEATURES_OK, 8      # "We agree on the features"

.equ QUEUE_SIZE,        8       # Descriptors in our queue (3 are enough)

# Layout of our queue, all in one page:
.equ Q_DESC,            0       # 8 descriptors x 16 bytes
.equ Q_AVAIL,           128     # flags (2), idx (2), ring (8 x 2)
.equ Q_USED,            256     # flags (2), idx (2), ring (8 x 8)

# A descriptor (16 bytes)
.equ DESC_ADDR,         0       # Physical address of the buffer (64 bits)
.equ DESC_LEN,          8       # Its length (32 bits)
.equ DESC_FLAGS,        12      # (16 bits)
.equ DESC_NEXT,         14      # Next descriptor in the chain (16 bits)
.equ DESC_F_NEXT,       1       # Flag: the chain continues in DESC_NEXT
.equ DESC_F_WRITE,      2       # Flag: the DEVICE writes into this buffer

.equ BLK_T_IN,          0       # Request type: read from the disk
.equ BLK_T_OUT,         1       # Request type: write to the disk

.equ SECTOR_SIZE,       512
.equ CACHE_BYTES,       71728   # size_of(Cache), cache.hob: cache_init checks

.section .text
.global disk_init
.global disk_read
.global disk_write
.global disk_device_read
.global disk_device_write
.global cmd_cache
.global cmd_powercut
.global disk_handle_interrupt
.global disk_present
.global disk_sectors
.global disk_sleeps

# -----------------------------------------------------------------------------
# disk_init: find the virtio disk and set it up.
# Prints what it finds. Without a disk, disk_present stays 0.
# -----------------------------------------------------------------------------
disk_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)

    la      a0, block_cache     # The cache (step 50): is its room right?
    li      a1, CACHE_BYTES
    call    cache_init
    beqz    a0, .Lcache_size_panic

    li      s0, VIRTIO0
    lw      t0, VIO_MAGIC(s0)   # Is there a virtio device, version 2,
    li      t1, 0x74726976      # and is it a disk?
    bne     t0, t1, .Lno_disk
    lw      t0, VIO_VERSION(s0)
    li      t1, 2
    bne     t0, t1, .Lno_disk
    lw      t0, VIO_DEVICE_ID(s0)
    li      t1, 2
    bne     t0, t1, .Lno_disk

    # The start-up handshake, as the virtio specification orders it.
    sw      zero, VIO_STATUS(s0)            # 1. Reset the device.
    li      t1, STATUS_ACKNOWLEDGE          # 2. "I see you."
    sw      t1, VIO_STATUS(s0)
    ori     t1, t1, STATUS_DRIVER           # 3. "I can drive you."
    sw      t1, VIO_STATUS(s0)

    # 4. Features: optional abilities, one bit each. We accept none of the
    #    disk's extras (bits 0-31), only VERSION_1 (bit 32), which means "I
    #    speak modern virtio".
    li      t2, 0
    sw      t2, VIO_DRV_FEAT_SEL(s0)
    sw      zero, VIO_DRV_FEATURES(s0)
    li      t2, 1
    sw      t2, VIO_DRV_FEAT_SEL(s0)
    li      t2, 1                           # Bit 32 = bit 0 of the high half
    sw      t2, VIO_DRV_FEATURES(s0)
    ori     t1, t1, STATUS_FEATURES_OK      # 5. "Those are my features."
    sw      t1, VIO_STATUS(s0)
    lw      t2, VIO_STATUS(s0)              # 6. Did the device agree?
    andi    t2, t2, STATUS_FEATURES_OK
    beqz    t2, .Lsetup_failed

    # 7. Set up queue 0, the one for requests.
    sw      zero, VIO_QUEUE_SEL(s0)
    lw      t2, VIO_QUEUE_NUM_MAX(s0)
    li      t3, QUEUE_SIZE
    bltu    t2, t3, .Lsetup_failed          # Too small for us.
    sw      t3, VIO_QUEUE_NUM(s0)

    call    page_alloc                      # One zeroed page for the queue.
    beqz    a0, .Lsetup_failed
    la      t0, queue
    sd      a0, 0(t0)
    li      s0, VIRTIO0                     # (page_alloc changed t regs)
    addi    t1, a0, Q_DESC                  # Tell the device where the three
    sw      t1, VIO_QUEUE_DESC(s0)          # parts are (64-bit addresses,
    srli    t1, t1, 32                      # written as two 32-bit halves).
    sw      t1, VIO_QUEUE_DESC + 4(s0)
    addi    t1, a0, Q_AVAIL
    sw      t1, VIO_QUEUE_DRIVER(s0)
    srli    t1, t1, 32
    sw      t1, VIO_QUEUE_DRIVER + 4(s0)
    addi    t1, a0, Q_USED
    sw      t1, VIO_QUEUE_DEVICE(s0)
    srli    t1, t1, 32
    sw      t1, VIO_QUEUE_DEVICE + 4(s0)
    li      t1, 1
    sw      t1, VIO_QUEUE_READY(s0)

    lw      t1, VIO_STATUS(s0)              # 8. "Ready."
    ori     t1, t1, STATUS_DRIVER_OK
    sw      t1, VIO_STATUS(s0)

    # The disk's size, in sectors, is in the configuration area.
    lwu     t1, VIO_CONFIG(s0)
    lwu     t2, VIO_CONFIG + 4(s0)
    slli    t2, t2, 32
    or      t1, t1, t2
    la      t0, disk_sectors
    sd      t1, 0(t0)
    li      t1, 1
    la      t0, disk_present
    sd      t1, 0(t0)

    la      a0, msg_disk        # "Disk: 2048 KiB (virtio)"
    call    uart_puts
    la      t0, disk_sectors
    ld      a0, 0(t0)
    srli    a0, a0, 1           # 2 sectors = 1 KiB
    call    print_dec
    la      a0, msg_kib
    call    uart_puts
    j       .Linit_done

.Lsetup_failed:
    li      t1, 128             # Status bit 7: "FAILED", I give up.
    sw      t1, VIO_STATUS(s0)
    la      a0, msg_setup_failed
    call    uart_puts
    j       .Linit_done
.Lno_disk:
    la      a0, msg_no_disk
    call    uart_puts
.Linit_done:
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# disk_read / disk_write: read or write one 512-byte sector, through the
# block cache (step 50: cache_read, cache_write, in cache.hob). A write
# goes to the disk at once, and to the cache.
#   a0 = sector number, a1 = address of a 512-byte buffer
# -----------------------------------------------------------------------------
#
# Since step 51, the caller must hold the file system's lock (fs.s): two
# processes must not use the disk, or the cache, at once. (Before the
# scheduler starts, only one process runs: no need.)
# -----------------------------------------------------------------------------
#
# Since step 54, a read asks the file system's journal first: a block of
# the change being made is there, newer than on the disk.
# -----------------------------------------------------------------------------
disk_read:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      a0, 16(sp)
    sd      a1, 8(sp)
    call    disk_check_lock
    mv      a2, a1
    mv      a1, a0
    la      a0, journal         # In the change being made? (fs.s's journal)
    call    journal_read
    bnez    a0, 1f
    ld      a1, 16(sp)          # No: the cache, or the disk.
    ld      a2, 8(sp)
    la      a0, block_cache
    call    cache_read
1:  ld      ra, 24(sp)
    addi    sp, sp, 32
    ret

disk_write:
    mv      t2, ra
    call    disk_check_lock
    mv      ra, t2
    mv      a2, a1
    mv      a1, a0
    la      a0, block_cache
    j       cache_write

# disk_check_lock: stop the kernel if we don't hold the file system's lock.
# (Only t0 and t1 change.)
disk_check_lock:
    la      t0, disk_sleeps
    ld      t0, 0(t0)
    beqz    t0, 1f
    la      t0, fs_owner        # Do we hold the lock?
    ld      t0, 0(t0)
    ld      t1, H_PROC(tp)
    bne     t0, t1, .Lno_lock_panic
1:  ret

# cmd_cache: the shell's "cache" (cache.hob prints).
cmd_cache:
    la      a0, block_cache
    j       cache_command

# -----------------------------------------------------------------------------
# powercut [n]: the shell's command. With n: the power goes out after n
# more writes to the disk (0: at the next one). Without: is one coming?
#   a0 = the rest of the command line
# -----------------------------------------------------------------------------
cmd_powercut:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    lbu     t0, 0(a0)
    beqz    t0, 2f
    call    parse_dec
    bnez    a1, 4f
    addi    t1, a0, 1           # n writes, then the cut: n + 1 to go.
    la      t0, powercut
    sd      t1, 0(t0)
2:  la      t0, powercut        # "powercut: off", or "powercut: after 3
    ld      s0, 0(t0)           # more disk writes"
    la      a0, msg_powercut_off
    beqz    s0, 3f
    la      a0, msg_powercut_1
    call    uart_puts
    addi    a0, s0, -1
    call    print_dec
    la      a0, msg_powercut_2
3:  call    uart_puts
    j       5f
4:  la      a0, msg_powercut_usage
    call    uart_puts
5:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# power_out: the power cut. Say so, and stop the machine: the firmware
# powers it off (QEMU quits), in the middle of whatever was going on.
power_out:
    la      a0, msg_power_out
    call    uart_puts
    call    sbi_shutdown
1:  wfi                         # (If the firmware can't: stop here.)
    j       1b

# -----------------------------------------------------------------------------
# disk_device_read / disk_device_write: transfer one 512-byte sector, with
# the device.
#   a0 = sector number, a1 = address of a 512-byte buffer
# Wait until the transfer is done. Panic on an error.
# -----------------------------------------------------------------------------
disk_device_read:
    li      a2, BLK_T_IN
    j       disk_request
disk_device_write:
    la      t0, powercut        # A power cut on the way (step 53)? It counts
    ld      t1, 0(t0)           # the writes left, + 1: 0 = none.
    beqz    t1, 1f
    addi    t1, t1, -1
    sd      t1, 0(t0)
    beqz    t1, power_out       # This one never reaches the disk.
1:  li      a2, BLK_T_OUT
    # Fall through.

# disk_request: a0 = sector, a1 = buffer, a2 = BLK_T_IN or BLK_T_OUT
disk_request:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      t0, disk_present
    ld      t0, 0(t0)
    beqz    t0, .Lno_disk_panic

    # The request header: type, a reserved word, the sector number.
    la      t0, request_header
    sw      a2, 0(t0)
    sw      zero, 4(t0)
    sd      a0, 8(t0)
    la      t1, request_status
    li      t2, 0xff            # The device will overwrite this with 0.
    sb      t2, 0(t1)

    la      t3, queue
    ld      t3, 0(t3)           # t3 = our queue page

    # Descriptor 0: the header (16 bytes), the device reads it.
    sd      t0, Q_DESC + 0*16 + DESC_ADDR(t3)
    li      t4, 16
    sw      t4, Q_DESC + 0*16 + DESC_LEN(t3)
    li      t4, DESC_F_NEXT
    sh      t4, Q_DESC + 0*16 + DESC_FLAGS(t3)
    li      t4, 1
    sh      t4, Q_DESC + 0*16 + DESC_NEXT(t3)

    # Descriptor 1: the data. For a read, the DEVICE writes into it.
    sd      a1, Q_DESC + 1*16 + DESC_ADDR(t3)
    li      t4, SECTOR_SIZE
    sw      t4, Q_DESC + 1*16 + DESC_LEN(t3)
    li      t4, DESC_F_NEXT
    bnez    a2, 1f              # Write request: the device only reads it.
    ori     t4, t4, DESC_F_WRITE
1:  sh      t4, Q_DESC + 1*16 + DESC_FLAGS(t3)
    li      t4, 2
    sh      t4, Q_DESC + 1*16 + DESC_NEXT(t3)

    # Descriptor 2: the status byte, the device writes it.
    sd      t1, Q_DESC + 2*16 + DESC_ADDR(t3)
    li      t4, 1
    sw      t4, Q_DESC + 2*16 + DESC_LEN(t3)
    li      t4, DESC_F_WRITE
    sh      t4, Q_DESC + 2*16 + DESC_FLAGS(t3)
    sh      zero, Q_DESC + 2*16 + DESC_NEXT(t3)

    # Offer descriptor 0 in the available ring: ring[idx % size] = 0,
    # then idx = idx + 1. A CPU may reorder memory writes when it thinks
    # nobody can tell the difference, but a device can. The fences force the
    # order: descriptors before the new idx, the new idx before the notify.
    lhu     t4, Q_AVAIL + 2(t3) # t4 = avail idx
    andi    t5, t4, QUEUE_SIZE - 1
    slli    t5, t5, 1
    add     t5, t5, t3
    sh      zero, Q_AVAIL + 4(t5)
    fence   rw, rw
    addi    t4, t4, 1
    sh      t4, Q_AVAIL + 2(t3)
    fence   rw, rw
    li      t0, VIRTIO0
    sw      zero, VIO_QUEUE_NOTIFY(t0)  # "Queue 0 has something for you."

    # Wait until the device moves the used ring's idx. Same pattern as
    # console_getc: interrupts off while checking, so that the completion
    # interrupt can't slip in between the check and the sleep.
    #
    # Since step 51 the process SLEEPS: other processes run meanwhile, and
    # other harts take the kernel lock (sleep gives it up). The disk's
    # interrupt wakes us up (disk_handle_interrupt). Until the scheduler
    # starts (disk_sleeps = 0: disk_init, fs_init), nobody else could run:
    # we wait as we did until step 50, with wfi on the boot hart, which
    # takes the disk's interrupt, and by looking again and again on another.
2:  li      t5, SSTATUS_SIE
    csrc    sstatus, t5
    fence   rw, rw
    la      t3, queue
    ld      t3, 0(t3)
    la      t1, last_used
    lhu     t0, Q_USED + 2(t3)  # Device's count of finished requests
    lhu     t2, 0(t1)           # Our count of finished requests
    bne     t0, t2, 3f
    la      t6, disk_sleeps
    ld      t6, 0(t6)
    beqz    t6, 5f
    la      a0, last_used       # The channel: what the interrupt changes.
    call    sleep
    j       2b
5:  ld      t6, H_STATE(tp)     # The disk's interrupt goes to the boot hart
    li      t4, HART_BOOT       # only (plic.s). Another hart would sleep
    bne     t6, t4, 4f          # until its next tick: it looks again at once.
    wfi
4:  csrs    sstatus, t5
    j       2b
3:  csrs    sstatus, t5
    addi    t2, t2, 1
    sh      t2, 0(t1)

    la      t0, request_status
    lbu     t0, 0(t0)
    bnez    t0, .Lio_error_panic
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

.Lno_disk_panic:
    la      a0, msg_no_disk_panic
    j       panic
.Lcache_size_panic:
    la      a0, msg_cache_size
    j       panic
.Lio_error_panic:
    la      a0, msg_io_error
    j       panic
.Lno_lock_panic:
    la      a0, msg_no_lock
    j       panic

# -----------------------------------------------------------------------------
# disk_handle_interrupt: called (through the PLIC) when the disk interrupts.
# Acknowledge it, and wake up the process waiting for its request (step
# 51): it finds the completion by itself, in the used ring.
# -----------------------------------------------------------------------------
disk_handle_interrupt:
    li      t0, VIRTIO0
    lw      t1, VIO_INT_STATUS(t0)
    sw      t1, VIO_INT_ACK(t0)
    la      a0, last_used
    j       wakeup              # (It returns to our caller.)

.section .rodata
msg_disk:           .asciz "Disk: "
msg_kib:            .asciz " KiB (virtio)\r\n"
msg_no_disk:        .asciz "Disk: none found\r\n"
msg_setup_failed:   .asciz "Disk: found, but setting it up failed\r\n"
msg_no_disk_panic:  .asciz "disk: there is no disk"
msg_io_error:       .asciz "disk: the device reported an error"
msg_no_lock:        .asciz "disk: used without the file system's lock (fs_lock)"
msg_cache_size:     .asciz "disk: CACHE_BYTES isn't size_of(Cache) (cache.hob)"
msg_powercut_off:   .asciz "powercut: off\r\n"
msg_powercut_1:     .asciz "powercut: after "
msg_powercut_2:     .asciz " more disk writes\r\n"
msg_powercut_usage: .asciz "Usage: powercut [n]: the power goes out after n more disk writes\r\n"
msg_power_out:      .asciz "\r\n[powercut: the power is out]\r\n"

.section .bss
.balign 8
queue:          .dword 0        # Address of the page holding our queue
disk_present:   .dword 0        # 1 if a disk was found and set up
disk_sectors:   .dword 0        # Disk size in 512-byte sectors
powercut:       .dword 0        # Disk writes before the power cut, + 1 (step 53)
disk_sleeps:    .dword 0        # 1 once the scheduler runs: a process
                                # waiting for the disk sleeps (kernel.s)
request_header: .space 16       # type (32 bits), reserved (32), sector (64)
last_used:      .half 0         # How many completions we've seen
request_status: .byte 0         # Written by the device: 0 = success
.balign 8
block_cache:    .space CACHE_BYTES  # The block cache: cache.hob's Cache
