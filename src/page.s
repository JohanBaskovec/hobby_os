# =============================================================================
# page.s - the physical page allocator
# =============================================================================
#
# RAM is divided into PAGES of 4 KiB (4096 bytes). This allocator hands out
# whole pages: page_alloc gives one, page_free takes it back. Everything that
# needs memory later (page tables, programs, their stacks, file buffers) will
# get it here.
#
# Free pages are kept in a FREE LIST: a linked list threaded through the free
# pages themselves. The first 8 bytes of each free page hold the address of
# the next free page; 0 ends the list.
#
#   free_list ──► [page A | next ─]──► [page B | next ─]──► [page C | 0]
#
# The memory we're tracking stores the tracking information: the list costs
# no memory at all. Taking a page = remove the first one; giving one back =
# put it in front. Both take a few instructions, whatever the RAM size.
#
# Since step 52 the list has a lock of its own, a spinlock (page_lock): sbrk
# runs without the big kernel lock, so two harts may take pages at once.
# It's held for those few instructions only; clearing the page comes after,
# without it. Interrupts are off meanwhile: a handler that wanted a page on
# this hart would wait for us forever, and we for it.
# =============================================================================

.include "riscv.inc"

.equ PAGE_SIZE, 4096

.section .text
.global page_init
.global page_alloc
.global page_free
.global pages_free
.global pages_total

# -----------------------------------------------------------------------------
# page_init: put every page between a0 and a1 on the free list, except
# those between a2 and a3 (a reserved area: the device tree).
#   a0 = start of usable memory, a1 = end of usable memory
#   a2 = start of the reserved area, a3 = end of the reserved area
# Partial pages at the edges are left out.
# -----------------------------------------------------------------------------
page_init:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)

    # Round inwards to page boundaries. Rounding down = clear the low 12
    # bits (and with -4096 = ...1111000000000000). Rounding up = add 4095
    # first, then round down.
    # (4095 must go through a register: addi only takes numbers from -2048
    # to 2047, because an instruction has just 12 bits to store it.)
    li      t0, -PAGE_SIZE
    li      t1, PAGE_SIZE - 1
    add     a0, a0, t1
    and     s0, a0, t0          # s0 = first page (rounded up)
    and     s1, a1, t0          # s1 = end (rounded down)
    and     s2, a2, t0          # s2 = reserved start (rounded down)
    add     a3, a3, t1
    and     s3, a3, t0          # s3 = reserved end (rounded up)

    la      t0, mem_start       # Remember the managed range, so page_free
    sd      s0, 0(t0)           # can check addresses.
    la      t0, mem_end
    sd      s1, 0(t0)

1:  bgeu    s0, s1, 3f          # Done when we reach the end.
    bltu    s0, s2, 2f          # Below the reserved area: free it.
    bltu    s0, s3, 4f          # Inside the reserved area: skip it.
2:  mv      a0, s0
    call    page_free
4:  li      t0, PAGE_SIZE
    add     s0, s0, t0
    j       1b

3:  la      t0, pages_free      # All pages are free at the start.
    ld      t1, 0(t0)
    la      t0, pages_total
    sd      t1, 0(t0)

    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# page_alloc: take a page from the free list. Its contents are cleared.
#   returns a0 = address of the page, or 0 if there's no memory left
# -----------------------------------------------------------------------------
page_alloc:
    addi    sp, sp, -16         # (It changes t0 and t1 only, as always.)
    sd      ra, 8(sp)
    sd      t2, 0(sp)
    call    page_lock_take
    la      t0, free_list
    ld      a0, 0(t0)           # a0 = the first free page
    beqz    a0, 2f              # List empty: out of memory, return 0.
    ld      t1, 0(a0)           # t1 = the page after it
    sd      t1, 0(t0)           # It becomes the first.

    la      t0, pages_free
    ld      t1, 0(t0)
    addi    t1, t1, -1
    sd      t1, 0(t0)
2:  call    page_lock_give
    ld      ra, 8(sp)
    ld      t2, 0(sp)
    addi    sp, sp, 16
    beqz    a0, 3f

    # Fill the page with zeros, so no old data leaks into its new use. It's
    # ours: no lock needed.
    mv      t0, a0
    li      t1, PAGE_SIZE
    add     t1, a0, t1          # t1 = end of the page
1:  sd      zero, 0(t0)
    addi    t0, t0, 8
    bltu    t0, t1, 1b
3:  ret

# -----------------------------------------------------------------------------
# page_free: give a page back.
#   a0 = address of the page
# Freeing something that isn't a page we manage is a kernel bug: we panic
# rather than corrupt the free list.
# -----------------------------------------------------------------------------
page_free:
    li      t0, PAGE_SIZE - 1
    and     t0, a0, t0
    bnez    t0, .Lnot_aligned   # Not at the start of a page.
    la      t0, mem_start
    ld      t0, 0(t0)
    bltu    a0, t0, .Lout_of_range
    la      t0, mem_end
    ld      t0, 0(t0)
    bgeu    a0, t0, .Lout_of_range

    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      t2, 0(sp)
    call    page_lock_take
    la      t0, free_list       # Put it in front of the list:
    ld      t1, 0(t0)
    sd      t1, 0(a0)           # page.next = free_list
    sd      a0, 0(t0)           # free_list = page

    la      t0, pages_free
    ld      t1, 0(t0)
    addi    t1, t1, 1
    sd      t1, 0(t0)
    call    page_lock_give
    ld      ra, 8(sp)
    ld      t2, 0(sp)
    addi    sp, sp, 16
    ret

# page_lock_take: interrupts off, then the list's lock, waiting while another
# hart has it. Returns t2 = sstatus as it was, for page_lock_give: the lock
# back, then interrupts as they were. They change t0, t1 (and t2).
page_lock_take:
    li      t0, SSTATUS_SIE
    csrrc   t2, sstatus, t0
    la      t0, page_lock
1:  li      t1, 1
    amoswap.d.aq t1, t1, (t0)   # Free (0)? Then it's ours (1).
    bnez    t1, 1b
    ret

page_lock_give:
    la      t0, page_lock
    amoswap.d.rl zero, zero, (t0)
    andi    t2, t2, SSTATUS_SIE
    csrs    sstatus, t2
    ret

.Lnot_aligned:
    la      a0, msg_not_aligned
    j       panic
.Lout_of_range:
    la      a0, msg_out_of_range
    j       panic

.section .rodata
msg_not_aligned:  .asciz "page_free: address is not the start of a page"
msg_out_of_range: .asciz "page_free: address is outside the managed memory"

.section .bss
.balign 8
free_list:      .dword 0        # First free page, or 0
page_lock:      .dword 0        # 1 while a hart changes the list (step 52)
pages_free:     .dword 0        # How many pages are free now
pages_total:    .dword 0        # How many pages we manage
mem_start:      .dword 0        # Range of managed memory
mem_end:        .dword 0
