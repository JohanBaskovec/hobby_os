# =============================================================================
# fs.s - HobbyFS, a small FAT-style file system, with folders
# =============================================================================
#
# The disk is a row of 512-byte blocks (one block = one sector):
#
#   block 0          superblock: "HOBBYFS2", then where everything else is
#   blocks 1-256     FAT (File Allocation Table): a 16-bit number per block
#                        0      = free
#                        0xFFFF = last block of a file (or reserved)
#                        n      = the file continues in block n
#   blocks 257-320   the root folder: 512 entries of 64 bytes (step 162)
#                        name (48 bytes, zero-terminated; "" = a free entry)
#                        first block (16 bits, 0 if the file is empty)
#                        type (8 bits): 0 = a file, 1 = a folder,
#                            2 = a link (step 189: links.hob)
#                        (8 bits unused, 0)
#                        size in bytes (32 bits; 0 for a folder)
#                        when it was changed (64 bits, step 138): seconds
#                        since 1970 (UTC), 0 if it isn't known
#   blocks 321-65534 file contents, and the other folders (since step 54:
#                    the journal first, 321-595, see below)
#
# A file is a CHAIN of blocks: its entry gives the first one, and the FAT
# says which one comes next, until 0xFFFF:
#
#   entry:  "hobbyfs.txt", first block 22, 1306 bytes
#   FAT:    [22] = 23    [23] = 24    [24] = 0xFFFF
#
# A FOLDER (step 29) is a chain of blocks too, holding entries like the
# root's: 8 per block. It starts with one block, and gets one more when
# it's full. Only the root has a fixed size, and fixed blocks (257-320, not
# a chain). A folder is known by its first block: the root's is 257.
#
# Before step 137 an entry was 32 bytes, with names of 23 characters at
# most, and the magic was "HOBBYFS" and a zero byte. That older disk is
# refused with a message: tools/mkfs.py makes it again, keeping its files.
#
# Those are the numbers of tools/mkfs.py's disks since step 165: 32 MiB
# less a block, 65535 blocks, as many as 16-bit entries can number. (Steps
# 162-164: 8 MiB, a FAT of 64 blocks, the root at 65-128. Steps 137-161: a root of 32 blocks, 256
# entries. Steps 122-136: the root at 65-80. Steps 44 to 121: 4 MiB, a FAT of 32 blocks, the root at 33-48. Until
# then: 2 MiB, a FAT of 16 blocks, a root of 8: 128 entries.) The kernel
# reads them in the superblock, so it reads any of them.
#
# A PATH names a file through folders: "src/kernel.s", "/disk/hello.txt",
# "../notes". It starts at the root if it begins with "/", or else at the
# process's CURRENT FOLDER (proc_cwd, which "cd" changes). "." is the folder
# itself, ".." the one above. A path is first NORMALIZED, as text: with the
# current folder "/work", "../src/./kernel.s" becomes "/src/kernel.s". Then
# it's WALKED from the root: find "src" in the root, it must be a folder,
# find "kernel.s" in it. ".." never reaches the disk: folders don't know
# their parent, the text does.
#
# The FAT is small (128 KiB), so we keep a copy in memory, and write it back
# after every change. Folders are read from the disk when needed, a block at
# a time (into fs_dirbuf).
#
# Since step 51 the file system has a lock of its own, which a process
# keeps while it sleeps, waiting for the disk: see fs_lock below.
#
# Since step 54, a change to the file system is whole or not at all, even
# when the power goes out in its middle: its blocks (folders, the FAT) go
# through a JOURNAL (journal.hob), written to the disk when the change is
# done, at the last fs_unlock. The superblock says where the journal is:
#
#   blocks 49-113    the journal: a header, then 64 blocks (tools/mkfs.py)
#   blocks 114-8191  file contents, and the other folders
#
# (An older disk has no journal: the changes go to the disk directly.)
#
# Numbers on this disk are little-endian, like RISC-V (unlike the device
# tree), so plain lhu/lwu instructions read them.
# =============================================================================

.include "riscv.inc"
.include "hart.inc"
.include "journal.inc"          # Journal.SIZE: hobc -k writes it (step 69)

.equ BLOCK_SIZE,        512
.equ FAT_END,           0xFFFF

# Superblock fields (offsets)
.equ SB_MAGIC,          0       # "HOBBYFS2" (before step 137: "HOBBYFS\0")
.equ SB_BLOCK_COUNT,    8
.equ SB_FAT_START,      12
.equ SB_FAT_BLOCKS,     16
.equ SB_DIR_START,      20
.equ SB_DIR_BLOCKS,     24
.equ SB_DATA_START,     28
.equ SB_LOG_START,      32      # The journal (step 54): its first block,
.equ SB_LOG_BLOCKS,     36      # and how many (0: none)

# Entry fields (offsets)
.equ ENTRY_SIZE,        64
.equ E_NAME,            0
.equ NAME_MAX,          47      # 48 bytes, including the terminating zero
.equ E_FIRST,           48      # 16 bits
.equ E_TYPE,            50      # 8 bits
.equ E_OWNER,           51      # 8 bits: whose it is, a user's number
                                # (step 206; 0, root, on older disks)
.equ E_SIZE,            52      # 32 bits
.equ E_TIME,            56      # 64 bits: when it was changed (step 138)
.equ RTC_BASE,          0x00101000  # The clock (syscall.s's clock, step 93)
.equ LIST_COLUMN,       24      # fs_list: where the sizes start (a long
                                # name pushes them, by one space)
.equ T_FILE,            0
.equ T_FOLDER,          1
.equ T_LINK,            2       # Its contents: a path (step 189)
.equ T_KIND,            15      # The type: E_TYPE's low 4 bits. Above
.equ T_NO_READ,         16      # them (step 207), what others (not its
.equ T_NO_WRITE,        32      # owner, not root) may not do: read it,
                                # change it (a folder: what it holds)

.equ PATH_MAX,          127     # A normalized path: 128 bytes with its 0
                                # (proc.s keeps the current folder in as many)
.equ MAX_FAT_BLOCKS,    256     # Room we reserve for the in-memory FAT:
                                # disks of 65535 blocks (32 MiB) at most,
                                # the most a FAT of 16-bit entries can
                                # number (step 165; 64 and 8 MiB before).

# Error codes returned by the functions below (system calls return them
# negated: -1 for "no such file")
.equ FS_OK,             0
.equ FS_NOT_FOUND,      1
.equ FS_BAD_NAME,       2
.equ FS_DIR_FULL,       3
.equ FS_DISK_FULL,      4
.equ FS_NO_FS,          5
.equ FS_BAD_ADDRESS,    6       # (Used by system calls: a bad pointer.)
.equ FS_NOT_FOLDER,     7       # "a/b" where a is a file; cd to a file
.equ FS_IS_FOLDER,      8       # reading or writing a folder as a file
.equ FS_NOT_EMPTY,      9       # deleting a folder that holds something
.equ FS_EXISTS,         10      # mkdir with a name that's taken
                                # (file.hob adds 11 to 14: open files)
.equ FS_TOO_MANY_LINKS, 27      # links.hob: a loop of links? (step 189)
.equ FS_NOT_A_LINK,     28      # read_link on a file or a folder
.equ FS_NOT_ALLOWED,    29      # not ours, and closed to others (207)

.section .text
.global fs_init
.global fs_list
.global fs_entries              # For system call 23, list (step 44)
.global fs_read
.global fs_write
.global fs_delete
.global fs_mkdir
.global fs_chdir
.global fs_rename               # System call 39 (step 110)
.global fs_print_error
.global free_chain              # For proc.s: a program's file (step 74)
.global fs_open_entry           # For file.hob, the open files (step 35):
.global fs_update_entry
.global fs_flush
.global alloc_block
.global fat_get
.global fat_set
.global is_data_block
.global fs_lock                 # The file system's lock (step 51)
.global fs_unlock
.global fs_locked
.global fs_owner
.global fs_check                # The shell's "check" (step 53)
.global fs_journal              # and "journal" (step 55)
.global fs_layout
.global fs_space                # System call 42 (step 132)
.global fs_chown                # System call 53 (step 206)
.global fs_chmod                # System call 54 (step 207)
.global fs_symlink              # System calls 48 and 49 (step 189), and
.global fs_read_link            # for links.hob:
.global fs_walk
.global fs_normalize
.global fs_lookup_link
.global check_ready
.global journal                 # For disk.s (step 54)

# -----------------------------------------------------------------------------
# THE FILE SYSTEM'S LOCK (step 51)
#
# Until step 50, a process waiting for the disk kept the big kernel lock:
# nothing else ran in the kernel meanwhile, so nobody could find the file
# system half-way through a change (a block taken in the FAT, but not yet
# in the file's chain; a folder block read into fs_dirbuf, not yet used).
# Now it SLEEPS while the disk works (disk.s), and the other harts take the
# kernel lock and go on. The file system needs a lock of its own: one that
# its holder keeps while it sleeps, a SLEEP LOCK. Whoever wants it while
# another process has it sleeps too, until fs_unlock wakes them.
#
#   fs_owner   the process slot that holds it, or 0
#   fs_depth   how many times it took it: a function that holds it may
#              call another that takes it (fs_open_entry calls fs_write;
#              "ls > list.txt" writes to a file while fs_list runs). Only
#              the last fs_unlock lets go.
#
# The two variables need no protection of their own: they're only touched
# with the kernel lock held, and nobody sleeps between looking at them and
# changing them.
#
# Every way into the file system takes it: each public function below
# (fs_read is locked_read, called with the lock: fs_locked), file.hob's
# open files, proc_spawn loading a program, the shell's "sector". And
# disk_read and disk_write check it's held (disk.s): a way forgotten
# stops the kernel, at once, instead of corrupting the disk now and then.
# -----------------------------------------------------------------------------
fs_lock:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    li      t0, SSTATUS_SIE     # Interrupts off (sleep wants them off), and
    csrrc   s1, sstatus, t0     # s1: were they on?
    ld      s0, H_PROC(tp)      # s0 = us
