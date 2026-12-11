# =============================================================================
# fs.s - HobbyFS, a small FAT-style file system
# =============================================================================
#
# The disk is a row of 512-byte blocks (one block = one sector):
#
#   block 0          superblock: "HOBBYFS", then where everything else is
#   blocks 1-16      FAT (File Allocation Table): a 16-bit number per block
#                        0      = free
#                        0xFFFF = last block of a file (or reserved)
#                        n      = the file continues in block n
#   blocks 17-24     directory: 128 entries of 32 bytes
#                        name (24 bytes, zero-terminated), first block (32
#                        bits, 0 if the file is empty), size in bytes (32)
#   blocks 25-...    file contents
#
# A file is a CHAIN of blocks: the directory gives the first one, and the FAT
# says which one comes next, until 0xFFFF:
#
#   directory: "hobbyfs.txt", first block 22, 1306 bytes
#   FAT:       [22] = 23    [23] = 24    [24] = 0xFFFF
#
# The FAT and the directory are small (12 KiB), so we keep a copy in memory:
# reading them is then instant. After every change we write them back to the
# disk, so nothing is lost if the machine stops.
#
# Numbers on this disk are little-endian, like RISC-V (unlike the device
# tree), so plain lhu/lwu instructions read them.
# =============================================================================

.equ BLOCK_SIZE,        512
.equ FAT_END,           0xFFFF

# Superblock fields (offsets)
.equ SB_MAGIC,          0       # "HOBBYFS\0"
.equ SB_BLOCK_COUNT,    8
.equ SB_FAT_START,      12
.equ SB_FAT_BLOCKS,     16
.equ SB_DIR_START,      20
.equ SB_DIR_BLOCKS,     24
.equ SB_DATA_START,     28

# Directory entry fields (offsets)
.equ ENTRY_SIZE,        32
.equ E_NAME,            0
.equ NAME_MAX,          23      # 24 bytes, including the terminating zero
.equ E_FIRST,           24
.equ E_SIZE,            28

.equ MAX_FAT_BLOCKS,    16      # Room we reserve for the in-memory copies
.equ MAX_DIR_BLOCKS,    8

# Error codes returned by fs_cat, fs_read, fs_write, fs_delete
.equ FS_OK,             0
.equ FS_NOT_FOUND,      1
.equ FS_BAD_NAME,       2
.equ FS_DIR_FULL,       3
.equ FS_DISK_FULL,      4
.equ FS_NO_FS,          5
.equ FS_BAD_ADDRESS,    6       # (Used by system calls: a bad pointer.)

.section .text
.global fs_init
.global fs_list
.global fs_cat
.global fs_read
.global fs_write
.global fs_delete
.global fs_print_error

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
# fs_flush: write the in-memory FAT and directory back to the disk.
# -----------------------------------------------------------------------------
fs_flush:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      t0, fs_fat_start
    ld      a0, 0(t0)
    la      t0, fs_fat_blocks
    ld      a1, 0(t0)
    la      a2, fs_fat
    la      a3, disk_write
    call    transfer_blocks
    la      t0, fs_dir_start
    ld      a0, 0(t0)
    la      t0, fs_dir_blocks
    ld      a1, 0(t0)
    la      a2, fs_dir
    la      a3, disk_write
    call    transfer_blocks
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# fs_init: read the superblock, the FAT and the directory.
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
    la      a0, fs_super        # Does it start with "HOBBYFS"?
    la      a1, str_magic
    call    str_equal
    beqz    a0, .Lnot_hobbyfs

    # Copy the layout into variables, and check it fits our buffers.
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
    lwu     t1, SB_DIR_BLOCKS(t0)
    la      t2, fs_dir_blocks
    sd      t1, 0(t2)
    li      t3, MAX_DIR_BLOCKS
    bgtu    t1, t3, .Lunsupported
    lwu     t1, SB_DATA_START(t0)
    la      t2, fs_data_start
    sd      t1, 0(t2)

    # Load the FAT and the directory into memory.
    la      t0, fs_fat_start
    ld      a0, 0(t0)
    la      t0, fs_fat_blocks
    ld      a1, 0(t0)
    la      a2, fs_fat
    la      a3, disk_read
    call    transfer_blocks
    la      t0, fs_dir_start
    ld      a0, 0(t0)
    la      t0, fs_dir_blocks
    ld      a1, 0(t0)
    la      a2, fs_dir
    la      a3, disk_read
    call    transfer_blocks

    li      t1, 1
    la      t0, fs_ready
    sd      t1, 0(t0)

    la      a0, msg_fs          # "File system: HobbyFS, 2 files, 2035 KiB free"
    call    uart_puts
    call    count_files
    call    print_dec
    la      a0, msg_files
    call    uart_puts
    call    count_free_blocks
    srli    a0, a0, 1           # 2 blocks = 1 KiB
    call    print_dec
    la      a0, msg_kib_free
    call    uart_puts
    j       .Linit_done

