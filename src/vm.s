# =============================================================================
# vm.s - virtual memory (paging), RISC-V Sv39
# =============================================================================
#
# Once paging is on, every address the CPU uses (to fetch an instruction, to
# load or store data) is a VIRTUAL address. The hardware translates it into a
# PHYSICAL address (the real location in RAM or a device) by looking it up in
# PAGE TABLES that the kernel builds in memory.
#
# Translation works page by page (4 KiB). The low 12 bits of an address (the
# offset inside the page) are kept as they are; only the page number is
# translated.
#
# Sv39 ("39-bit virtual addresses") uses a tree of tables, 3 levels deep. A
# table is one page holding 512 entries of 8 bytes. A virtual address is cut
# into pieces:
#
#    38        30 29        21 20        12 11            0
#   ┌────────────┬────────────┬────────────┬───────────────┐
#   │  VPN[2]    │  VPN[1]    │  VPN[0]    │    offset     │
#   │  9 bits    │  9 bits    │  9 bits    │    12 bits    │
#   └────────────┴────────────┴────────────┴───────────────┘
#
#   - VPN[2] picks an entry in the root (level 2) table; it points to a
#     level 1 table.
#   - VPN[1] picks an entry in that level 1 table; it points to a level 0
#     table.
#   - VPN[0] picks an entry in the level 0 table; it gives the physical page.
#   - Physical address = that page + offset.
#
# A page table entry (PTE):
#
#    53                     10  9  8  7   6   5   4   3   2   1   0
#   ┌─────────────────────────┬─────┬───┬───┬───┬───┬───┬───┬───┬───┐
#   │ PPN: physical page no.  │ RSW │ D │ A │ G │ U │ X │ W │ R │ V │
#   └─────────────────────────┴─────┴───┴───┴───┴───┴───┴───┴───┴───┘
#
#   V = valid, R/W/X = readable/writable/executable, U = user mode may use
#   it, G = global, A = accessed, D = dirty (written). An entry with V=1 and
#   R=W=X=0 points to the next-level table instead of a page.
#
# Our kernel maps every address to itself ("identity mapping": virtual
# address = physical address), so nothing moves. What we gain right away is
# PROTECTION: code becomes read-only, data non-executable, and addresses we
# don't map at all (like 0) fault instead of silently reading something.
# Since step 7, each program also gets its own page tables (see proc.s).
# =============================================================================

.equ PAGE_SIZE,     4096

.equ PTE_V,         1 << 0      # Valid
.equ PTE_R,         1 << 1      # Readable
.equ PTE_W,         1 << 2      # Writable
.equ PTE_X,         1 << 3      # Executable
.equ PTE_U,         1 << 4      # Accessible from user mode
.equ PTE_A,         1 << 6      # Accessed
.equ PTE_D,         1 << 7      # Dirty
.equ PTE_SHARED,    1 << 8      # One of the 2 bits left for the OS: a page a
                                # program uses but doesn't own (the screen's,
                                # step 33). vm_free_user doesn't free it.
.equ PTE_COW,       1 << 9      # The other (step 75): a page of a program's
                                # file, not written yet, perhaps shared by
                                # copies of the program (fault.hob).

.equ SATP_SV39,     8 << 60     # satp MODE field: 8 = Sv39

.equ UART_BASE,     0x10000000
.equ VIRTIO0,       0x10001000  # The virtio devices' registers: the disk,
.equ VIRTIO_SLOTS,  8           # then (step 31) the GPU, the keyboard...
.equ PLIC_BASE,     0x0c000000
.equ RTC_BASE,      0x00101000  # The real-time clock (step 93)
.equ PLIC_SIZE,     0x400000    # 4 MiB covers all the PLIC registers we use

.section .text
.global vm_init
.global vm_walk
.global vm_map
.global vm_map_page
.global vm_free_user
.global vm_translate
.global vm_print_walk
.global vm_flush
.global kernel_pagetable