1:  la      t0, fs_owner
    ld      t1, 0(t0)
    beq     t1, s0, 3f          # Ours already: one level deeper.
    beqz    t1, 2f              # Free: ours.
    la      a0, fs_owner        # Someone else's: wait for fs_unlock, then
    call    sleep               # look again (another waiter may have been
    j       1b                  # quicker).
2:  sd      s0, 0(t0)
3:  la      t0, fs_depth
    ld      t1, 0(t0)
    addi    t1, t1, 1
    sd      t1, 0(t0)
    andi    s1, s1, SSTATUS_SIE # Interrupts as they were.
    csrs    sstatus, s1
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# fs_unlock: one level less. At the last one, the change made with the
# lock, if any, is done: write it, through the journal (step 54). Then the
# lock is free: wake up whoever waits for it.
fs_unlock:
    la      t0, fs_depth
    ld      t1, 0(t0)
    addi    t1, t1, -1
    bnez    t1, 2f
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, journal         # (With the lock still: the disk wants it.)
    call    journal_commit
    la      t0, fs_freed        # The blocks freed by the change are free
    li      t1, MAX_FAT_BLOCKS * BLOCK_SIZE / 16  # now. (8 KiB: one bit
    add     t1, t0, t1                            # per block.)
1:  sd      zero, 0(t0)
    addi    t0, t0, 8
    bltu    t0, t1, 1b
    la      t0, fs_depth
    sd      zero, 0(t0)
    la      a0, fs_owner
    sd      zero, 0(a0)
    ld      ra, 8(sp)
    addi    sp, sp, 16
    j       wakeup              # (It returns to our caller.)
2:  sd      t1, 0(t0)
    ret

# fs_meta_write: write a block of the file system itself (a folder's, the
# FAT's): through the journal, with the change being made (step 54).
# Files' contents go to the disk directly (disk_write).
#   a0 = the block, a1 = the buffer
fs_meta_write:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    mv      a2, a1
    mv      a1, a0
    la      a0, journal
    call    journal_write
    beqz    a0, .Ljournal_full
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
.Ljournal_full:
    la      a0, msg_journal_full
    call    panic

# -----------------------------------------------------------------------------
# fs_locked: call a function with the lock held: take it, call, let it go.
#   t6 = the function; a0-a4 = its arguments
#   returns what it returns, in a0-a4
# The public functions are made of it: fs_read is "la t6, locked_read; j
# fs_locked". proc_spawn and the shell's "sector" use it too.
# -----------------------------------------------------------------------------
fs_locked:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    mv      s0, t6
    sd      a0, 0(sp)
    sd      a1, 8(sp)
    sd      a2, 16(sp)
    sd      a3, 24(sp)
    sd      a4, 32(sp)
    call    fs_lock
    ld      a0, 0(sp)
    ld      a1, 8(sp)
    ld      a2, 16(sp)
    ld      a3, 24(sp)
    ld      a4, 32(sp)
    jalr    s0
    sd      a0, 0(sp)
    sd      a1, 8(sp)
    sd      a2, 16(sp)
    sd      a3, 24(sp)
    sd      a4, 32(sp)
    call    fs_unlock
    ld      a0, 0(sp)
    ld      a1, 8(sp)
    ld      a2, 16(sp)
    ld      a3, 24(sp)
    ld      a4, 32(sp)
    ld      ra, 56(sp)
    ld      s0, 48(sp)
    addi    sp, sp, 64
    ret

fs_list:
    la      t6, locked_list
    j       fs_locked
fs_entries:
    la      t6, locked_entries
    j       fs_locked
fs_read:
    la      t6, locked_read
    j       fs_locked
fs_write:
    la      t6, locked_write
    j       fs_locked
fs_delete:
    la      t6, locked_delete
    j       fs_locked
fs_mkdir:
    la      t6, locked_mkdir
    j       fs_locked
fs_chdir:
    la      t6, locked_chdir
    j       fs_locked
fs_rename:
    la      t6, locked_rename
    j       fs_locked
fs_open_entry:
    la      t6, locked_open_entry
    j       fs_locked
fs_update_entry:
    la      t6, locked_update_entry
    j       fs_locked
fs_journal:                     # The shell's "journal" (step 55; journal.hob
    la      a0, journal         # prints).
    j       journal_command
fs_check:                       # check.hob reads the whole file system:
    la      t6, check_command   # nothing may change meanwhile.
    j       fs_locked
fs_symlink:
    la      t6, locked_symlink
    j       fs_locked
fs_chown:
    la      t6, locked_chown
    j       fs_locked
fs_chmod:
    la      t6, locked_chmod
    j       fs_locked
fs_read_link:
    la      t6, link_read       # (links.hob)
    j       fs_locked

# fs_space: for system call 42 (step 132). -> a0 = the blocks for files'
# contents, in all, a1 = how many of them are free (0 and 0 without a file
# system). With the lock: the FAT doesn't change while it's counted.
fs_space:
    la      t6, locked_space
    j       fs_locked
locked_space:
    la      t0, fs_ready
    ld      t0, 0(t0)
    beqz    t0, 1f
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    count_free_blocks
    mv      a1, a0
    la      t0, fs_block_count
    ld      a0, 0(t0)
    la      t0, fs_data_start
    ld      t0, 0(t0)
    sub     a0, a0, t0
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
1:  li      a0, 0
    li      a1, 0
    ret

# fs_layout: for check.hob. -> a0 = the number of blocks (0 if there's no
# file system), a1 = the first block for contents, a2 = the root's first
# block, a3 = how many blocks the root has
fs_layout:
    la      t0, fs_ready
    ld      a0, 0(t0)
    beqz    a0, 1f
    la      t0, fs_block_count
    ld      a0, 0(t0)
    la      t0, fs_data_start
    ld      a1, 0(t0)
    la      t0, fs_dir_start
    ld      a2, 0(t0)
    la      t0, fs_dir_blocks
    ld      a3, 0(t0)
1:  ret

# -----------------------------------------------------------------------------
# transfer_blocks: read or write several consecutive blocks.
#   a0 = first block, a1 = number of blocks, a2 = memory buffer,
#   a3 = the function to use: disk_read or disk_write
# (Passing a function as an argument: the same trick as the shell's table.)
# -----------------------------------------------------------------------------
transfer_blocks:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
1:  beqz    s1, 2f
    mv      a0, s0
    mv      a1, s2
    jalr    s3                  # disk_read(block, buffer) or disk_write(...)
    addi    s0, s0, 1
    addi    s1, s1, -1
    addi    s2, s2, BLOCK_SIZE
    j       1b
2:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# fs_flush: write the in-memory FAT back to the disk (through the journal,
# step 54): the blocks of it that changed since it was last written (step
# 55). Writing a small file changes an entry or two, in one block of 32:
# until step 55, all 32 were written, twice with the journal.
# -----------------------------------------------------------------------------
fs_flush:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    li      s1, 0               # s1 = which block of the FAT
1:  la      t0, fs_fat_blocks
    ld      t0, 0(t0)
    bgeu    s1, t0, 3f
    srli    t0, s1, 3           # Its bit in fs_fat_dirty: changed?
    la      t1, fs_fat_dirty
    add     t0, t0, t1
    lbu     t1, 0(t0)
    andi    t2, s1, 7
    srl     t1, t1, t2
    andi    t1, t1, 1
    beqz    t1, 2f
    li      t1, 1               # Yes: not any more,
    sll     t1, t1, t2
    lbu     t2, 0(t0)
    xori    t1, t1, -1
    and     t2, t2, t1
    sb      t2, 0(t0)
    la      t0, fs_fat_start    # and written: block fat_start + s1, from
    ld      a0, 0(t0)           # fs_fat + 512 x s1.
    add     a0, a0, s1
    slli    a1, s1, 9
    la      t0, fs_fat
    add     a1, a1, t0
    call    fs_meta_write
2:  addi    s1, s1, 1
    j       1b
3:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# fs_init: read the superblock and the FAT.
# Prints what it finds. If it all works, fs_ready becomes 1.
# -----------------------------------------------------------------------------
fs_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)

    la      t0, disk_present
    ld      t0, 0(t0)
    beqz    t0, .Linit_done     # No disk: nothing to do.

    li      a0, 0               # Block 0: the superblock.
    la      a1, fs_super
    call    disk_read
    la      t0, fs_super        # Does it start with "HOBBYFS2"? The 8
    ld      t1, SB_MAGIC(t0)    # bytes, read as one little-endian number.
    li      t2, 0x3253465942424f48
    beq     t1, t2, 1f
    li      t2, 0x0053465942424f48  # "HOBBYFS" and a zero: the older format.
    beq     t1, t2, .Lold_hobbyfs
    j       .Lnot_hobbyfs
1:

    # Copy the layout into variables, and check the FAT fits our buffer.
    la      t0, fs_super
    lwu     t1, SB_BLOCK_COUNT(t0)
    la      t2, fs_block_count
    sd      t1, 0(t2)
    lwu     t1, SB_FAT_START(t0)
    la      t2, fs_fat_start
    sd      t1, 0(t2)
    lwu     t1, SB_FAT_BLOCKS(t0)
    la      t2, fs_fat_blocks
    sd      t1, 0(t2)
    li      t3, MAX_FAT_BLOCKS
    bgtu    t1, t3, .Lunsupported
    slli    t1, t1, 8           # Each FAT block describes 256 blocks.
    lwu     t3, SB_BLOCK_COUNT(t0)
    bgtu    t3, t1, .Lunsupported
    lwu     t1, SB_DIR_START(t0)
    la      t2, fs_dir_start
    sd      t1, 0(t2)
    la      t2, fs_root_entry   # The root's made-up entry: a folder, at
    sh      t1, E_FIRST(t2)     # its first block. (See fs_walk.)
    lwu     t1, SB_DIR_BLOCKS(t0)
    la      t2, fs_dir_blocks
    sd      t1, 0(t2)
    lwu     t1, SB_DATA_START(t0)
    la      t2, fs_data_start
    sd      t1, 0(t2)

    # The journal (step 54): a change the power cut in its middle? Finish
    # it, before reading anything else.
    la      a0, journal
    lwu     a1, SB_LOG_START(t0)
    lwu     a2, SB_LOG_BLOCKS(t0)
    la      t1, fs_block_count
    ld      a3, 0(t1)
    call    journal_init
    bltz    a0, .Ljournal_broken
    beqz    a0, 1f
    sd      a0, 0(sp)
    la      a0, msg_replayed_1  # "File system: a change the power cut,
    call    uart_puts           # finished from the journal (34 blocks)"
    ld      a0, 0(sp)
    call    print_dec
    la      a0, msg_replayed_2
    call    uart_puts