.Lnot_hobbyfs:
    la      a0, msg_not_hobbyfs
    call    uart_puts
    j       .Linit_done
.Lunsupported:
    la      a0, msg_unsupported
    call    uart_puts
.Linit_done:
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# Small helpers on the in-memory FAT and directory
# -----------------------------------------------------------------------------

# fat_get: a0 = block -> a0 = its FAT entry
fat_get:
    la      t0, fs_fat
    slli    a0, a0, 1           # 2 bytes per entry
    add     t0, t0, a0
    lhu     a0, 0(t0)
    ret

# fat_set: a0 = block, a1 = new FAT entry
fat_set:
    la      t0, fs_fat
    slli    a0, a0, 1
    add     t0, t0, a0
    sh      a1, 0(t0)
    ret

# is_data_block: a0 = block -> a0 = 1 if it's a valid block for file
# contents (so neither 0, nor 0xFFFF, nor the superblock/FAT/directory).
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
count_free_blocks:
    la      t0, fs_data_start
    ld      t0, 0(t0)           # t0 = block number
    la      t1, fs_block_count
    ld      t1, 0(t1)
    la      t2, fs_fat
    li      a0, 0
1:  bgeu    t0, t1, 2f
    slli    t3, t0, 1
    add     t3, t3, t2
    lhu     t3, 0(t3)
    bnez    t3, 3f
    addi    a0, a0, 1           # Entry 0: free.
3:  addi    t0, t0, 1
    j       1b
2:  ret

# alloc_block: find a free block and mark it as the end of a chain.
#   -> a0 = the block, or 0 if the disk is full
alloc_block:
    la      t0, fs_data_start
    ld      t0, 0(t0)
    la      t1, fs_block_count
    ld      t1, 0(t1)
    la      t2, fs_fat
1:  bgeu    t0, t1, 2f
    slli    t3, t0, 1
    add     t3, t3, t2
    lhu     t4, 0(t3)
    beqz    t4, 3f
    addi    t0, t0, 1
    j       1b
3:  li      t4, FAT_END
    sh      t4, 0(t3)
    mv      a0, t0
    ret
2:  li      a0, 0
    ret

# dir_end: -> a0 = address just past the last directory entry
dir_end:
    la      t0, fs_dir_blocks
    ld      t0, 0(t0)
    slli    t0, t0, 9           # * 512
    la      a0, fs_dir
    add     a0, a0, t0
    ret

# count_files: -> a0 = number of used directory entries
count_files:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    dir_end
    mv      t1, a0              # t1 = end
    la      t0, fs_dir          # t0 = entry
    li      a0, 0
1:  bgeu    t0, t1, 2f
    lbu     t2, E_NAME(t0)
    beqz    t2, 3f
    addi    a0, a0, 1
3:  addi    t0, t0, ENTRY_SIZE
    j       1b
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# find_file: a0 = name -> a0 = its directory entry, or 0
find_file:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0
    call    dir_end
    mv      s2, a0
    la      s1, fs_dir
1:  bgeu    s1, s2, 3f          # Past the end: not found.
    lbu     t0, E_NAME(s1)
    beqz    t0, 2f              # Free entry: skip.
    mv      a0, s1
    mv      a1, s0
    call    str_equal
    bnez    a0, 4f
2:  addi    s1, s1, ENTRY_SIZE
    j       1b