# -----------------------------------------------------------------------------
# vm_walk: find the level 0 entry for a virtual address.
#   a0 = root table, a1 = virtual address,
#   a2 = 1 to create missing tables (with page_alloc), 0 not to
#   returns a0 = address of the entry, or 0 if a table is missing (or if we
#   ran out of memory creating it)
# -----------------------------------------------------------------------------
vm_walk:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)

    mv      s0, a0              # s0 = current table
    mv      s1, a1              # s1 = virtual address
    mv      s2, a2              # s2 = allowed to create tables?
    li      s3, 2               # s3 = level, from 2 down to 0

.Lwalk_level:
    # index = (va >> (12 + 9 * level)) AND 511
    li      t0, 9
    mul     t0, t0, s3
    addi    t0, t0, 12
    srl     t1, s1, t0
    andi    t1, t1, 511
    slli    t1, t1, 3           # 8 bytes per entry
    add     s4, s0, t1          # s4 = address of the entry
    beqz    s3, .Lwalk_found    # Level 0: this is the entry we want.

    ld      t0, 0(s4)
    andi    t1, t0, PTE_V
    beqz    t1, .Lwalk_missing
    srli    t0, t0, 10          # Entry -> physical address of the next
    slli    s0, t0, 12          # table: PPN << 12.
    addi    s3, s3, -1
    j       .Lwalk_level

.Lwalk_missing:
    beqz    s2, .Lwalk_fail     # Not allowed to create it: give up.
    call    page_alloc          # A new, zeroed table (all entries invalid).
    beqz    a0, .Lwalk_fail
    srli    t0, a0, 12          # Physical address -> entry: PPN << 10,
    slli    t0, t0, 10          # plus V (and no R/W/X: "points to a table").
    ori     t0, t0, PTE_V
    sd      t0, 0(s4)
    mv      s0, a0
    addi    s3, s3, -1
    j       .Lwalk_level

.Lwalk_found:
    mv      a0, s4
    j       .Lwalk_done
.Lwalk_fail:
    li      a0, 0
.Lwalk_done:
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# vm_map: map a range of virtual addresses to physical addresses.
#   a0 = root table, a1 = virtual start, a2 = physical start,
#   a3 = size in bytes, a4 = permissions (PTE_R / PTE_W / PTE_X / PTE_U)
# Both starts must be page-aligned. Panics if a page is already mapped.
# -----------------------------------------------------------------------------
vm_map:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)

    mv      s0, a0              # s0 = root table
    mv      s1, a1              # s1 = current virtual page
    add     s2, a1, a3          # s2 = end of the range
    mv      s3, a2              # s3 = current physical page
    # A and D are set from the start: some processors trap when they find
    # them clear instead of setting them themselves.
    ori     s4, a4, PTE_V | PTE_A | PTE_D

1:  bgeu    s1, s2, 2f
    mv      a0, s0
    mv      a1, s1
    li      a2, 1               # Create missing tables.
    call    vm_walk
    beqz    a0, .Lmap_no_memory
    ld      t0, 0(a0)
    andi    t0, t0, PTE_V
    bnez    t0, .Lmap_twice
    srli    t0, s3, 12          # Entry = PPN << 10 | permissions
    slli    t0, t0, 10
    or      t0, t0, s4
    sd      t0, 0(a0)
    li      t0, PAGE_SIZE
    add     s1, s1, t0
    add     s3, s3, t0
    j       1b

2:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

.Lmap_no_memory:
    la      a0, msg_map_no_memory
    j       panic
.Lmap_twice:
    la      a0, msg_map_twice
    j       panic

# -----------------------------------------------------------------------------
# vm_map_page: give a virtual page a fresh physical page. For programs: unlike
# vm_map, it doesn't panic when memory runs out, because a program asking for
# too much memory is not a kernel bug.
#   a0 = root table, a1 = virtual address (page-aligned),
#   a2 = permissions (PTE_R / PTE_W / PTE_X / PTE_U)
#   returns a0 = 0 if it worked, -1 if there was no memory left
# -----------------------------------------------------------------------------
vm_map_page:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

    call    page_alloc          # The page itself (zeroed: a program must
    beqz    a0, 2f              # never see what an earlier one left there).
    mv      s3, a0
    mv      a0, s0
    mv      a1, s1
    li      a2, 1
    call    vm_walk             # Its entry, creating tables if needed.
    bnez    a0, 1f
    mv      a0, s3              # No memory for a table: give the page back.
    call    page_free
    j       2f