1:
    # Load the FAT into memory.
    la      t0, fs_fat_start
    ld      a0, 0(t0)
    la      t0, fs_fat_blocks
    ld      a1, 0(t0)
    la      a2, fs_fat
    la      a3, disk_read
    call    transfer_blocks

    li      t1, 1
    la      t0, fs_ready
    sd      t1, 0(t0)

    la      a0, msg_fs          # "File system: HobbyFS, 2035 KiB free"
    call    uart_puts
    call    count_free_blocks
    srli    a0, a0, 1           # 2 blocks = 1 KiB
    call    print_dec
    la      a0, msg_kib_free
    call    uart_puts
    j       .Linit_done

.Lold_hobbyfs:
    la      a0, msg_old_hobbyfs
    call    uart_puts
    j       .Linit_done
.Lnot_hobbyfs:
    la      a0, msg_not_hobbyfs
    call    uart_puts
    j       .Linit_done
.Lunsupported:
    la      a0, msg_unsupported
    call    uart_puts
    j       .Linit_done
.Ljournal_broken:
    la      a0, msg_journal_broken
    call    panic
.Linit_done:
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# Small helpers on the in-memory FAT
# -----------------------------------------------------------------------------

# fat_get: a0 = block -> a0 = its FAT entry
fat_get:
    la      t0, fs_fat
    slli    a0, a0, 1           # 2 bytes per entry
    add     t0, t0, a0
    lhu     a0, 0(t0)
    ret

# fat_set: a0 = block, a1 = new FAT entry
# (Its block of the FAT changed: fs_fat_dirty, step 55.)
fat_set:
    la      t0, fs_fat
    slli    t1, a0, 1
    add     t0, t0, t1
    sh      a1, 0(t0)
    # Fall through: its block of the FAT changed.

# fat_dirty: a0 = block -> the block of the FAT that holds its entry
# changed (256 entries per block of the FAT). A bit for each, in
# fs_fat_dirty: 32 bytes for 256 (step 165; a dword of 64 before).
# Leaves a0 as it is.
fat_dirty:
    srli    t1, a0, 8           # Which block of the FAT,
    srli    t0, t1, 3           # which byte of fs_fat_dirty,
    andi    t1, t1, 7           # which bit.
    li      t2, 1
    sll     t2, t2, t1
    la      t1, fs_fat_dirty
    add     t0, t0, t1
    lbu     t1, 0(t0)
    or      t1, t1, t2
    sb      t1, 0(t0)
    ret

# is_data_block: a0 = block -> a0 = 1 if it's a valid block for file
# contents (so neither 0, nor 0xFFFF, nor the superblock/FAT/root).
is_data_block:
    la      t0, fs_data_start
    ld      t0, 0(t0)
    bltu    a0, t0, 1f
    la      t0, fs_block_count
    ld      t0, 0(t0)
    bgeu    a0, t0, 1f
    li      a0, 1
    ret
1:  li      a0, 0
    ret

# count_free_blocks: -> a0 = number of free blocks
# (Not counting the blocks freed by the change being made: free only once
# it's written, step 54.)
count_free_blocks:
    la      t0, fs_data_start
    ld      t0, 0(t0)           # t0 = block number
    la      t1, fs_block_count
    ld      t1, 0(t1)
    la      t2, fs_fat
    la      t5, fs_freed
    li      a0, 0
1:  bgeu    t0, t1, 2f
    slli    t3, t0, 1
    add     t3, t3, t2
    lhu     t3, 0(t3)
    bnez    t3, 3f
    srli    t3, t0, 3           # Entry 0: free... unless freed just now.
    add     t3, t3, t5
    lbu     t3, 0(t3)
    andi    t4, t0, 7
    srl     t3, t3, t4
    andi    t3, t3, 1
    bnez    t3, 3f
    addi    a0, a0, 1
3:  addi    t0, t0, 1
    j       1b
2:  ret

# alloc_block: find a free block and mark it as the end of a chain.
#   -> a0 = the block, or 0 if the disk is full
# Not one freed by the change being made (step 54): it may still be a
# file's, if the power goes out before the change is written. A new
# file's contents go to the disk directly: never over an old file's.
alloc_block:
    la      t0, fs_data_start
    ld      t0, 0(t0)
    la      t1, fs_block_count
    ld      t1, 0(t1)
    la      t2, fs_fat
    la      t5, fs_freed
1:  bgeu    t0, t1, 2f
    slli    t3, t0, 1
    add     t3, t3, t2
    lhu     t4, 0(t3)
    bnez    t4, 4f
    srli    t4, t0, 3           # Free: freed just now?
    add     t4, t4, t5
    lbu     t4, 0(t4)
    andi    t6, t0, 7
    srl     t4, t4, t6
    andi    t4, t4, 1
    beqz    t4, 3f
4:  addi    t0, t0, 1
    j       1b
3:  li      t4, FAT_END
    sh      t4, 0(t3)
    mv      a0, t0
    j       fat_dirty           # Its block of the FAT changed (step 55).
2:  li      a0, 0
    ret

# free_chain: mark every block of a chain free. a0 = its first block
# Unless a program runs from it (step 74: exe_keeps, proc.s): its pages
# are read from there as it runs. Then it's kept, until the program ends.
free_chain:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    call    exe_keeps
    bnez    a0, 2f
1:  mv      a0, s0
    call    is_data_block
    beqz    a0, 2f              # 0 or 0xFFFF: the end of the chain.
    mv      a0, s0
    call    fat_get
    mv      s1, a0              # s1 = the next block
    mv      a0, s0
    li      a1, 0
    call    fat_set             # This block is free now: once the change
    srli    t0, s0, 3           # is written (fs_freed, step 54).
    la      t1, fs_freed
    add     t0, t0, t1
    lbu     t1, 0(t0)
    andi    t2, s0, 7
    li      t3, 1
    sll     t3, t3, t2
    or      t1, t1, t3
    sb      t1, 0(t0)
    mv      s0, s1
    j       1b
2:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# clear_buffer: fill a block's buffer with zeros. a0 = its address
clear_buffer:
    li      t1, BLOCK_SIZE
    add     t1, a0, t1
1:  sd      zero, 0(a0)
    addi    a0, a0, 8
    bltu    a0, t1, 1b
    ret

# -----------------------------------------------------------------------------
# Folders, a block at a time
#
# Each function below goes through a folder's blocks, reading each one into
# fs_dirbuf. One that returns an entry returns its address IN fs_dirbuf,
# and the block it's in: to change the entry, change fs_dirbuf, then write
# it back to that block.
# -----------------------------------------------------------------------------

# folder_next: the block after this one in a folder, or 0 at the end.
#   a0 = the folder (its first block), a1 = the block
folder_next:
    la      t0, fs_dir_start
    ld      t0, 0(t0)
    bne     a0, t0, 1f
    addi    a0, a1, 1           # The root: blocks that follow each other.
    la      t1, fs_dir_blocks
    ld      t1, 0(t1)
    add     t0, t0, t1
    bltu    a0, t0, 2f
    li      a0, 0
2:  ret
1:  addi    sp, sp, -16         # Another folder: a chain, as for a file.
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      a0, a1
    call    fat_get
    mv      s0, a0
    call    is_data_block       # 0xFFFF (or a damaged FAT): the end.
    beqz    a0, 3f
    mv      a0, s0
3:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# find_in_folder: a0 = the folder, a1 = a name
#   -> a0 = its entry (in fs_dirbuf), or 0 if there's none; a1 = the block
find_in_folder:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0              # s0 = the folder
    mv      s1, a1              # s1 = the name
    mv      s2, a0              # s2 = the block
1:  mv      a0, s2
    la      a1, fs_dirbuf
    call    disk_read
    la      s3, fs_dirbuf       # s3 = the entry
2:  lbu     t0, E_NAME(s3)
    beqz    t0, 3f              # A free entry: skip.
    mv      a0, s3
    mv      a1, s1
    call    str_equal
    bnez    a0, 4f
3:  addi    s3, s3, ENTRY_SIZE
    la      t0, fs_dirbuf + BLOCK_SIZE
    bltu    s3, t0, 2b
    mv      a0, s0
    mv      a1, s2
    call    folder_next
    mv      s2, a0
    bnez    s2, 1b
    li      s3, 0               # No more blocks: not found.
4:  mv      a0, s3
    mv      a1, s2
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# find_free_entry: a0 = the folder
#   -> a0 = a free entry (in fs_dirbuf), a1 = the block. Or a0 = 0, and
#      a1 = FS_DIR_FULL (the root is full) or FS_DISK_FULL.
# If every entry is taken, a folder grows by a block: linked in the FAT
# (in memory), and empty in fs_dirbuf. The caller writes both.
find_free_entry:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s0, a0              # s0 = the folder
    mv      s2, a0              # s2 = the block
1:  mv      a0, s2
    la      a1, fs_dirbuf
    call    disk_read
    la      s3, fs_dirbuf
2:  lbu     t0, E_NAME(s3)
    beqz    t0, .Lfree_found
    addi    s3, s3, ENTRY_SIZE
    la      t0, fs_dirbuf + BLOCK_SIZE
    bltu    s3, t0, 2b
    mv      s4, s2              # s4 = the last block seen
    mv      a0, s0
    mv      a1, s2
    call    folder_next
    mv      s2, a0
    bnez    s2, 1b

    la      t0, fs_dir_start    # All taken. The root can't grow...
    ld      t0, 0(t0)
    li      a1, FS_DIR_FULL
    beq     s0, t0, .Lfree_none
    call    alloc_block         # ...another folder can.
    li      a1, FS_DISK_FULL
    beqz    a0, .Lfree_none
    mv      s2, a0
    mv      a0, s4              # The last block -> the new one.
    mv      a1, s2
    call    fat_set
    la      a0, fs_dirbuf
    call    clear_buffer
    la      s3, fs_dirbuf
