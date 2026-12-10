# =============================================================================
# proc.s - running programs in user mode
# =============================================================================
#
# Until now everything ran in SUPERVISOR mode: the kernel can do anything.
# A program runs in USER mode, where the CPU refuses:
#   - privileged instructions (reading or writing control registers, sret,
#     wfi...): they cause an "illegal instruction" exception;
#   - pages whose entry doesn't have the U bit: they cause a page fault.
# So a program can only touch its own memory, and it can only get anything
# else done by asking the kernel, with a SYSTEM CALL (the ecall instruction,
# see syscall.s).
#
# A program's memory (its "address space"), with its own page table:
#
#   0x00000000 - 0x3fffffff   devices   ┐ shared with the kernel's page
#   0x80000000 - 0xbfffffff   RAM       ┘ table, but WITHOUT the U bit
#
#   0x40000000                the program's file, loaded here (R W X U)
#        ...                  then the heap, which grows with sbrk (R W U)
#   0x7fffc000 - 0x7fffffff   the stack, 4 pages (R W U); the top 128 bytes
#                             hold the arguments typed after its name
#
# The kernel's pages are in the program's page table, so a trap doesn't need
# to switch page tables: the kernel's code is right there. The CPU just won't
# let user mode use them.
#
# There is only one program at a time for now (multitasking is step 8): the
# shell runs it and waits for it to finish.
# =============================================================================

.include "riscv.inc"
.include "trap.inc"

.equ PAGE_SIZE,     4096
.equ PTE_R,         1 << 1      # (Same values as in vm.s.)
.equ PTE_W,         1 << 2
.equ PTE_X,         1 << 3
.equ PTE_U,         1 << 4
.equ SATP_SV39,     8 << 60

.equ USER_BASE,     0x40000000  # Where programs are loaded
.equ USER_TOP,      0x80000000  # End of the program's part of memory
.equ STACK_PAGES,   4
.equ STACK_BOTTOM,  USER_TOP - STACK_PAGES * PAGE_SIZE
.equ HEAP_LIMIT,    0x60000000  # sbrk won't grow the heap past this
.equ ARGS_SIZE,     128         # Room for the arguments, at the top

.section .text
.global proc_run
.global proc_exit
.global proc_sbrk
.global check_user_range
.global kill_requested
.global proc_running

# -----------------------------------------------------------------------------
# proc_run: load a program from the disk and run it until it exits.
#   a0 = file name, a1 = arguments (a string)
#   returns a0 = the program's exit code (0 to 255),
#           or -1 if there's no such file, -2 if there isn't enough memory
#
# This function "returns twice", in a way: it enters the program and never
# comes back by itself. When the program exits (or is killed), proc_exit
# puts the stack back the way proc_run left it and returns in its place.
# -----------------------------------------------------------------------------
proc_run:
    addi    sp, sp, -112        # Save ra and ALL of s0-s11: proc_exit will
    sd      ra, 104(sp)         # restore them, and it can't know which ones
    sd      s0, 96(sp)          # our caller was using.
    sd      s1, 88(sp)
    sd      s2, 80(sp)
    sd      s3, 72(sp)
    sd      s4, 64(sp)
    sd      s5, 56(sp)
    sd      s6, 48(sp)
    sd      s7, 40(sp)
    sd      s8, 32(sp)
    sd      s9, 24(sp)
    sd      s10, 16(sp)
    sd      s11, 8(sp)
    mv      s0, a0              # s0 = name
    mv      s1, a1              # s1 = arguments

    # --- 1. Does the file exist, and how big is it? ---
    li      a1, 0               # Copy nothing: we only want the size.
    li      a2, 0
    call    fs_read
    bltz    a0, .Lrun_not_found
    mv      s2, a0              # s2 = size

    # --- 2. A root table: a copy of the kernel's ---
    call    page_alloc
    beqz    a0, .Lrun_no_memory
    mv      s3, a0              # s3 = the program's root table
    la      t0, kernel_pagetable
    ld      t0, 0(t0)
    li      t1, 0
    li      t2, PAGE_SIZE
1:  add     t3, t0, t1          # Copy the 512 entries. The kernel's entry 1
    ld      t4, 0(t3)           # is empty: that's where the program goes.
    add     t3, s3, t1
    sd      t4, 0(t3)
    addi    t1, t1, 8
    blt     t1, t2, 1b

    # --- 3. Pages for the program's file, rounded up, at least one ---
    li      t0, PAGE_SIZE - 1
    add     s4, s2, t0
    srli    s4, s4, 12
    slli    s4, s4, 12
    bnez    s4, 2f
    li      s4, PAGE_SIZE