3:  li      s1, 0
4:  mv      a0, s1
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# find_free_entry: -> a0 = a free directory entry, or 0
find_free_entry:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    dir_end
    mv      t1, a0
    la      a0, fs_dir
1:  bgeu    a0, t1, 2f
    lbu     t0, E_NAME(a0)
    beqz    t0, 3f
    addi    a0, a0, ENTRY_SIZE
    j       1b
2:  li      a0, 0
3:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# fs_list: print every file with its size, then the free space.
# -----------------------------------------------------------------------------
fs_list:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)

    la      t0, fs_ready
    ld      t0, 0(t0)
    bnez    t0, 1f
    li      a0, FS_NO_FS
    call    fs_print_error
    j       .Llist_done

1:  call    dir_end
    mv      s1, a0
    la      s0, fs_dir
.Llist_entry:
    bgeu    s0, s1, .Llist_footer
    lbu     t0, E_NAME(s0)
    beqz    t0, .Llist_next
    la      a0, msg_indent
    call    uart_puts
    mv      a0, s0
    call    uart_puts           # The name...
    mv      a0, s0
    call    str_len
    li      s2, NAME_MAX + 1    # ...padded to a column...
    sub     s2, s2, a0
2:  li      a0, ' '
    call    uart_putc
    addi    s2, s2, -1
    bgtz    s2, 2b
    lwu     a0, E_SIZE(s0)      # ...then the size...
    call    print_dec
    la      a0, msg_bytes
    call    uart_puts
    lwu     a0, E_FIRST(s0)     # ...and where it starts on the disk.
    call    print_dec
    la      a0, msg_close
    call    uart_puts
.Llist_next:
    addi    s0, s0, ENTRY_SIZE
    j       .Llist_entry

.Llist_footer:
    call    count_files
    call    print_dec
    la      a0, msg_files
    call    uart_puts
    call    count_free_blocks
    srli    a0, a0, 1
    call    print_dec
    la      a0, msg_kib_free
    call    uart_puts

.Llist_done:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# fs_cat: print a file's contents.
#   a0 = file name
#   returns a0 = FS_OK, FS_NOT_FOUND or FS_NO_FS
# -----------------------------------------------------------------------------
fs_cat:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)

    la      t0, fs_ready
    ld      t0, 0(t0)
    li      s0, FS_NO_FS
    beqz    t0, .Lcat_return
    call    find_file
    li      s0, FS_NOT_FOUND
    beqz    a0, .Lcat_return
    lwu     s0, E_FIRST(a0)     # s0 = current block
    lwu     s1, E_SIZE(a0)      # s1 = bytes left to print

.Lcat_block:
    beqz    s1, .Lcat_ok
    mv      a0, s0              # Never read outside the data area, even if
    call    is_data_block       # the FAT is damaged.
    beqz    a0, .Lcat_damaged
    mv      a0, s0
    la      a1, fs_buf
    call    disk_read

    li      s2, BLOCK_SIZE      # s2 = bytes to print from this block:
    bleu    s2, s1, 1f          # 512, or fewer for the last one.
    mv      s2, s1
1:  sub     s1, s1, s2
    la      s3, fs_buf
2:  lbu     a0, 0(s3)
    li      t0, '\n'            # Files use "\n" for a new line, terminals
    bne     a0, t0, 3f          # want "\r\n".
    li      a0, '\r'
    call    uart_putc
    li      a0, '\n'
3:  call    uart_putc
    addi    s3, s3, 1
    addi    s2, s2, -1
    bnez    s2, 2b

    mv      a0, s0              # Follow the chain.
    call    fat_get
    mv      s0, a0
    j       .Lcat_block

.Lcat_damaged:
    la      a0, msg_damaged
    call    uart_puts
.Lcat_ok:
    li      s0, FS_OK