.Lfree_found:
    mv      a0, s3
    mv      a1, s2
    j       .Lfree_return
.Lfree_none:
    li      a0, 0
.Lfree_return:
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# folder_is_empty: a0 = the folder -> a0 = 1 if all its entries are free
folder_is_empty:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a0
1:  mv      a0, s1
    la      a1, fs_dirbuf
    call    disk_read
    la      t0, fs_dirbuf
    la      t1, fs_dirbuf + BLOCK_SIZE
2:  lbu     t2, E_NAME(t0)
    li      a0, 0
    bnez    t2, 3f              # Something's there.
    addi    t0, t0, ENTRY_SIZE
    bltu    t0, t1, 2b
    mv      a0, s0
    mv      a1, s1
    call    folder_next
    mv      s1, a0
    bnez    s1, 1b
    li      a0, 1
3:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# Paths
# -----------------------------------------------------------------------------

# fs_normalize: turn a path into fs_path: "/a/b", from the root, without
# ".", ".." or doubled "/" (and "" for the root itself).
#   a0 = the path -> a0 = FS_OK, or FS_BAD_NAME: a name longer than 23
#   characters, or a path longer than 127.
fs_normalize:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0              # s0 = where we are in the path
    la      s1, fs_path         # s1 = the end of fs_path so far
    lbu     t0, 0(s0)
    li      t1, '/'
    beq     t0, t1, .Lnorm_next # "/...": from the root.
    call    proc_cwd            # Else from the current folder, which is
1:  lbu     t0, 0(a0)           # normalized already: copy it.
    beqz    t0, .Lnorm_next
    sb      t0, 0(s1)
    addi    a0, a0, 1
    addi    s1, s1, 1
    j       1b

.Lnorm_next:                    # The next name in the path:
    li      t1, '/'
1:  lbu     t0, 0(s0)           # skip the "/"s before it,
    bne     t0, t1, 2f
    addi    s0, s0, 1
    j       1b
2:  beqz    t0, .Lnorm_done     # (the end of the path)
    mv      s2, s0              # s2 = its start
3:  lbu     t0, 0(s0)           # and find its end.
    beqz    t0, 4f
    beq     t0, t1, 4f
    addi    s0, s0, 1
    j       3b
4:  sub     t2, s0, s2          # t2 = its length
    lbu     t3, 0(s2)
    li      t4, '.'
    li      t5, 1
    bne     t2, t5, 5f
    beq     t3, t4, .Lnorm_next # ".": stay here.
5:  li      t5, 2
    bne     t2, t5, 7f
    bne     t3, t4, 7f
    lbu     t3, 1(s2)
    bne     t3, t4, 7f
    la      t0, fs_path         # "..": remove the last "/name". (At the
6:  beq     s1, t0, .Lnorm_next # root, there's none: stay.)
    addi    s1, s1, -1
    lbu     t3, 0(s1)
    bne     t3, t1, 6b
    j       .Lnorm_next

7:  li      a0, FS_BAD_NAME     # A name: add "/name".
    li      t5, NAME_MAX
    bgtu    t2, t5, .Lnorm_return
    la      t0, fs_path
    sub     t5, s1, t0
    add     t5, t5, t2
    addi    t5, t5, 1           # The length with "/name".
    li      t6, PATH_MAX
    bgtu    t5, t6, .Lnorm_return
    sb      t1, 0(s1)
    addi    s1, s1, 1
8:  lbu     t0, 0(s2)
    sb      t0, 0(s1)
    addi    s2, s2, 1
    addi    s1, s1, 1
    bltu    s2, s0, 8b
    j       .Lnorm_next

.Lnorm_done:
    sb      zero, 0(s1)
    li      a0, FS_OK
.Lnorm_return:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# fs_walk: find what a normalized path names, from the root.
#   a0 = the path ("/a/b", or "" for the root)
#   -> a0 = FS_OK, FS_NOT_FOUND or FS_NOT_FOLDER;
#      a1 = the entry (in fs_dirbuf; for the root, fs_root_entry, made up:
#      a folder, at the root's first block); a2 = its block (0: the root)
fs_walk:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0              # s0 = where we are in the path
    la      t0, fs_dir_start
    ld      s1, 0(t0)           # s1 = the folder: the root, to start with
    la      a1, fs_root_entry
    li      a2, 0
    la      t0, fs_up           # The folder it's in: the root, so far:
    li      t1, T_FOLDER | T_NO_WRITE   # root's, closed to others (207).
    sh      t1, 0(t0)
    li      a0, FS_OK
    lbu     t0, 0(s0)
    beqz    t0, .Lwalk_return   # "": the root itself.

.Lwalk_name:                    # s0 is on a "/": copy the name after it
    addi    s0, s0, 1           # into fs_name.
    la      t1, fs_name
    li      t2, '/'
1:  lbu     t0, 0(s0)
    beqz    t0, 2f
    beq     t0, t2, 2f
    sb      t0, 0(t1)
    addi    s0, s0, 1
    addi    t1, t1, 1
    j       1b
2:  sb      zero, 0(t1)
    mv      a0, s1
    la      a1, fs_name
    call    find_in_folder
    mv      a2, a1
    mv      a1, a0
    li      a0, FS_NOT_FOUND
    beqz    a1, .Lwalk_return
    li      a0, FS_OK
    lbu     t0, 0(s0)
    beqz    t0, .Lwalk_return   # The last name: found.
    lbu     t0, E_TYPE(a1)      # Else it must be a folder, to go in.
    andi    t0, t0, T_KIND
    li      t1, T_FOLDER
    li      a0, FS_NOT_FOLDER
    bne     t0, t1, .Lwalk_return
    call    keep_up             # (Who may change what it holds.)
    lhu     s1, E_FIRST(a1)
    j       .Lwalk_name

.Lwalk_return:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# fs_lookup: find what a path names, through the links on the way
# (links.hob's fs_follow), its last name too.
#   a0 = the path -> as fs_walk (or FS_BAD_NAME, FS_TOO_MANY_LINKS)
# fs_lookup_link: the same, but a link at the end is found itself, not
# where it points: to delete it, rename it, read it (step 189).
fs_lookup_link:
    li      a1, 0
    j       1f
fs_lookup:
    li      a1, 1
1:  addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      a1, 0(sp)
    call    fs_normalize
    bnez    a0, 2f
    la      a0, fs_path
    ld      a1, 0(sp)
    call    fs_follow
    bnez    a0, 2f
    la      a0, fs_path
    call    fs_walk
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# fs_parent: find the folder a path's last name goes in, to create it.
#   a0 = the path, a1 = 1 to follow a link at its end (writing a file
#   through a link writes where it points), 0 not to (step 189)
#   -> a0 = FS_OK (or an error), a1 = the folder.
#   The last name is copied into fs_last.
fs_parent:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      a1, 0(sp)
    call    fs_normalize
    bnez    a0, .Lparent_return
    la      a0, fs_path         # The links on the way (links.hob).
    ld      a1, 0(sp)
    call    fs_follow
    bnez    a0, .Lparent_return
    la      t0, fs_path
    lbu     t1, 0(t0)
    li      a0, FS_BAD_NAME     # The root: it has no name to create.
    beqz    t1, .Lparent_return
    li      t2, '/'             # t3 = the last "/".
1:  lbu     t1, 0(t0)
    beqz    t1, 2f
    bne     t1, t2, 3f
    mv      t3, t0
3:  addi    t0, t0, 1
    j       1b
2:  addi    t0, t3, 1           # Copy the name after it,
    la      t1, fs_last
4:  lbu     t2, 0(t0)
    sb      t2, 0(t1)
    addi    t0, t0, 1
    addi    t1, t1, 1
    bnez    t2, 4b
    sb      zero, 0(t3)         # and cut it off: the folder's path is left.
    la      a0, fs_path
    call    fs_walk
    bnez    a0, .Lparent_return
    lbu     t0, E_TYPE(a1)
    andi    t0, t0, T_KIND
    li      t1, T_FOLDER
    li      a0, FS_NOT_FOLDER
    bne     t0, t1, .Lparent_return
    call    keep_up
    lhu     a1, E_FIRST(a1)
    li      a0, FS_OK
.Lparent_return:
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# keep_up: a1 = a folder's entry: the one the next name is in. Its type
# and owner, in fs_up, for fs_may_up (step 207). Uses t0 and t1 only.
keep_up:
    la      t0, fs_up
    lbu     t1, E_TYPE(a1)
    sb      t1, 0(t0)
    lbu     t1, E_OWNER(a1)
    sb      t1, 1(t0)
    ret

# fs_may: may the caller do it (step 207)? Root may do anything; a file's
# owner too; others, unless the file says no.
#   a0 = the entry's type byte, a1 = its owner, a2 = T_NO_READ (to read
#   it) or T_NO_WRITE (to change it) -> a0 = FS_OK or FS_NOT_ALLOWED.
#   Uses t0 to t2 too, and nothing else.
fs_may:
    and     t1, a0, a2
    li      a0, FS_OK
    beqz    t1, 1f              # Open to all.
    mv      t2, ra
    call    proc_user           # (t0 and a0 only)
    mv      ra, t2
    beqz    a0, 1f              # Root (0: FS_OK too).
    sub     a0, a0, a1
    beqz    a0, 1f              # Its owner.
    li      a0, FS_NOT_ALLOWED
1:  ret

# fs_may_entry: the same, for a0 = an entry.
fs_may_entry:
    lbu     a1, E_OWNER(a0)
    lbu     a0, E_TYPE(a0)
    j       fs_may

# fs_may_up: the same, for the folder of the name fs_walk or fs_parent
# found last: to make a name there, or take one away.
fs_may_up:
    la      t0, fs_up
    lbu     a1, 1(t0)
    lbu     a0, 0(t0)
    j       fs_may