2:  li      t0, USER_BASE
    add     s4, s4, t0          # s4 = end of those pages
    li      s5, USER_BASE       # s5 = page to map
3:  bgeu    s5, s4, 4f
    mv      a0, s3
    mv      a1, s5
    li      a2, PTE_R | PTE_W | PTE_X | PTE_U
    call    vm_map_page
    bnez    a0, .Lrun_free
    li      t0, PAGE_SIZE
    add     s5, s5, t0
    j       3b

    # --- 4. Pages for the stack ---
4:  li      s5, STACK_BOTTOM
    li      s6, USER_TOP
5:  bgeu    s5, s6, 6f
    mv      a0, s3
    mv      a1, s5
    li      a2, PTE_R | PTE_W | PTE_U
    call    vm_map_page
    bnez    a0, .Lrun_free
    li      t0, PAGE_SIZE
    add     s5, s5, t0
    j       5b

    # --- 5. Switch to the program's page table ---
6:  la      t0, proc_pagetable
    sd      s3, 0(t0)
    la      t0, proc_brk        # The heap starts right after the program.
    sd      s4, 0(t0)
    la      t0, proc_mapped_end
    sd      s4, 0(t0)
    srli    t0, s3, 12
    li      t1, SATP_SV39
    or      t0, t0, t1
    csrw    satp, t0
    sfence.vma zero, zero

    # --- 6. Load the file at USER_BASE, copy the arguments to the top ---
    # (The kernel can write to pages marked U because sstatus.SUM is on.)
    mv      a0, s0
    li      a1, USER_BASE
    mv      a2, s2
    call    fs_read
    li      t0, USER_TOP - ARGS_SIZE
    li      t2, ARGS_SIZE - 1   # At most 127 characters, then the 0.
7:  lbu     t1, 0(s1)
    beqz    t1, 8f
    beqz    t2, 8f
    sb      t1, 0(t0)
    addi    t0, t0, 1
    addi    s1, s1, 1
    addi    t2, t2, -1
    j       7b
8:  sb      zero, 0(t0)

    la      t0, kill_requested
    sd      zero, 0(t0)
    la      t0, proc_running
    li      t1, 1
    sd      t1, 0(t0)
    la      t0, kernel_sp       # Where proc_exit will find our saved
    sd      sp, 0(t0)           # registers.

    # --- 7. Enter the program: build a trap frame, and "return" to it ---
    li      t0, SSTATUS_SIE     # No interrupts while we set this up.
    csrc    sstatus, t0
    addi    sp, sp, -FRAME_SIZE
    mv      t0, sp              # All registers start at 0...
    addi    t1, sp, FRAME_SIZE
9:  sd      zero, 0(t0)
    addi    t0, t0, 8
    bltu    t0, t1, 9b
    li      t0, USER_BASE       # ...except: sepc = the program's first
    sd      t0, F_SEPC(sp)      # instruction,
    li      t0, USER_TOP - ARGS_SIZE
    sd      t0, F_SP(sp)        # sp = just below the arguments,
    sd      t0, F_A0(sp)        # a0 = the address of the arguments,
    csrr    t0, sstatus         # and sstatus with SPP = 0 (sret goes to user
    li      t1, ~SSTATUS_SPP    # mode) and SPIE = 1 (interrupts on there).
    and     t0, t0, t1
    ori     t0, t0, SSTATUS_SPIE
    sd      t0, F_SSTATUS(sp)
    j       trap_return

.Lrun_free:                     # Out of memory halfway: undo it all.
    mv      a0, s3
    call    vm_free_user
.Lrun_no_memory:
    li      a0, -2
    j       .Lrun_return
.Lrun_not_found:
    li      a0, -1
.Lrun_return:
    ld      ra, 104(sp)
    ld      s0, 96(sp)
    ld      s1, 88(sp)
    ld      s2, 80(sp)
    ld      s3, 72(sp)
    ld      s4, 64(sp)
    ld      s5, 56(sp)
    ld      s6, 48(sp)
    ld      s7, 40(sp)
    ld      s8, 32(sp)
    ld      s9, 24(sp)
    ld      s10, 16(sp)
    ld      s11, 8(sp)
    addi    sp, sp, 112
    ret