.Lcat_return:
    mv      a0, s0
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# fs_read: copy a file's contents into memory.
#   a0 = file name, a1 = destination, a2 = maximum number of bytes to copy
#   returns a0 = the file's FULL size (even if only "maximum" bytes were
#   copied), or a negative error code: -FS_NOT_FOUND or -FS_NO_FS
#
# Returning the full size lets a caller ask "how big is it?" with a maximum
# of 0, make room, then call again.
# -----------------------------------------------------------------------------
fs_read:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s2, a1              # s2 = where to copy next
    mv      s3, a2              # s3 = bytes still to copy

    la      t0, fs_ready
    ld      t0, 0(t0)
    li      s4, -FS_NO_FS
    beqz    t0, .Lread_return
    call    find_file
    li      s4, -FS_NOT_FOUND
    beqz    a0, .Lread_return
    lwu     s0, E_FIRST(a0)     # s0 = current block
    lwu     s4, E_SIZE(a0)      # s4 = the size, our return value
    bleu    s3, s4, .Lread_block
    mv      s3, s4              # Never copy more than the file holds.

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
# fs_delete: delete a file.
#   a0 = file name
#   returns a0 = FS_OK, FS_NOT_FOUND or FS_NO_FS
# -----------------------------------------------------------------------------
fs_delete:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)

    la      t0, fs_ready
    ld      t0, 0(t0)
    beqz    t0, .Ldel_no_fs     # (a0 still holds the name: don't touch it.)
    call    find_file
    mv      s0, a0              # s0 = the entry
    li      a0, FS_NOT_FOUND
    beqz    s0, .Ldel_return

    lwu     s1, E_FIRST(s0)     # Free every block of the chain.
1:  mv      a0, s1
    call    is_data_block
    beqz    a0, 2f              # 0 or 0xFFFF: end of the chain.
    mv      a0, s1
    call    fat_get
    mv      s2, a0              # s2 = next block
    mv      a0, s1
    li      a1, 0
    call    fat_set             # This block is free now.
    mv      s1, s2
    j       1b

2:  sd      zero, 0(s0)         # Clear the 32-byte entry: its name now
    sd      zero, 8(s0)         # starts with 0, so it's free.
    sd      zero, 16(s0)
    sd      zero, 24(s0)
    call    fs_flush
    li      a0, FS_OK
    j       .Ldel_return

.Ldel_no_fs:
    li      a0, FS_NO_FS
.Ldel_return:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# fs_write: create a file (replacing any file of the same name).
#   a0 = file name, a1 = address of the data, a2 = size in bytes
#   returns a0 = FS_OK, FS_BAD_NAME, FS_DIR_FULL, FS_DISK_FULL or FS_NO_FS
#
# The order of the writes matters: first the contents, then the FAT and the
# directory. If the machine stopped halfway, the disk would still be
# consistent: the new blocks wouldn't be marked as used, nothing else changed.
# -----------------------------------------------------------------------------
fs_write:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    sd      s5, 8(sp)
    sd      s6, 0(sp)

    mv      s0, a0              # s0 = name
    mv      s1, a1              # s1 = data still to write
    mv      s2, a2              # s2 = bytes still to write

    la      t0, fs_ready
    ld      t0, 0(t0)
    li      a0, FS_NO_FS
    beqz    t0, .Lwrite_return
    mv      a0, s0              # Name: 1 to 23 characters.
    call    str_len
    mv      t0, a0
    li      a0, FS_BAD_NAME
    beqz    t0, .Lwrite_return
    li      t1, NAME_MAX
    bgtu    t0, t1, .Lwrite_return

    mv      a0, s0              # Replace an existing file of that name.
    call    fs_delete

    call    find_free_entry
    mv      s3, a0              # s3 = the new directory entry
    li      a0, FS_DIR_FULL
    beqz    s3, .Lwrite_return
    sw      s2, E_SIZE(s3)      # Remember the size now (s2 will count down).

    call    count_free_blocks   # Enough room? Blocks needed:
    li      t0, BLOCK_SIZE - 1  # (size + 511) / 512
    add     t0, s2, t0
    srli    t0, t0, 9
    mv      t1, a0
    li      a0, FS_DISK_FULL
    bgtu    t0, t1, .Lwrite_return

    li      s4, 0               # s4 = previous block of the chain
    li      s5, 0               # s5 = first block (0 for an empty file)