# delete_entry: delete what an entry describes, and the entry.
#   a0 = the entry (in fs_dirbuf), a1 = its block
delete_entry:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1
    lhu     a0, E_FIRST(s0)     # Free its blocks (only in the FAT: fs_dirbuf
    call    free_chain          # doesn't change).
    sd      zero, 0(s0)         # Clear the entry: its name now
    sd      zero, 8(s0)         # starts with 0, so it's free.
    sd      zero, 16(s0)            # (All 64 bytes, since step 137.)
    sd      zero, 24(s0)
    sd      zero, 32(s0)
    sd      zero, 40(s0)
    sd      zero, 48(s0)
    sd      zero, 56(s0)
    mv      a0, s1
    la      a1, fs_dirbuf
    call    fs_meta_write
    call    fs_flush
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# fill_entry: write a new entry, in fs_dirbuf, and fs_dirbuf to the disk.
#   a0 = the entry, a1 = its block, a2 = first block, a3 = type, a4 = size,
#   a5 = when it was changed, or 0 for now (step 138), a6 = whose it is
#   (step 206). The name is fs_last.
fill_entry:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    bnez    a5, 2f
    call    fs_now
    mv      a5, t0
2:
    sd      zero, 0(a0)         # Start from zeros...
    sd      zero, 8(a0)
    sd      zero, 16(a0)
    sd      zero, 24(a0)
    sd      zero, 32(a0)
    sd      zero, 40(a0)
    sd      zero, 48(a0)
    sd      zero, 56(a0)
    sh      a2, E_FIRST(a0)
    sb      a3, E_TYPE(a0)
    sb      a6, E_OWNER(a0)
    sw      a4, E_SIZE(a0)
    sd      a5, E_TIME(a0)
    la      t0, fs_last         # ...and copy the name (fs_normalize
    mv      t1, a0              # checked it fits).
1:  lbu     t2, 0(t0)
    sb      t2, 0(t1)
    addi    t0, t0, 1
    addi    t1, t1, 1
    bnez    t2, 1b
    mv      a0, a1
    la      a1, fs_dirbuf
    call    fs_meta_write
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# fs_chown: give a file, or a folder, to another user (step 206).
#   a0 = the path (through a link at its end), a1 = the user's number
#   -> a0 = FS_OK or an error code. syscall.s checks we're root.
locked_chown:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a1
    mv      a7, a0              # (check_ready keeps it)
    call    check_ready
    bnez    a0, 1f
    mv      a0, a7
    call    fs_lookup
    bnez    a0, 1f
    li      a0, FS_BAD_NAME     # Not the root: root's.
    beqz    a2, 1f
    sb      s0, E_OWNER(a1)
    mv      a0, a2
    la      a1, fs_dirbuf
    call    fs_meta_write
    call    fs_flush
    li      a0, FS_OK
1:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# fs_chmod: what others may do with a file, or a folder (step 207). Only
# its owner, or root, says.
#   a0 = the path (through a link at its end), a1 = what they may not do
#   from now on, a2 = what they may: 1 to read, 2 to change, each
#   -> a0 = FS_OK or an error code
locked_chmod:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    slli    s0, a1, 4           # s0 = bits to set, s1 = to clear: as in
    slli    s1, a2, 4           # E_TYPE (T_NO_READ, T_NO_WRITE)
    andi    s0, s0, T_NO_READ | T_NO_WRITE
    andi    s1, s1, T_NO_READ | T_NO_WRITE
    mv      a7, a0
    call    check_ready
    bnez    a0, 1f
    mv      a0, a7
    call    fs_lookup
    bnez    a0, 1f
    li      a0, FS_BAD_NAME     # Not the root: open to all.
    beqz    a2, 1f
    mv      a3, a1
    mv      a4, a2
    lbu     a1, E_OWNER(a1)     # Its owner's (or root's) to say.
    call    proc_user
    beqz    a0, 2f
    li      t0, FS_NOT_ALLOWED
    bne     a0, a1, 3f
2:  lbu     t0, E_TYPE(a3)
    or      t0, t0, s0
    not     t1, s1
    and     t0, t0, t1
    sb      t0, E_TYPE(a3)
    mv      a0, a4
    la      a1, fs_dirbuf
    call    fs_meta_write
    call    fs_flush
    li      a0, FS_OK
    j       1f
3:  mv      a0, t0
1:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# fs_now: t0 = the time, in seconds since 1970 (UTC), from the clock, as
# the clock system call reads it. Uses t0 to t2 only: the a registers stay.
fs_now:
    li      t0, RTC_BASE
    lwu     t1, 0(t0)           # TIME_LOW first: TIME_HIGH is then of the
    lwu     t2, 4(t0)           # same moment.
    slli    t2, t2, 32
    or      t1, t1, t2
    li      t0, 1000000000
    divu    t0, t1, t0
    ret

# check_ready: a0 = FS_OK if there's a file system, else FS_NO_FS
check_ready:
    la      t0, fs_ready
    ld      t0, 0(t0)
    li      a0, FS_OK
    bnez    t0, 1f
    li      a0, FS_NO_FS
1:  ret

# -----------------------------------------------------------------------------
# fs_list: print what a folder holds, then the free space. (Given a file,
# print just its line.)
#   a0 = the path
# -----------------------------------------------------------------------------
locked_list:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s0, a0
    call    check_ready
    bnez    a0, .Llist_error
    mv      a0, s0
    call    fs_lookup
    bnez    a0, .Llist_error
    lbu     t0, E_TYPE(a1)
    andi    t0, t0, T_KIND
    li      t1, T_FOLDER
    beq     t0, t1, 1f
    mv      a0, a1              # A file.
    call    print_entry
    j       .Llist_done

1:  lhu     s0, E_FIRST(a1)     # s0 = the folder
    mv      s1, s0              # s1 = the block
    li      s3, 0               # s3 = files
    li      s4, 0               # s4 = folders
.Llist_block:
    mv      a0, s1
    la      a1, fs_dirbuf
    call    disk_read
    la      s2, fs_dirbuf       # s2 = the entry
.Llist_entry:
    lbu     t0, E_NAME(s2)
    beqz    t0, .Llist_next
    lbu     t0, E_TYPE(s2)
    andi    t0, t0, T_KIND
    beqz    t0, 2f
    addi    s4, s4, 1
    j       3f
2:  addi    s3, s3, 1
3:  mv      a0, s2
    call    print_entry
.Llist_next:
    addi    s2, s2, ENTRY_SIZE
    la      t0, fs_dirbuf + BLOCK_SIZE
    bltu    s2, t0, .Llist_entry
    mv      a0, s0
    mv      a1, s1
    call    folder_next
    mv      s1, a0
    bnez    s1, .Llist_block

    mv      a0, s3              # "12 files, 2 folders, 1180 KiB free"
    call    print_dec
    la      a0, msg_files
    call    uart_puts
    mv      a0, s4
    call    print_dec
    la      a0, msg_folders
    call    uart_puts
    call    count_free_blocks
    srli    a0, a0, 1
    call    print_dec
    la      a0, msg_kib_free
    call    uart_puts
    j       .Llist_done

.Llist_error:
    call    fs_print_error
.Llist_done:
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# print_entry: one line of ls. a0 = the entry
#   "  hello.txt               67 bytes   (first block 67)"
#   "  work/                   folder     (first block 812)"
print_entry:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    la      a0, msg_indent
    call    uart_puts
    mv      a0, s0
    call    uart_puts           # The name,
    mv      a0, s0
    call    str_len
    li      s1, LIST_COLUMN     # (s1 = the spaces to the next column)
    sub     s1, s1, a0
    lbu     t0, E_TYPE(s0)
    andi    t0, t0, T_KIND
    li      t1, T_FOLDER
    bne     t0, t1, 1f
    li      a0, '/'             # with a "/" if it's a folder,
    call    uart_putc
    addi    s1, s1, -1
1:  li      a0, ' '             # padded to a column...
    call    uart_putc
    addi    s1, s1, -1
    bgtz    s1, 1b
    lbu     t0, E_TYPE(s0)
    andi    t0, t0, T_KIND
    li      t1, T_FOLDER
    bne     t0, t1, 2f
    la      a0, msg_folder      # ...then "folder",
    call    uart_puts
    j       3f
2:  lwu     a0, E_SIZE(s0)      # or the size...
    call    print_dec
    la      a0, msg_bytes
    call    uart_puts
3:  la      a0, msg_first       # ...and where it starts on the disk.
    call    uart_puts
    lhu     a0, E_FIRST(s0)
    call    print_dec
    la      a0, msg_close
    call    uart_puts
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# fs_entries: what a folder holds, for a program (system call 23, step 44).
# fs_list prints; this copies, and the program prints it as it likes.
#   a0 = the path, a1 = where to copy the entries, a2 = how many fit there
#   returns a0 = how many the folder holds (only the first a2 are copied:
#           with more, the program can ask again with more room), or
#           -error (-FS_NOT_FOLDER for a file: it's in its folder's list).
#
# A copied entry is LIST_SIZE bytes, std.hob's Entry: the name (48 bytes,
# zeros after it), the size (64 bits), 1 if it's a folder (a byte), 1 if
# it's a link (a byte, step 189: its size is its path's), then zeros to 64
# bits, when it was changed (64 bits, seconds since 1970; 0: not known). Not
# the disk's own format: Hob has no 16- or 32-bit numbers, and where a
# file starts on the disk is none of a program's business.
# -----------------------------------------------------------------------------
.equ LIST_SIZE,         72

locked_entries:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    sd      s5, 8(sp)
    mv      s0, a1              # s0 = where the next one goes
    mv      s1, a2              # s1 = room left (entries)
    mv      s2, a0
    call    check_ready
    bnez    a0, .Lentries_error
    mv      a0, s2
    call    fs_lookup
    bnez    a0, .Lentries_error
    li      s2, 0               # s2 = entries seen
    lbu     t0, E_TYPE(a1)
    andi    t0, t0, T_KIND
    li      t1, T_FOLDER
    li      a0, FS_NOT_FOLDER
    bne     t0, t1, .Lentries_error
    mv      s3, a1
    mv      a0, a1              # Ours to read (step 207)?
    li      a2, T_NO_READ
    call    fs_may_entry
    bnez    a0, .Lentries_error
    mv      a1, s3
    lhu     s3, E_FIRST(a1)     # s3 = the folder
    mv      s4, s3              # s4 = the block