# -----------------------------------------------------------------------------
# proc_exit: end the running program, free its memory, and return from
# proc_run with its exit code.
#   a0 = exit code
# Called from the trap handler (exit system call, crash, Ctrl-C). Never
# returns to its caller: whatever is on the stack below proc_run's saved
# registers (the trap frame, the handler's own registers) is thrown away.
# -----------------------------------------------------------------------------
proc_exit:
    mv      s0, a0              # (s0 is restored from proc_run's save below.)
    li      t0, SSTATUS_SIE
    csrc    sstatus, t0

    la      t0, kernel_pagetable    # Back to the kernel's page table, so we
    ld      t0, 0(t0)               # aren't using the one we're freeing.
    srli    t0, t0, 12
    li      t1, SATP_SV39
    or      t0, t0, t1
    csrw    satp, t0
    sfence.vma zero, zero

    la      t0, proc_pagetable
    ld      a0, 0(t0)
    sd      zero, 0(t0)
    call    vm_free_user
    la      t0, proc_running
    sd      zero, 0(t0)
    la      t0, kill_requested
    sd      zero, 0(t0)
    csrw    sscratch, zero      # The kernel runs: sscratch = 0.

    andi    a0, s0, 255         # The return value of proc_run.
    la      t0, kernel_sp       # Jump back to proc_run's stack...
    ld      sp, 0(t0)
    ld      ra, 104(sp)         # ...and finish it the way it would have.
    ld      s0, 96(sp)
    ld      s1, 88(sp)
    ld      s2, 80(sp)
    ld      s3, 72(sp)
    ld      s4, 64(sp)
    ld      s5, 56(sp)
    ld      s6, 48(sp)
    ld      s7, 40(sp)
    ld      s8, 32(sp)
    ld      s9, 24(sp)
    ld      s10, 16(sp)
    ld      s11, 8(sp)
    addi    sp, sp, 112
    li      t0, SSTATUS_SIE     # Interrupts back on.
    csrs    sstatus, t0
    ret                         # To proc_run's caller (the shell).

# -----------------------------------------------------------------------------
# proc_sbrk: grow the program's heap.
#   a0 = number of bytes to add
#   returns a0 = the start of the new bytes (the old end of the heap),
#           or -1 if that's too much
# -----------------------------------------------------------------------------
proc_sbrk:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    la      t0, proc_brk
    ld      s0, 0(t0)           # s0 = old end
    add     s1, s0, a0          # s1 = new end
    bltu    s1, s0, .Lsbrk_fail # Wrapped around (or a negative size).
    li      t0, HEAP_LIMIT
    bgtu    s1, t0, .Lsbrk_fail
    la      t0, proc_mapped_end
    ld      s2, 0(t0)           # s2 = end of the pages mapped so far
1:  bgeu    s2, s1, 2f          # Map pages until they cover the new end.
    la      t0, proc_pagetable
    ld      a0, 0(t0)
    mv      a1, s2
    li      a2, PTE_R | PTE_W | PTE_U
    call    vm_map_page
    bnez    a0, .Lsbrk_fail     # (Pages mapped so far stay; freed at exit.)
    li      t0, PAGE_SIZE
    add     s2, s2, t0
    la      t0, proc_mapped_end
    sd      s2, 0(t0)
    j       1b
2:  sfence.vma zero, zero       # Forget any cached "not mapped" answers.
    la      t0, proc_brk
    sd      s1, 0(t0)
    mv      a0, s0
    j       3f
.Lsbrk_fail:
    li      a0, -1
3:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# check_user_range: is this memory the program's own?
#   a0 = address, a1 = length
#   returns a0 = 1 if all of it is in the program's file+heap or its stack
#           (or if the length is 0: then nothing will be touched), 0 if not
#
# The CPU protects the kernel from a program's own loads and stores. But
# when a program passes an address to a system call, it's the KERNEL that
# reads or writes there, and the kernel may touch any page. Without this
# check, "please print what's at <kernel address>" would leak kernel
# memory, and "please read a file into <kernel address>" would overwrite it.
# -----------------------------------------------------------------------------
check_user_range:
    beqz    a1, 2f              # Nothing at all: fine, wherever it is.
    add     t0, a0, a1          # t0 = end
    bltu    t0, a0, 1f          # Wrapped around: certainly not OK.
    li      t1, USER_BASE
    bltu    a0, t1, 1f
    la      t2, proc_brk        # Inside the program and its heap?
    ld      t2, 0(t2)
    bleu    t0, t2, 2f
    li      t1, STACK_BOTTOM    # Inside the stack?
    bltu    a0, t1, 1f
    li      t1, USER_TOP
    bgtu    t0, t1, 1f
2:  li      a0, 1
    ret
1:  li      a0, 0
    ret

.section .bss
.balign 8
proc_pagetable:  .dword 0       # The running program's root table
proc_brk:        .dword 0       # End of its heap
proc_mapped_end: .dword 0       # End of the heap's pages (brk rounded up)
kernel_sp:       .dword 0       # sp inside proc_run, for proc_exit
proc_running:    .dword 0       # 1 while a program runs
kill_requested:  .dword 0       # Set by Ctrl-C (see console.s)