1:  srli    t0, s3, 12          # Entry = PPN << 10 | permissions
    slli    t0, t0, 10
    or      t0, t0, s2
    ori     t0, t0, PTE_V | PTE_A | PTE_D
    sd      t0, 0(a0)
    li      a0, 0
    j       3f
2:  li      a0, -1
3:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# vm_flush: forget the translations the processor keeps (its TLB), after a
# change to a page table: a page mapped where there was none, for a page
# fault (step 73: fault.hob). (Changes nothing else.)
# -----------------------------------------------------------------------------
vm_flush:
    sfence.vma zero, zero
    ret

# -----------------------------------------------------------------------------
# vm_free_user: free a program's page table and all of its memory.
#   a0 = the program's root table
#
# A program's root table shares the kernel's entries (which we must NOT
# free: the kernel still uses them), plus entry 1, the program's own part
# (addresses 0x40000000 to 0x7fffffff). We free everything below entry 1:
# the pages marked U, the level 0 tables, the level 1 table. Then the root.
# Except (step 75) a page of the program's file that another copy of it
# has too: fault.hob's page_shared says so. (Since step 88, a page without
# W is asked about: COW, or code.)
# -----------------------------------------------------------------------------
vm_free_user:
    addi    sp, sp, -64
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    sd      s5, 48(sp)
    mv      s0, a0              # s0 = root table

    ld      t0, 8(s0)           # Entry 1 of the root.
    andi    t1, t0, PTE_V
    beqz    t1, .Lfree_root
    srli    t0, t0, 10
    slli    s1, t0, 12          # s1 = level 1 table
    li      s2, 0               # s2 = index in it
.Lfree_l1:
    slli    t0, s2, 3
    add     t0, s1, t0
    ld      t0, 0(t0)
    andi    t1, t0, PTE_V
    beqz    t1, .Lfree_l1_next
    srli    t0, t0, 10
    slli    s3, t0, 12          # s3 = level 0 table
    li      s4, 0               # s4 = index in it
.Lfree_l0:
    slli    t0, s4, 3
    add     t0, s3, t0
    ld      t0, 0(t0)
    andi    t1, t0, PTE_V
    beqz    t1, 1f
    andi    t1, t0, PTE_U       # Only the program's own pages.
    beqz    t1, 1f
    andi    t1, t0, PTE_SHARED  # (Not the screen's.)
    bnez    t1, 1f
    srli    t1, t0, 10
    slli    s5, t1, 12          # s5 = the page
    andi    t1, t0, PTE_W       # A page nobody may write: of the program's
    bnez    t1, 2f              # file, unwritten (step 75), its code (step
                                # 88), or shared since fork (step 87)?
                                # Another program may have it: then it stays.
    slli    a0, s2, 21          # Its address: 0x40000000 + 2 MiB * the
    slli    t0, s4, 12          # level 1 index + 4 KiB * the level 0 one.
    add     a0, a0, t0
    li      t0, 0x40000000
    add     a0, a0, t0
    mv      a1, s5
    call    page_shared         # (fault.hob)
    bnez    a0, 1f
2:  mv      a0, s5
    call    page_free
1:  addi    s4, s4, 1
    li      t0, 512
    blt     s4, t0, .Lfree_l0
    mv      a0, s3              # The level 0 table itself.
    call    page_free
.Lfree_l1_next:
    addi    s2, s2, 1
    li      t0, 512
    blt     s2, t0, .Lfree_l1
    mv      a0, s1              # The level 1 table.
    call    page_free
.Lfree_root:
    mv      a0, s0
    call    page_free

    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    ld      s5, 48(sp)
    addi    sp, sp, 64
    ret