.Lentries_block:
    mv      a0, s4
    la      a1, fs_dirbuf
    call    disk_read
    la      s5, fs_dirbuf       # s5 = the entry
.Lentries_entry:
    lbu     t0, E_NAME(s5)
    beqz    t0, 2f              # (A free one.)
    mv      a0, s5
    call    entries_put
2:  addi    s5, s5, ENTRY_SIZE
    la      t0, fs_dirbuf + BLOCK_SIZE
    bltu    s5, t0, .Lentries_entry
    mv      a0, s3
    mv      a1, s4
    call    folder_next
    mv      s4, a0
    bnez    s4, .Lentries_block
    mv      a0, s2
    j       3f
.Lentries_error:
    neg     a0, a0
3:  ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    ld      s5, 8(sp)
    addi    sp, sp, 64
    ret

# entries_put: count one more entry, and copy it if there's room.
#   a0 = the entry, on the disk's format. Uses fs_entries's s0, s1, s2.
entries_put:
    addi    s2, s2, 1
    beqz    s1, 2f              # No room: only counted.
    li      t0, 0               # The name: 48 bytes.
1:  add     t1, a0, t0
    lbu     t2, 0(t1)
    add     t1, s0, t0
    sb      t2, 0(t1)
    addi    t0, t0, 1
    li      t1, NAME_MAX + 1
    bltu    t0, t1, 1b
    lwu     t0, E_SIZE(a0)      # The size,
    sd      t0, 48(s0)          # (after the 48 bytes of the name)
    sd      zero, 56(s0)        # and folder or not, link or not,
    lbu     t0, E_TYPE(a0)
    andi    t0, t0, T_KIND
    xori    t1, t0, T_FOLDER
    seqz    t1, t1
    sb      t1, 56(s0)
    xori    t1, t0, T_LINK
    seqz    t1, t1
    sb      t1, 57(s0)
    lbu     t0, E_OWNER(a0)     # whose it is (step 206),
    sb      t0, 58(s0)
    lbu     t0, E_TYPE(a0)      # what others may not do (step 207),
    srli    t0, t0, 4
    sb      t0, 59(s0)
    ld      t0, E_TIME(a0)      # and when it was changed (step 138).
    sd      t0, 64(s0)
    addi    s0, s0, LIST_SIZE
    addi    s1, s1, -1
2:  ret

# -----------------------------------------------------------------------------
# fs_read: copy a file's contents into memory.
#   a0 = the path, a1 = destination, a2 = maximum number of bytes to copy
#   returns a0 = the file's FULL size (even if only "maximum" bytes were
#   copied), or a negative error code: -FS_NOT_FOUND, -FS_IS_FOLDER...
#
# Returning the full size lets a caller ask "how big is it?" with a maximum
# of 0, make room, then call again.
# -----------------------------------------------------------------------------
locked_read:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s0, a0
    mv      s2, a1              # s2 = where to copy next
    mv      s3, a2              # s3 = bytes still to copy

    call    check_ready
    bnez    a0, 1f
    mv      a0, s0
    call    fs_lookup
    bnez    a0, 1f
    lbu     t0, E_TYPE(a1)
    andi    t0, t0, T_KIND
    li      a0, FS_IS_FOLDER
    bnez    t0, 1f
    mv      s1, a1
    mv      a0, a1              # Ours to read (step 207)?
    li      a2, T_NO_READ
    call    fs_may_entry
    bnez    a0, 1f
    mv      a1, s1
    lhu     s0, E_FIRST(a1)     # s0 = current block
    lwu     s4, E_SIZE(a1)      # s4 = the size, our return value
    bleu    s3, s4, .Lread_block
    mv      s3, s4              # Never copy more than the file holds.
    j       .Lread_block
1:  neg     s4, a0              # An error: return it, negative.
    j       .Lread_return

.Lread_block:
    beqz    s3, .Lread_return
    mv      a0, s0
    call    is_data_block       # Damaged chain: stop, return what we have.
    beqz    a0, .Lread_return
    mv      a0, s0
    la      a1, fs_buf          # The disk writes into fs_buf, then we copy.
    call    disk_read
    li      t2, BLOCK_SIZE      # t2 = bytes from this block: 512 or fewer.
    bleu    t2, s3, 1f
    mv      t2, s3
1:  sub     s3, s3, t2
    la      t0, fs_buf
2:  lbu     t1, 0(t0)
    sb      t1, 0(s2)
    addi    t0, t0, 1
    addi    s2, s2, 1
    addi    t2, t2, -1
    bnez    t2, 2b
    mv      a0, s0              # Follow the chain.
    call    fat_get
    mv      s0, a0
    j       .Lread_block

.Lread_return:
    mv      a0, s4
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# fs_open_entry: find a file to open, and where its entry is (step 35).
#   a0 = the path, a1 = 1 to create it first (empty, replacing a file of the
#   same name), a2 = 48 bytes where its name is copied
#   returns a0 = FS_OK or an error code; a1 = its first block, a2 = its
#   size, a3 = the block that holds its entry, a4 = where in that block
#
# file.hob reads the file's blocks itself, and writes them. It tells the
# entry the new first block and size with fs_update_entry, which checks
# that the name there is still the same (the file may have been deleted
# while it was open: then the entry may be someone else's).
# -----------------------------------------------------------------------------
locked_open_entry:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0              # s0 = path
    mv      s1, a2              # s1 = where the name goes
    sd      a1, 0(sp)           # (to write: fs_write says if we may)
    beqz    a1, 1f
    li      a1, 0               # Create it: an empty file.
    li      a2, 0
    call    fs_write
    bnez    a0, 3f
1:  mv      a0, s0
    call    fs_lookup
    bnez    a0, 3f
    li      a0, FS_IS_FOLDER
    beqz    a2, 3f              # (The root.)
    lbu     t0, E_TYPE(a1)
    andi    t0, t0, T_KIND
    bnez    t0, 3f
    ld      t0, 0(sp)
    bnez    t0, 4f
    mv      a3, a1              # To read: ours to read (step 207)?
    mv      a4, a2
    mv      a0, a1
    li      a2, T_NO_READ
    call    fs_may_entry
    bnez    a0, 3f
    mv      a1, a3
    mv      a2, a4
4:
    li      t0, 0               # Its name, 48 bytes.
2:  add     t1, a1, t0
    lbu     t2, E_NAME(t1)
    add     t1, s1, t0
    sb      t2, 0(t1)
    addi    t0, t0, 1
    li      t1, NAME_MAX + 1
    blt     t0, t1, 2b
    mv      a3, a2              # The entry's block,
    la      t0, fs_dirbuf
    sub     a4, a1, t0          # its place in the block,
    lwu     a2, E_SIZE(a1)      # the size,
    lhu     a1, E_FIRST(a1)     # the first block.
    li      a0, FS_OK
3:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# fs_update_entry: give a file's entry a new first block and size, and
# write the FAT (step 35).
#   a0 = the entry's block, a1 = its place, a2 = the name it must still
#   have (24 bytes), a3 = first block, a4 = size
#   returns a0 = FS_OK, or FS_NOT_FOUND if the entry isn't that file's any
#   more
# -----------------------------------------------------------------------------
locked_update_entry:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    mv      s4, a4
    la      a1, fs_dirbuf
    call    disk_read
    la      t0, fs_dirbuf
    add     t0, t0, s1          # t0 = the entry
    li      a0, FS_NOT_FOUND
    lbu     t1, E_TYPE(t0)
    andi    t1, t1, T_KIND
    bnez    t1, 3f
    li      t1, 0               # The same name?
1:  add     t2, t0, t1
    lbu     t3, E_NAME(t2)
    add     t2, s2, t1
    lbu     t4, 0(t2)
    bne     t3, t4, 3f
    beqz    t3, 2f
    addi    t1, t1, 1
    li      t2, NAME_MAX + 1
    blt     t1, t2, 1b
    j       3f
2:  sh      s3, E_FIRST(t0)
    sw      s4, E_SIZE(t0)
    mv      t3, t0
    call    fs_now              # Changed now (step 138). (t3 stays.)
    sd      t0, E_TIME(t3)
    mv      a0, s0
    la      a1, fs_dirbuf
    call    fs_meta_write
    call    fs_flush
    li      a0, FS_OK
3:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# fs_delete: delete a file, or an empty folder.
#   a0 = the path
#   returns a0 = FS_OK or an error code
# -----------------------------------------------------------------------------
locked_delete:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    call    check_ready
    bnez    a0, .Ldel_return
    mv      a0, s0
    call    fs_lookup_link      # (A link: itself, not where it points.)
    bnez    a0, .Ldel_return
    li      a0, FS_BAD_NAME     # Not the root!
    beqz    a2, .Ldel_return
    mv      a3, a1              # The folder it's in must let us (207).
    mv      a4, a2
    li      a2, T_NO_WRITE
    call    fs_may_up
    bnez    a0, .Ldel_return
    mv      a1, a3
    mv      a2, a4
    mv      s0, a2              # s0 = the entry's block
    la      t0, fs_dirbuf
    sub     s1, a1, t0          # s1 = where it is in the block
    lbu     t0, E_TYPE(a1)
    andi    t0, t0, T_KIND
    li      t1, T_FOLDER
    bne     t0, t1, 1f          # (A file, or a link.)
    lhu     a0, E_FIRST(a1)     # A folder: only if it's empty. (That reads
    call    folder_is_empty     # its blocks into fs_dirbuf: read the
    mv      t0, a0              # entry's block again after.)
    li      a0, FS_NOT_EMPTY
    beqz    t0, .Ldel_return
    mv      a0, s0
    la      a1, fs_dirbuf
    call    disk_read