.Lwrite_block:
    beqz    s2, .Lwrite_entry
    call    alloc_block
    mv      s6, a0              # s6 = this block
    beqz    s4, 1f
    mv      a0, s4              # Link it after the previous one...
    mv      a1, s6
    call    fat_set
    j       2f
1:  mv      s5, s6              # ...or it's the first.

2:  la      t0, fs_buf          # Clear the buffer, so the end of the last
    li      t1, BLOCK_SIZE      # block holds zeros rather than leftovers.
    add     t1, t0, t1
3:  sd      zero, 0(t0)
    addi    t0, t0, 8
    bltu    t0, t1, 3b

    li      t2, BLOCK_SIZE      # t2 = bytes for this block: 512 or fewer.
    bleu    t2, s2, 4f
    mv      t2, s2
4:  sub     s2, s2, t2
    la      t0, fs_buf
5:  lbu     t1, 0(s1)           # Copy them into the buffer.
    sb      t1, 0(t0)
    addi    s1, s1, 1
    addi    t0, t0, 1
    addi    t2, t2, -1
    bnez    t2, 5b

    mv      a0, s6
    la      a1, fs_buf
    call    disk_write
    mv      s4, s6
    j       .Lwrite_block

.Lwrite_entry:
    sw      s5, E_FIRST(s3)
    mv      t0, s0              # Copy the name (str_len checked it fits;
    mv      t1, s3              # the entry's other bytes are already 0).
6:  lbu     t2, 0(t0)
    sb      t2, 0(t1)
    addi    t0, t0, 1
    addi    t1, t1, 1
    bnez    t2, 6b
    call    fs_flush
    li      a0, FS_OK

.Lwrite_return:
    ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    ld      s5, 8(sp)
    ld      s6, 0(sp)
    addi    sp, sp, 64
    ret

# -----------------------------------------------------------------------------
# fs_print_error: explain an error code returned by the functions above.
#   a0 = the code
# -----------------------------------------------------------------------------
fs_print_error:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      t0, error_messages
    slli    a0, a0, 3
    add     t0, t0, a0
    ld      a0, 0(t0)
    call    uart_puts
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

.section .rodata
str_magic:          .asciz "HOBBYFS"
msg_fs:             .asciz "File system: HobbyFS, "
msg_files:          .asciz " files, "
msg_kib_free:       .asciz " KiB free\r\n"
msg_not_hobbyfs:    .asciz "File system: the disk isn't formatted with HobbyFS\r\n"
msg_unsupported:    .asciz "File system: HobbyFS, but too big for this kernel\r\n"
msg_indent:         .asciz "  "
msg_bytes:          .asciz " bytes   (first block "
msg_close:          .asciz ")\r\n"
msg_damaged:        .asciz "\r\n(The file system is damaged: this file's chain is broken.)\r\n"
err_ok:             .asciz "OK\r\n"
err_not_found:      .asciz "No such file.\r\n"
err_bad_name:       .asciz "File names must be 1 to 23 characters long.\r\n"
err_dir_full:       .asciz "The directory is full (128 files).\r\n"
err_disk_full:      .asciz "Not enough free space on the disk.\r\n"
err_no_fs:          .asciz "There's no file system (no disk, or not HobbyFS).\r\n"
err_bad_address:    .asciz "Bad memory address.\r\n"
.balign 8
error_messages:     .dword err_ok, err_not_found, err_bad_name
                    .dword err_dir_full, err_disk_full, err_no_fs
                    .dword err_bad_address

.section .bss
.balign 8
fs_ready:       .dword 0        # 1 once a HobbyFS disk has been loaded
fs_block_count: .dword 0        # Copied from the superblock
fs_fat_start:   .dword 0
fs_fat_blocks:  .dword 0
fs_dir_start:   .dword 0
fs_dir_blocks:  .dword 0
fs_data_start:  .dword 0
fs_super:       .space BLOCK_SIZE
fs_buf:         .space BLOCK_SIZE               # For one block of a file
fs_fat:         .space MAX_FAT_BLOCKS * BLOCK_SIZE   # In-memory copy of the FAT
fs_dir:         .space MAX_DIR_BLOCKS * BLOCK_SIZE   # ... of the directory