# -----------------------------------------------------------------------------
# vm_init: build the kernel's page table and turn paging on.
# -----------------------------------------------------------------------------
vm_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)

    call    page_alloc          # The root table.
    beqz    a0, .Lmap_no_memory
    mv      s0, a0
    la      t0, kernel_pagetable
    sd      s0, 0(t0)

    # Devices: read + write.
    mv      a0, s0
    li      a1, UART_BASE
    li      a2, UART_BASE
    li      a3, PAGE_SIZE
    li      a4, PTE_R | PTE_W
    call    vm_map

    mv      a0, s0
    li      a1, VIRTIO0
    li      a2, VIRTIO0
    li      a3, PAGE_SIZE * VIRTIO_SLOTS
    li      a4, PTE_R | PTE_W
    call    vm_map

    mv      a0, s0
    li      a1, PLIC_BASE
    li      a2, PLIC_BASE
    li      a3, PLIC_SIZE
    li      a4, PTE_R | PTE_W
    call    vm_map

    mv      a0, s0              # The clock: one page, read only.
    li      a1, RTC_BASE
    li      a2, RTC_BASE
    li      a3, PAGE_SIZE
    li      a4, PTE_R
    call    vm_map

    # Kernel code: read + execute. Not writable: a bug can't overwrite it.
    mv      a0, s0
    la      a1, __text_start
    mv      a2, a1
    la      a3, __text_end
    sub     a3, a3, a1
    li      a4, PTE_R | PTE_X
    call    vm_map

    # Constants: read only.
    mv      a0, s0
    la      a1, __rodata_start
    mv      a2, a1
    la      a3, __rodata_end
    sub     a3, a3, a1
    li      a4, PTE_R
    call    vm_map

    # Variables and stack: read + write. Not executable: data can't be run
    # as code (a classic attack technique).
    mv      a0, s0
    la      a1, __data_start
    mv      a2, a1
    la      a3, __kernel_end
    sub     a3, a3, a1
    li      a4, PTE_R | PTE_W
    call    vm_map

    # The rest of RAM (the page allocator's pages, the device tree):
    # read + write.
    mv      a0, s0
    la      a1, __kernel_end
    mv      a2, a1
    la      a3, ram_end
    ld      a3, 0(a3)
    sub     a3, a3, a1
    li      a4, PTE_R | PTE_W
    call    vm_map

    # Turn paging on: write the root table's page number and the mode into
    # satp. From the next instruction on, every address is translated.
    # Since we map everything to itself, execution simply carries on.
    srli    t0, s0, 12
    li      t1, SATP_SV39
    or      t0, t0, t1
    csrw    satp, t0
    # The CPU caches translations in a TLB (translation lookaside buffer).
    # sfence.vma empties it, so no stale translation is used.
    sfence.vma zero, zero

    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# vm_translate: translate a virtual address with the kernel's page table, in
# software, the way the hardware does it.
#   a0 = virtual address
#   returns a0 = physical address, a1 = the entry; or a0 = -1 if not mapped
# -----------------------------------------------------------------------------
vm_translate:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)

    mv      s0, a0
    mv      a1, a0
    la      a0, kernel_pagetable
    ld      a0, 0(a0)
    li      a2, 0               # Don't create anything.
    call    vm_walk
    beqz    a0, 1f
    ld      a1, 0(a0)           # a1 = the entry
    andi    t0, a1, PTE_V
    beqz    t0, 1f
    srli    a0, a1, 10          # Physical page...
    slli    a0, a0, 12
    li      t0, PAGE_SIZE - 1   # ...plus the offset.
    and     t0, s0, t0
    or      a0, a0, t0
    j       2f
1:  li      a0, -1
2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# vm_print_walk: translate a virtual address step by step, explaining each
# step on the console. Used by the shell's "translate" command.
#   a0 = virtual address
# -----------------------------------------------------------------------------
vm_print_walk:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)

    mv      s1, a0              # s1 = virtual address
    la      s0, kernel_pagetable
    ld      s0, 0(s0)           # s0 = current table
    li      s3, 2               # s3 = level

    la      a0, msg_vaddr
    call    uart_puts
    mv      a0, s1
    call    print_hex
    la      a0, msg_newline
    call    uart_puts