1:  la      a0, fs_dirbuf
    add     a0, a0, s1
    mv      a1, s0
    call    delete_entry
    li      a0, FS_OK
.Ldel_return:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# fs_rename: give a file or a folder another name, or move it to another
# folder (step 110). Only its ENTRY moves: a new one, with the new name, in
# the new folder, says the same first block, type and size; the old one is
# cleared. Its blocks stay where they are, even a folder's, with all it
# holds: folders don't know their parent (".." is text, see fs_normalize).
#   a0 = the path, a1 = the new path
#   returns a0 = FS_OK or an error code:
#     FS_EXISTS     the new name is taken (by something else)
#     FS_BAD_NAME   the root, or a folder moved into itself ("mv a a/b"
#                   would make a loop that nothing reaches any more)
#
# The two entry changes go through the journal, in one change: the file is
# never in both places, nor in neither, even when the power goes out.
# -----------------------------------------------------------------------------
locked_rename:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    sd      s5, 8(sp)
    mv      s0, a0
    mv      s1, a1              # s1 = the new path
    call    check_ready
    bnez    a0, .Lren_return
    mv      a0, s0
    call    fs_lookup_link      # (A link moves, not where it points.)
    bnez    a0, .Lren_return
    li      a0, FS_BAD_NAME     # Not the root!
    beqz    a2, .Lren_return
    mv      a3, a1              # The folder it leaves must let us (207),
    mv      a4, a2
    li      a2, T_NO_WRITE
    call    fs_may_up
    bnez    a0, .Lren_return
    mv      a1, a3
    mv      a2, a4
    mv      s2, a2              # s2 = the old entry's block
    la      t0, fs_dirbuf
    sub     s3, a1, t0          # s3 = where it is in the block
    lhu     s4, E_FIRST(a1)     # s4 = its first block
    lbu     s5, E_TYPE(a1)      # s5 = its type
    lwu     t0, E_SIZE(a1)
    sd      t0, 0(sp)           # (and its size,
    ld      t0, E_TIME(a1)      # and when it was changed: a move doesn't
    la      t1, fs_moved_time   # change it)
    sd      t0, 0(t1)
    lbu     t0, E_OWNER(a1)     # and whose it is (step 206)
    sd      t0, 8(t1)
    la      t0, fs_path         # Keep its normalized path: fs_parent
    la      t1, fs_old          # makes another one.
1:  lbu     t2, 0(t0)
    sb      t2, 0(t1)
    addi    t0, t0, 1
    addi    t1, t1, 1
    bnez    t2, 1b

    mv      a0, s1
    li      a1, 0               # (A link there isn't followed.)
    call    fs_parent           # The new folder, and the new name in fs_last.
    bnez    a0, .Lren_return
    mv      s1, a1              # s1 = the new folder
    li      a2, T_NO_WRITE      # and the one it goes in too.
    call    fs_may_up
    bnez    a0, .Lren_return

    la      t0, fs_old          # Not into itself: the new folder's path,
    la      t1, fs_path         # left in fs_path, mustn't be the old path
2:  lbu     t2, 0(t0)           # or start with it and a "/".
    beqz    t2, 3f
    lbu     t3, 0(t1)
    bne     t2, t3, 4f
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       2b
3:  lbu     t3, 0(t1)           # The old path is where the new one starts:
    li      a0, FS_BAD_NAME
    beqz    t3, .Lren_return    # "/a" -> "/a/b",
    li      t4, '/'
    beq     t3, t4, .Lren_return    # "/a" -> "/a/x/b". ("/ab/c" is fine.)

4:  mv      a0, s1              # The new name taken?
    la      a1, fs_last
    call    find_in_folder
    beqz    a0, 5f
    la      t0, fs_dirbuf       # By itself ("mv a ./a"): nothing to do.
    sub     t0, a0, t0
    mv      t1, a0
    li      a0, FS_EXISTS
    bne     a1, s2, .Lren_return
    bne     t0, s3, .Lren_return
    li      a0, FS_OK
    j       .Lren_return

5:  call    count_free_blocks   # One, in case the new folder grows.
    mv      t0, a0
    li      a0, FS_DISK_FULL
    beqz    t0, .Lren_return
    mv      a0, s1
    call    find_free_entry
    bnez    a0, 6f
    mv      a0, a1              # (The error.)
    j       .Lren_return
6:  mv      a2, s4              # The new entry (a0, a1: where).
    mv      a3, s5
    ld      a4, 0(sp)
    la      a5, fs_moved_time
    ld      a6, 8(a5)           # (Its owner.)
    ld      a5, 0(a5)           # (0, from an older disk: now.)
    call    fill_entry
    mv      a0, s2              # Then the old one, cleared: its block read
    la      a1, fs_dirbuf       # again (it may be the same block: the
    call    disk_read           # journal has it, with the new entry).
    la      t0, fs_dirbuf
    add     t0, t0, s3
    sd      zero, 0(t0)
    sd      zero, 8(t0)
    sd      zero, 16(t0)
    sd      zero, 24(t0)
    sd      zero, 32(t0)
    sd      zero, 40(t0)
    sd      zero, 48(t0)
    sd      zero, 56(t0)
    mv      a0, s2
    la      a1, fs_dirbuf
    call    fs_meta_write
    call    fs_flush            # (The FAT, if the new folder grew.)
    li      a0, FS_OK
.Lren_return:
    ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    ld      s5, 8(sp)
    addi    sp, sp, 64
    ret

# -----------------------------------------------------------------------------
# fs_write: create a file (replacing any file of the same name).
#   a0 = the path, a1 = address of the data, a2 = size in bytes
#   returns a0 = FS_OK or an error code
#
# The order of the writes matters: first the contents, then the entry and
# the FAT. Stopped before the entry, the disk is still consistent: the new
# blocks aren't marked as used. But stopped between the entry and the FAT
# (32 blocks), the entry points to blocks the FAT says are free, which the
# next file to be written gets too. Step 53 pulls the plug there ("powercut",
# "check": docs/53-pulling-the-plug.md).
# -----------------------------------------------------------------------------
locked_write:
    addi    sp, sp, -80
    sd      ra, 72(sp)
    sd      s0, 64(sp)
    sd      s1, 56(sp)
    sd      s2, 48(sp)
    sd      s3, 40(sp)
    sd      s4, 32(sp)
    sd      s5, 24(sp)
    sd      s6, 16(sp)

    mv      s0, a0              # s0 = the path, then the folder
    mv      s1, a1              # s1 = data still to write
    mv      s2, a2              # s2 = bytes still to write
    sd      a2, 8(sp)           # (and the size, for the entry)
    call    proc_user           # A new file is its writer's (step 206).
    la      t0, fs_write_owner
    sd      a0, 0(t0)
    sd      zero, 8(t0)         # (fs_write_mode: open to all, step 207)
    call    check_ready
    bnez    a0, .Lwrite_return
    mv      a0, s0
    la      t0, fs_write_type   # Through a link at the end, unless this
    lbu     t0, 0(t0)           # makes one (step 189).
    seqz    a1, t0
    call    fs_parent           # The folder, and the name in fs_last.
    bnez    a0, .Lwrite_return
    mv      s0, a1

    mv      a0, s0              # Replace a file of that name, if any.
    la      a1, fs_last
    call    find_in_folder
    beqz    a0, 9f
    lbu     t0, E_TYPE(a0)
    andi    t0, t0, T_KIND
    li      t2, T_FOLDER
    li      t1, FS_IS_FOLDER    # (Not a folder!)
    beq     t0, t2, .Lwrite_error
    mv      a3, a0              # Ours to change (step 207)?
    mv      a4, a1
    li      a2, T_NO_WRITE
    call    fs_may_entry
    mv      t1, a0
    bnez    a0, .Lwrite_error
    mv      a0, a3
    mv      a1, a4
    lbu     t0, E_OWNER(a0)     # Written again: still its owner's,
    la      t2, fs_write_owner
    sd      t0, 0(t2)
    lbu     t0, E_TYPE(a0)      # and others may what they could.
    andi    t0, t0, T_NO_READ | T_NO_WRITE
    sd      t0, 8(t2)
    call    delete_entry        # (a0, a1: the entry and its block)
    j       1f
9:  li      a2, T_NO_WRITE      # A new name: the folder must let us
    call    fs_may_up           # (step 207).
    mv      t1, a0
    bnez    a0, .Lwrite_error

1:  call    count_free_blocks   # Enough room? Blocks needed: (size + 511)
    li      t0, BLOCK_SIZE - 1  # / 512, and one more in case the folder
    add     t0, s2, t0          # has to grow.
    srli    t0, t0, 9
    addi    t0, t0, 1
    li      t1, FS_DISK_FULL
    bgtu    t0, a0, .Lwrite_error

    mv      a0, s0
    call    find_free_entry
    beqz    a0, 2f
    mv      s3, a0              # s3 = the new entry, in fs_dirbuf
    mv      s6, a1              # s6 = its block
    j       3f
2:  mv      t1, a1              # (The error.)
    j       .Lwrite_error

3:  li      s4, 0               # s4 = previous block of the chain
    li      s5, 0               # s5 = first block (0 for an empty file)
.Lwrite_block:
    beqz    s2, .Lwrite_entry
    call    alloc_block
    mv      s0, a0              # s0 = this block (the folder isn't needed
    beqz    s4, 4f              # any more)
    mv      a0, s4              # Link it after the previous one...
    mv      a1, s0
    call    fat_set
    j       5f
4:  mv      s5, s0              # ...or it's the first.

5:  la      a0, fs_buf          # Clear the buffer, so the end of the last
    call    clear_buffer        # block holds zeros rather than leftovers.
    li      t2, BLOCK_SIZE      # t2 = bytes for this block: 512 or fewer.
    bleu    t2, s2, 6f
    mv      t2, s2
6:  sub     s2, s2, t2
    la      t0, fs_buf
7:  lbu     t1, 0(s1)           # Copy them into the buffer.
    sb      t1, 0(t0)
    addi    s1, s1, 1
    addi    t0, t0, 1
    addi    t2, t2, -1
    bnez    t2, 7b

    mv      a0, s0
    la      a1, fs_buf
    call    disk_write
    mv      s4, s0
    j       .Lwrite_block

.Lwrite_entry:
    mv      a0, s3
    mv      a1, s6
    mv      a2, s5
    la      t0, fs_write_type   # T_FILE, or T_LINK for fs_symlink.
    lbu     a3, 0(t0)
    la      t0, fs_write_mode
    ld      t0, 0(t0)
    or      a3, a3, t0
    ld      a4, 8(sp)           # The size.
    li      a5, 0               # Changed now.
    la      a6, fs_write_owner
    ld      a6, 0(a6)
    call    fill_entry
    call    fs_flush
    li      a0, FS_OK
    j       .Lwrite_return

.Lwrite_error:
    mv      a0, t1
.Lwrite_return:
    ld      ra, 72(sp)
    ld      s0, 64(sp)
    ld      s1, 56(sp)
    ld      s2, 48(sp)
    ld      s3, 40(sp)
    ld      s4, 32(sp)
    ld      s5, 24(sp)
    ld      s6, 16(sp)
    addi    sp, sp, 80
    ret

# -----------------------------------------------------------------------------
# fs_symlink: make a link (step 189): an entry of type T_LINK whose
# contents are a path, where it points. fs_write does it, told so by
# fs_write_type: it then doesn't follow a link at the path's end, and
# writes T_LINK in the entry.
#   a0 = where it points (0-terminated, 1 to 127 characters), a1 = the
#   path of the link -> a0 = FS_OK or an error code: FS_EXISTS if the
#   path is taken, by a file, a folder or a link (nothing is replaced).
# -----------------------------------------------------------------------------
locked_symlink:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0              # s0 = where it points
    mv      s1, a1              # s1 = the link's path
    call    check_ready
    bnez    a0, 2f
    lbu     t0, 0(s0)
    li      a0, FS_BAD_NAME     # Pointing nowhere: "".
    beqz    t0, 2f
    mv      a0, s1
    call    fs_lookup_link
    mv      t0, a0
    li      a0, FS_EXISTS
    beqz    t0, 2f              # Found: taken.
    mv      a0, s0
    call    str_len
    mv      a2, a0
    la      t0, fs_write_type
    li      t1, T_LINK
    sb      t1, 0(t0)
    mv      a0, s1
    mv      a1, s0
    call    locked_write        # (We hold the lock already.)
    la      t0, fs_write_type
    sb      zero, 0(t0)
2:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# fs_mkdir: create a folder, empty: one block of free entries.
#   a0 = the path
#   returns a0 = FS_OK or an error code
# -----------------------------------------------------------------------------
locked_mkdir:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0
    call    check_ready
    bnez    a0, .Lmkdir_return
    mv      a0, s0
    li      a1, 0
    call    fs_parent
    bnez    a0, .Lmkdir_return
    mv      s0, a1              # s0 = the folder it goes in
    li      a2, T_NO_WRITE      # It must let us (step 207).
    call    fs_may_up
    bnez    a0, .Lmkdir_return

    mv      a0, s0
    la      a1, fs_last
    call    find_in_folder
    mv      t0, a0
    li      a0, FS_EXISTS
    bnez    t0, .Lmkdir_return
    call    count_free_blocks   # Its block, and one if its folder grows.
    mv      t0, a0
    li      a0, FS_DISK_FULL
    li      t1, 2
    bltu    t0, t1, .Lmkdir_return

    mv      a0, s0
    call    find_free_entry
    bnez    a0, 1f
    mv      a0, a1              # (The error.)
    j       .Lmkdir_return
1:  mv      s1, a0              # s1 = the entry
    mv      s2, a1              # s2 = its block
    call    alloc_block
    mv      s0, a0              # s0 = the new folder's block: empty.
    la      a0, fs_buf
    call    clear_buffer
    mv      a0, s0
    la      a1, fs_buf
    call    fs_meta_write
    call    proc_user           # Its maker's (step 206).
    mv      a6, a0
    mv      a0, s1
    mv      a1, s2
    mv      a2, s0
    li      a3, T_FOLDER
    li      a4, 0
    li      a5, 0               # Made now.
    call    fill_entry
    call    fs_flush
    li      a0, FS_OK
.Lmkdir_return:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# fs_chdir: change the current process's current folder.
#   a0 = the path
#   returns a0 = FS_OK or an error code
# -----------------------------------------------------------------------------
locked_chdir:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    call    check_ready
    bnez    a0, 2f
    mv      a0, s0
    call    fs_lookup
    bnez    a0, 2f
    lbu     t0, E_TYPE(a1)
    andi    t0, t0, T_KIND
    li      t1, T_FOLDER
    li      a0, FS_NOT_FOLDER
    bne     t0, t1, 2f
    call    proc_cwd            # It's a folder: fs_path, its normalized
    la      t0, fs_path         # path, becomes the current folder.
1:  lbu     t1, 0(t0)
    sb      t1, 0(a0)
    addi    t0, t0, 1
    addi    a0, a0, 1
    bnez    t1, 1b
    li      a0, FS_OK
2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# fs_print_error: explain an error code returned by the functions above.
#   a0 = the code
# -----------------------------------------------------------------------------
fs_print_error:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      t0, FS_TOO_MANY_LINKS   # (Past the table: step 189.)
    la      t1, err_too_many_links
    beq     a0, t0, 1f
    li      t0, FS_NOT_A_LINK
    la      t1, err_not_a_link
    beq     a0, t0, 1f
    la      t0, error_messages
    slli    a0, a0, 3
    add     t0, t0, a0
    ld      t1, 0(t0)
1:  mv      a0, t1
    call    uart_puts
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

.section .rodata
msg_fs:             .asciz "File system: HobbyFS, "
msg_files:          .asciz " files, "
msg_folders:        .asciz " folders, "
msg_kib_free:       .asciz " KiB free\r\n"
msg_not_hobbyfs:    .asciz "File system: the disk isn't formatted with HobbyFS\r\n"
msg_old_hobbyfs:    .asciz "File system: an older HobbyFS, with names of 23 characters: make the disk again\r\n"
msg_unsupported:    .asciz "File system: HobbyFS, but too big for this kernel\r\n"
msg_replayed_1:     .asciz "File system: a change the power cut, finished from the journal ("
msg_replayed_2:     .asciz " blocks)\r\n"
msg_journal_broken: .asciz "fs: the journal's header makes no sense"
msg_journal_full:   .asciz "fs: a change of more than 64 blocks: too big for the journal"
msg_indent:         .asciz "  "
msg_bytes:          .asciz " bytes"
msg_folder:         .asciz "folder"
msg_first:          .asciz "   (first block "
msg_close:          .asciz ")\r\n"
err_ok:             .asciz "OK\r\n"
err_not_found:      .asciz "No such file or folder.\r\n"
err_bad_name:       .asciz "Bad name: 1 to 47 characters, and 127 for a whole path.\r\n"
err_dir_full:       .asciz "The root folder is full.\r\n"
err_disk_full:      .asciz "Not enough free space on the disk.\r\n"
err_no_fs:          .asciz "There's no file system (no disk, or not HobbyFS).\r\n"
err_bad_address:    .asciz "Bad memory address.\r\n"
err_not_folder:     .asciz "Not a folder.\r\n"
err_is_folder:      .asciz "That's a folder.\r\n"
err_not_empty:      .asciz "The folder isn't empty.\r\n"
err_exists:         .asciz "That name is taken.\r\n"
err_too_many_links: .asciz "Too many links (a loop?).\r\n"
err_not_a_link:     .asciz "Not a link.\r\n"
.balign 8
error_messages:     .dword err_ok, err_not_found, err_bad_name
                    .dword err_dir_full, err_disk_full, err_no_fs
                    .dword err_bad_address, err_not_folder, err_is_folder
                    .dword err_not_empty, err_exists

.section .data
.balign 8
fs_root_entry:                          # The root's made-up entry:
    .space  NAME_MAX + 1                # no name,
    .half   0                           # its first block (set by fs_init),
    .byte   T_FOLDER | T_NO_WRITE, 0    # a folder, root's: others may not
                                        # make names there (step 207),
    .word   0                           # no size,
    .dword  0                           # (and 8 bytes unused).

.section .bss
.balign 8
fs_ready:       .dword 0        # 1 once a HobbyFS disk has been loaded
fs_write_type:  .dword 0        # fs_write's entries: T_FILE, or T_LINK
                                # for fs_symlink (step 189)
fs_owner:       .dword 0        # The lock's holder (a process slot), or 0
fs_depth:       .dword 0        # How many times it took it
fs_block_count: .dword 0        # Copied from the superblock
fs_fat_start:   .dword 0
fs_fat_blocks:  .dword 0
fs_dir_start:   .dword 0
fs_dir_blocks:  .dword 0
fs_data_start:  .dword 0
fs_super:       .space BLOCK_SIZE
fs_buf:         .space BLOCK_SIZE               # For one block of a file
fs_dirbuf:      .space BLOCK_SIZE               # For one block of a folder
fs_fat:         .space MAX_FAT_BLOCKS * BLOCK_SIZE   # In-memory copy of the FAT
fs_fat_dirty:   .space MAX_FAT_BLOCKS / 8  # A bit per block of the FAT:
                                # changed, not written yet (step 55)
fs_freed:       .space MAX_FAT_BLOCKS * BLOCK_SIZE / 16  # A bit per block: freed
                                                # by the change being made (step 54)
journal:        .space Journal.SIZE             # journal.hob's Journal (step 54)
fs_path:        .space PATH_MAX + 1             # A normalized path
fs_name:        .space NAME_MAX + 1             # A name, while walking
fs_last:        .space NAME_MAX + 1             # The name to create
fs_old:         .space PATH_MAX + 1             # fs_rename's old path
.balign 8
fs_moved_time:  .dword 0                        # and its entry's time
                .dword 0                        # and owner (step 206)
fs_write_owner: .dword 0                        # fs_write's new file's
fs_write_mode:  .dword 0                        # and what others may (207)
fs_up:          .dword 0                        # keep_up's: type, owner