.Lpw_level:
    # "Level 2 table at 0x..., index 2: entry 0x..."
    la      a0, msg_level
    call    uart_puts
    mv      a0, s3
    call    print_dec
    la      a0, msg_table_at
    call    uart_puts
    mv      a0, s0
    call    print_hex
    la      a0, msg_index
    call    uart_puts
    li      t0, 9               # index = (va >> (12 + 9 * level)) AND 511
    mul     t0, t0, s3
    addi    t0, t0, 12
    srl     t1, s1, t0
    andi    s2, t1, 511         # s2 = index
    mv      a0, s2
    call    print_dec
    la      a0, msg_entry
    call    uart_puts
    slli    t0, s2, 3
    add     t0, s0, t0
    ld      s4, 0(t0)           # s4 = the entry
    mv      a0, s4
    call    print_hex
    la      a0, msg_newline
    call    uart_puts

    andi    t0, s4, PTE_V
    beqz    t0, .Lpw_invalid
    srli    t0, s4, 10          # t0 = physical address in the entry
    slli    t0, t0, 12
    beqz    s3, .Lpw_page       # Level 0: it's the page itself.

    mv      s0, t0              # Otherwise it's the next table.
    la      a0, msg_points_to
    call    uart_puts
    addi    a0, s3, -1
    call    print_dec
    la      a0, msg_table_at
    call    uart_puts
    mv      a0, s0
    call    print_hex
    la      a0, msg_newline
    call    uart_puts
    addi    s3, s3, -1
    j       .Lpw_level

.Lpw_page:
    mv      s0, t0              # s0 = physical page
    la      a0, msg_page_at
    call    uart_puts
    mv      a0, s0
    call    print_hex
    la      a0, msg_flags
    call    uart_puts
    mv      a0, s4
    call    print_pte_flags
    la      a0, msg_offset
    call    uart_puts
    li      t0, PAGE_SIZE - 1
    and     a0, s1, t0
    call    print_hex
    la      a0, msg_paddr
    call    uart_puts
    li      t0, PAGE_SIZE - 1
    and     a0, s1, t0
    or      a0, a0, s0
    call    print_hex
    la      a0, msg_newline
    call    uart_puts
    j       .Lpw_done

.Lpw_invalid:
    la      a0, msg_not_mapped
    call    uart_puts

.Lpw_done:
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# print_pte_flags: print an entry's flags like "RW- AD" (a dash = not set).
#   a0 = the entry
print_pte_flags:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0
    la      s1, flag_letters    # "RWXUGAD", for bits 1 to 7
    li      s2, 1               # s2 = bit number
1:  srl     t0, s0, s2
    andi    t0, t0, 1
    li      a0, '-'
    beqz    t0, 2f
    lbu     a0, 0(s1)
2:  call    uart_putc
    addi    s1, s1, 1
    addi    s2, s2, 1
    li      t0, 8
    blt     s2, t0, 1b
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

.section .rodata
msg_map_no_memory: .asciz "vm: out of memory for page tables"
msg_map_twice:     .asciz "vm_map: page is already mapped"
msg_vaddr:      .asciz "Virtual address:  "
msg_level:      .asciz "Level "
msg_table_at:   .asciz " table at "
msg_index:      .asciz ", index "
msg_entry:      .asciz ": entry "
msg_points_to:  .asciz "  -> points to the level "
msg_page_at:    .asciz "  -> page at "
msg_flags:      .asciz ", flags "
msg_offset:     .asciz "\r\nOffset in the page: "
msg_paddr:      .asciz "\r\nPhysical address: "
msg_not_mapped: .asciz "  -> not valid: this address is not mapped\r\n"
msg_newline:    .asciz "\r\n"
flag_letters:   .ascii "RWXUGAD"

.section .bss
.balign 8
kernel_pagetable: .dword 0      # Address of the kernel's root table
