# =============================================================================
# proc.s - processes: running programs, several at a time
# =============================================================================
#
# A PROCESS is a running program: its memory (its own page table), its
# registers, its kernel stack, and its state. The PROCESS TABLE has a slot
# per process. Slot 0 is the shell: it isn't a user program, it's a
# "kernel thread", but it takes turns with the programs in the same way.
#
# A program's memory (its "address space"), with its own page table:
#
#   0x00000000 - 0x3fffffff   devices   ┐ shared with the kernel's page
#   0x80000000 - 0xbfffffff   RAM       ┘ table, but WITHOUT the U bit
#
#   0x40000000                the program's file (R W X U): its pages are
#                             read from the disk when the program touches
#                             them (step 74: fault.hob)
#        ...                  then the heap, which grows with sbrk (R W U)
#   0x7f800000 - 0x7fffffff   the stack, 8 MiB at most (R W U): only its top
#                             page at first, whose last 128 bytes hold the
#                             arguments typed after its name. The others
#                             are mapped when the program touches them
#                             (step 73: fault.hob).
#
# TAKING TURNS. Each hart (processor core) runs one process at a time.
# The others wait, either READY (they could run, it's not their turn) or
# SLEEPING (waiting for something: a key, a moment in time, a program to
# finish). Each hart's scheduler picks the next READY process that no
# other hart runs, and switches to it:
#
#   - when the running one goes to sleep (it has nothing to do);
#   - at each timer tick, if it's a program running in user mode: it has
#     had its 1/100 s, it goes back in line ("preemption"). A program can't
#     keep the processor, even if it never calls the kernel.
#
# The KERNEL itself is never preempted: kernel code (the shell, a system
# call) runs until it chooses to sleep. And since step 48, a hart runs
# kernel code only while it holds the BIG KERNEL LOCK (harts.s): one hart
# at a time. So two pieces of kernel code never run "at the same time", and
# the disk driver and the file system don't need any protection against
# that. Simple, at the price of a little reactivity, and of harts waiting
# for each other at the kernel's door (old Linux versions did the same).
# (Except where it sleeps: since step 51 a process sleeps while the disk
# works, so the file system has a lock of its own, which it keeps while it
# sleeps: fs_lock, fs.s.)
# =============================================================================

.include "riscv.inc"
.include "trap.inc"
.include "hart.inc"
.include "share.inc"            # Shares.SIZE: hobc -k writes it (step 98)
.include "debug.inc"            # Debugs.SIZE (step 153)

.equ PAGE_SIZE,     4096
.equ PTE_R,         1 << 1      # (Same values as in vm.s.)
.equ PTE_W,         1 << 2
.equ PTE_X,         1 << 3
.equ PTE_U,         1 << 4
.equ SATP_SV39,     8 << 60

.equ USER_BASE,     0x40000000  # Where programs are loaded
.equ USER_TOP,      0x80000000  # End of the program's part of memory
.equ STACK_MAX,     8 << 20     # 8 MiB at most (as fault.hob): 256 KiB
                                # until step 73, all mapped at the start
.equ STACK_BOTTOM,  USER_TOP - STACK_MAX
.equ HEAP_LIMIT,    0x60000000  # sbrk won't grow the heap past this
.equ ARGS_SIZE,     1024        # Room for the arguments, at the top
                                # (128 until step 183: wildcards)

# --- The process table ----------------------------------------------------------
.equ MAX_PROCS,     32          # Slot 0 (the shell) + 31 programs (7
                                # until step 104)

# One slot (offsets):
.equ P_STATE,       0           # UNUSED, READY, SLEEPING or ZOMBIE
.equ P_PID,         8           # Process ID: a number that's never reused
.equ P_KILLED,      16          # 1 = stop it at the next chance
.equ P_CHAN,        24          # What it's sleeping on (see sleep)
.equ P_WAKE,        32          # Wake up at this time, if not 0 (time counter)
.equ P_SATP,        40          # Value of satp for its page table
.equ P_PAGETABLE,   48          # Its root table
.equ P_KSTACK,      56          # Its kernel stack (one page)
.equ P_BRK,         64          # End of its heap
.equ P_MAPPED,      72          # End of its heap's pages (brk rounded up)
.equ P_EXIT,        80          # Exit code, once it's a zombie
.equ P_DETACHED,    88          # 1 = background: nobody waits for it;
                                # 2 = the same, and its end isn't announced
.equ P_NAME,        96          # Program name, 24 bytes
.equ P_GROUP,       120         # Its group (step 37): the programs of a
                                # pipe, "ls | wc", are one group
.equ P_CONTEXT,     128         # Saved registers, while it's switched out
.equ P_CWD,         256         # Its current folder, 128 bytes: "/src", or
                                # "" for the root (step 29; see fs.s)
.equ CWD_SIZE,      128
.equ P_PARENT,      384         # Who started it (step 43): its PID
.equ P_CATCH,       392         # 1 = Ctrl-C doesn't stop it: it reads it,
                                # as a key (step 45: a shell)
.equ P_HART,        400         # The hart running it (its record), or 0
                                # (step 48)
.equ P_FREGS,       408         # Its f0-f31 and fcsr, while it's switched
                                # out (step 72): 33 * 8 bytes
.equ P_EXE,         672         # Its file (step 74): the first block of its
                                # chain on the disk (0: empty, or none)
.equ P_EXE_SIZE,    680         # ... its size, when the program started
.equ P_EXE_KEPT,    688         # 1: the file changed since (or is gone),
                                # its blocks are kept for the program
                                # (fault.hob reads its pages there)
.equ P_FORKED,      696         # 1: it forked, or was forked (step 87):
                                # its COW pages aren't all its file's
.equ P_CODE,        704         # Where its code starts (step 88): from
                                # there on, its file is read-only. 0: none
.equ P_FILES,       712         # Its file descriptors (step 35): 32 since
                                # step 104 (8, then 16 at step 99), each
                                # the address of an open File, or 0
.equ P_HEAP,        968         # Where its heap starts (step 135: sbrk
                                # gives back down to there, no further)
.equ P_CPU,         976         # Its time on the harts, in all (step
                                # 148): time counter's units
.equ P_NICE,        984         # How nice it is to the others (step
                                # 149): 0 to NICE_MOST. With others
                                # ready, it lets this many turns go by
                                # before it takes one
.equ P_SKIP,        992         # ... turns it still lets go by
.equ P_USER,        1000        # Whose it is (step 205): a user's number,
                                # 0 for root. As its parent's
.equ PROC_SIZE,     1008
.equ NICE_MOST,     9

# The saved registers ("context"), inside the slot:
.equ C_RA,          0
.equ C_SP,          8
.equ C_S0,          16          # s0..s11 follow, 8 bytes each
.equ CONTEXT_SIZE,  112

# States:
.equ UNUSED,        0           # Free slot
.equ READY,         1           # Can run (or is running)
.equ SLEEPING,      2           # Waiting for something
.equ ZOMBIE,        3           # Finished; its slot holds the exit code

.equ DETACHED,      1           # P_DETACHED's values
.equ DETACHED_QUIET, 2
.equ ERR_NO_CHILD,  21          # wait: not one of the caller's programs
.equ ERR_NO_MEMORY, 14          # fork: (as std.hob)
.equ ERR_TOO_MANY_PROGRAMS, 22
.equ ERR_NOT_FOREGROUND, 23    # (as spawn.hob)
.equ ERR_NOT_ALLOWED, 29        # (step 205: only root may)

.equ CHAN_TIMER,    1           # "Sleeping until P_WAKE" (not an address)
.equ NAME_SIZE,     24

.section .text
.global proc_init
.global proc_spawn
.global proc_nice
.global proc_fork
.global proc_wait
.global proc_wait_child
.global proc_group
.global proc_child_group
.global proc_kill_child
.global proc_catch_ctrl_c
.global proc_exit
.global proc_kill
.global proc_kill_foreground
.global proc_set_foreground
.global proc_give_foreground
.global proc_user
.global proc_set_user
.global proc_set_group
.global sleep_unless_killed
.global proc_is_foreground
.global proc_foreground
.global proc_pid
.global proc_pagetable
.global proc_number
.global share_table
.global proc_exe
.global exe_keeps
.global proc_kept
.global proc_slot
.global proc_code
.global proc_set_code
.global check_user_write
.global proc_files
.global proc_killed
.global proc_print_current
.global proc_list
.global proc_entries
.global hart_entries
.global proc_sbrk
.global proc_cwd
.global proc_sleep_ms
.global check_user_range
.global yield
.global sleep
.global sleep_until
.global wakeup
.global proc_poll_channel
.global hart_scheduler
.global proc_print_slot
.global proc_slot_of
.global proc_unshared
.global debug_table_address
.global code_written

# -----------------------------------------------------------------------------
# proc_init: make the code running now (the boot code, soon the shell) the
# process in slot 0.
# -----------------------------------------------------------------------------
proc_init:
    la      t0, proc_table
    li      t1, READY
    sd      t1, P_STATE(t0)
    sd      zero, P_PID(t0)     # The shell is PID 0.
    la      t1, kernel_pagetable
    ld      t1, 0(t1)
    srli    t1, t1, 12
    li      t2, SATP_SV39
    or      t1, t1, t2
    sd      t1, P_SATP(t0)      # It uses the kernel's page table,
    sd      zero, P_KSTACK(t0)  # and the boot stack (never freed).
    la      t1, shell_name
    addi    t2, t0, P_NAME
1:  lbu     t3, 0(t1)
    sb      t3, 0(t2)
    addi    t1, t1, 1
    addi    t2, t2, 1
    bnez    t3, 1b
    sd      t0, H_PROC(tp)      # It runs on this hart (the boot hart).
    sd      tp, P_HART(t0)
    la      t1, next_pid
    li      t2, 1
    sd      t2, 0(t1)
    ret

# -----------------------------------------------------------------------------
# proc_spawn: create a process for a program on the disk. It doesn't run
# yet: it's READY, and it gets its turn when the caller sleeps.
#   a0 = file name, a1 = arguments (a string),
#   a2 = 1 for a background process (nobody will wait for it), 0 if not
#        (2: the same as 1, but its end isn't announced: step 43)
#   returns a0 = its PID, or -1 if there's no such file, -2 if there isn't
#   enough memory, -3 if the process table is full
#
# All of it with the file system's lock held (step 51): reading the file,
# it may sleep, waiting for the disk. Its slot stays UNUSED until the end,
# so another proc_spawn, meanwhile, would pick the same: it waits for the
# lock first.
# -----------------------------------------------------------------------------
proc_spawn:
    la      t6, locked_spawn
    j       fs_locked

locked_spawn:
    addi    sp, sp, -112
    sd      ra, 72(sp)
    sd      s0, 64(sp)
    sd      s1, 56(sp)
    sd      s2, 48(sp)
    sd      s3, 40(sp)
    sd      s4, 32(sp)
    sd      s5, 24(sp)
    sd      s6, 16(sp)
    sd      s7, 8(sp)           # 80(sp): 24 bytes for the file's name
    mv      s0, a0              # s0 = name
    mv      s1, a1              # s1 = arguments
    mv      s2, a2              # s2 = background?

    # --- 1. A free slot ---
    la      s3, proc_table
    li      t1, PROC_SIZE * MAX_PROCS
    add     t1, s3, t1
1:  ld      t0, P_STATE(s3)
    beqz    t0, 2f              # UNUSED
    addi    s3, s3, PROC_SIZE
    bltu    s3, t1, 1b
    li      a0, -3
    j       .Lspawn_return
2:                              # s3 = the slot. It stays UNUSED until the
                                # end, so the scheduler ignores it meanwhile.
    # --- 2. Does the file exist? How big is it, where is it? ---
    # Its first block and its size: since step 74, its pages are read
    # when the program touches them (fault.hob), from there.
    mv      a0, s0
    li      a1, 0               # (Don't create it.)
    addi    a2, sp, 80          # (Its name: not needed.)
    call    fs_open_entry
    bnez    a0, .Lspawn_not_found
    mv      s4, a2              # s4 = size
    sd      a1, P_EXE(s3)
    sd      a2, P_EXE_SIZE(s3)
    sd      zero, P_EXE_KEPT(s3)
    sd      zero, P_FORKED(s3)
    sd      zero, P_CODE(s3)    # (Its first page will say: fault.hob.)

    # --- 3. A kernel stack, and a root table copied from the kernel's ---
    call    page_alloc
    beqz    a0, .Lspawn_no_memory
    sd      a0, P_KSTACK(s3)
    call    page_alloc
    beqz    a0, .Lspawn_free_stack
    mv      s5, a0              # s5 = the program's root table
    la      t0, kernel_pagetable
    ld      t0, 0(t0)
    li      t1, 0
    li      t2, PAGE_SIZE
3:  add     t3, t0, t1          # Copy the 512 entries. The kernel's entry 1
    ld      t4, 0(t3)           # is empty: that's where the program goes.
    add     t3, s5, t1
    sd      t4, 0(t3)
    addi    t1, t1, 8
    blt     t1, t2, 3b

    # --- 4. Room for the program's file, rounded up, at least a page ---
    # None of it is mapped (step 74): the pages come at the first touch.
    li      t0, PAGE_SIZE - 1
    add     s6, s4, t0
    srli    s6, s6, 12
    slli    s6, s6, 12
    bnez    s6, 4f
    li      s6, PAGE_SIZE
4:  li      t0, USER_BASE
    add     s6, s6, t0          # s6 = end of that room: the heap's start

    # --- 5. The stack's top page, for the arguments ---
    # The others come when the program touches them (step 73: fault.hob).
6:  mv      a0, s5
    li      a1, USER_TOP - PAGE_SIZE
    li      a2, PTE_R | PTE_W | PTE_U
    call    vm_map_page
    bnez    a0, .Lspawn_free_all

    # --- 6. Fill in the slot ---
8:  sd      s5, P_PAGETABLE(s3)
    srli    t0, s5, 12
    li      t1, SATP_SV39
    or      t0, t0, t1
    sd      t0, P_SATP(s3)
    sd      s6, P_BRK(s3)       # The heap starts right after the program.
    sd      s6, P_MAPPED(s3)
    sd      s6, P_HEAP(s3)
    sd      zero, P_KILLED(s3)
    sd      zero, P_CHAN(s3)
    sd      zero, P_EXIT(s3)
    sd      zero, P_CPU(s3)     # (step 148)
    sd      s2, P_DETACHED(s3)
    ld      t0, H_PROC(tp)      # Its parent: whoever starts it (the shell,
                                # or a program: step 43).
    ld      t1, P_NICE(t0)      # As nice as its parent (step 149).
    sd      t1, P_NICE(s3)
    sd      zero, P_SKIP(s3)
    ld      t1, P_USER(t0)      # And its parent's user's (step 205).
    sd      t1, P_USER(s3)
    ld      t0, P_PID(t0)
    sd      t0, P_PARENT(s3)
    sd      zero, P_CATCH(s3)
    mv      t0, s0              # The name: what follows the path's last
    li      t1, '/'             # "/", if any ("src/hello" -> "hello").
    mv      t3, s0              # A file's name has 47 characters at most
9:  lbu     t2, 0(t0)           # since step 137: a process's, 23. Cut.
    addi    t0, t0, 1
    bne     t2, t1, 13f
    mv      t3, t0
13: bnez    t2, 9b
    addi    t1, s3, P_NAME
    addi    t4, t1, NAME_SIZE - 1   # (t4 = where the zero goes, at most)
9:  lbu     t2, 0(t3)
    sb      t2, 0(t1)
    addi    t3, t3, 1
    addi    t1, t1, 1
    beqz    t2, 14f
    bltu    t1, t4, 9b
    sb      zero, 0(t1)
14:
    call    proc_cwd            # The current folder: the shell's.
    addi    t1, s3, P_CWD
9:  lbu     t2, 0(a0)
    sb      t2, 0(t1)
    addi    a0, a0, 1
    addi    t1, t1, 1
    bnez    t2, 9b
    la      a0, file_table      # Its file descriptors: as the shell
    addi    a1, s3, P_FILES     # prepared them (step 35; file.hob).
    call    file_inherit

    # --- 7. The arguments ---
    # They go to the program's addresses, which only exist in ITS page
    # table: switch to it for a moment. (The kernel is mapped in it too, so
    # we keep running. And the kernel can write to pages marked U because
    # sstatus.SUM is on.) Until step 74, the file was read here, whole.
    ld      t0, P_SATP(s3)
    csrw    satp, t0
    sfence.vma zero, zero
    li      t0, USER_TOP - ARGS_SIZE
    li      t2, ARGS_SIZE - 1   # At most 1023 characters, then the 0.
10: lbu     t1, 0(s1)
    beqz    t1, 11f
    beqz    t2, 11f
    sb      t1, 0(t0)
    addi    t0, t0, 1
    addi    s1, s1, 1
    addi    t2, t2, -1
    j       10b
11: sb      zero, 0(t0)
    ld      t0, H_PROC(tp)      # Back to our own page table.
    ld      t0, P_SATP(t0)
    csrw    satp, t0
    sfence.vma zero, zero

    # --- 8. A trap frame at the top of its kernel stack ---
    # As if the program had been interrupted just before its first
    # instruction: "returning" from that trap will start it.
    ld      t0, P_KSTACK(s3)
    li      t1, PAGE_SIZE - FRAME_SIZE
    add     s7, t0, t1          # s7 = the frame
    mv      t0, s7              # All registers start at 0...
    addi    t1, s7, FRAME_SIZE
12: sd      zero, 0(t0)
    addi    t0, t0, 8
    bltu    t0, t1, 12b
    li      t0, USER_BASE       # ...except: sepc = the program's first
    sd      t0, F_SEPC(s7)      # instruction,
    li      t0, USER_TOP - ARGS_SIZE
    sd      t0, F_SP(s7)        # sp = just below the arguments,
    sd      t0, F_A0(s7)        # a0 = the address of the arguments,
    csrr    t0, sstatus         # and sstatus with SPP = 0 (sret goes to user
    li      t1, ~(SSTATUS_SPP | SSTATUS_SIE)    # mode) and SPIE = 1
    and     t0, t0, t1                          # (interrupts on there).
    ori     t0, t0, SSTATUS_SPIE                # (And FS on, as it is
    sd      t0, F_SSTATUS(s7)                   # for us: floats, step 72.)
    addi    t0, s3, P_FREGS     # Its floating-point registers: 0 too
    addi    t1, t0, 33 * 8      # (proc_first_run loads them).
14: sd      zero, 0(t0)
    addi    t0, t0, 8
    bltu    t0, t1, 14b

    # --- 9. A context, for the first switch to it ---
    # schedule() will "resume" it in proc_first_run, with sp = the frame.
    addi    t0, s3, P_CONTEXT
    addi    t1, t0, CONTEXT_SIZE
13: sd      zero, 0(t0)
    addi    t0, t0, 8
    bltu    t0, t1, 13b
    la      t0, proc_first_run
    sd      t0, P_CONTEXT + C_RA(s3)
    sd      s7, P_CONTEXT + C_SP(s3)

    # --- 10. A PID, and it's ready ---
    la      t0, next_pid
    ld      a0, 0(t0)
    addi    t1, a0, 1
    sd      t1, 0(t0)
    sd      a0, P_PID(s3)
    la      t0, spawn_group     # Its group: the one proc_set_group gave,
    ld      t0, 0(t0)           # else its own, numbered as its PID.
    bnez    t0, 14f
    mv      t0, a0
14: sd      t0, P_GROUP(s3)
    li      t0, READY
    sd      t0, P_STATE(s3)
    call    harts_nudge         # An idle hart can start it (step 48).
    j       .Lspawn_return

.Lspawn_free_all:               # Out of memory halfway: undo it all.
    mv      a0, s5
    call    vm_free_user
.Lspawn_free_stack:
    ld      a0, P_KSTACK(s3)
    call    page_free
    sd      zero, P_KSTACK(s3)
.Lspawn_no_memory:
    li      a0, -2
    j       .Lspawn_return
.Lspawn_not_found:
    li      a0, -1
.Lspawn_return:
    ld      ra, 72(sp)
    ld      s0, 64(sp)
    ld      s1, 56(sp)
    ld      s2, 48(sp)
    ld      s3, 40(sp)
    ld      s4, 32(sp)
    ld      s5, 24(sp)
    ld      s6, 16(sp)
    ld      s7, 8(sp)
    addi    sp, sp, 112
    ret

# -----------------------------------------------------------------------------
# proc_fork: the fork system call (step 87): a new process, the running
# program's CHILD, that's a copy of it. Not a program from the disk: this
# one, as it is now, its memory, its registers, its descriptors. Both
# return from the same system call: the parent with the child's PID, the
# child with 0. That's how each knows which it is.
#   returns a0 = the child's PID, or -ERR_TOO_MANY_PROGRAMS, -ERR_NO_MEMORY
#
# Its memory isn't copied: fork_pages (fault.hob) gives it the same pages,
# copy on write, in both. Most children write few of them.
#
# With the file system's lock, like proc_spawn: a proc_spawn sleeping on
# the disk holds a slot that's still UNUSED. (Waiting for the lock, we may
# sleep: schedule() keeps our float registers, and gives them back.)
# -----------------------------------------------------------------------------
proc_fork:
    la      t6, locked_fork
    j       fs_locked

locked_fork:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    ld      s0, H_PROC(tp)      # s0 = the parent: us

    # --- 1. A free slot ---
    la      s1, proc_table
    li      t1, PROC_SIZE * MAX_PROCS
    add     t1, s1, t1
1:  ld      t0, P_STATE(s1)
    beqz    t0, 2f              # UNUSED
    addi    s1, s1, PROC_SIZE
    bltu    s1, t1, 1b
    li      a0, -ERR_TOO_MANY_PROGRAMS
    j       .Lfork_return
2:                              # s1 = the child's slot

    # --- 2. A kernel stack, and a root table copied from the kernel's ---
    call    page_alloc
    beqz    a0, .Lfork_no_memory
    sd      a0, P_KSTACK(s1)
    call    page_alloc
    beqz    a0, .Lfork_free_stack
    mv      s2, a0              # s2 = the child's root table
    la      t0, kernel_pagetable
    ld      t0, 0(t0)
    li      t1, 0
    li      t2, PAGE_SIZE
3:  add     t3, t0, t1
    ld      t4, 0(t3)
    add     t3, s2, t1
    sd      t4, 0(t3)
    addi    t1, t1, 8
    blt     t1, t2, 3b

    # --- 3. The parent's pages, shared: copy on write ---
    li      t0, 1               # From now on, its COW pages may be pages
    sd      t0, P_FORKED(s0)    # it wrote: not its file's (proc_slot).
    ld      a0, P_PAGETABLE(s0)
    mv      a1, s2
    call    fork_pages          # (fault.hob)
    beqz    a0, .Lfork_free_all

    # --- 4. The slot: the parent's, mostly ---
    sd      s2, P_PAGETABLE(s1)
    srli    t0, s2, 12
    li      t1, SATP_SV39
    or      t0, t0, t1
    sd      t0, P_SATP(s1)
    ld      t0, P_BRK(s0)       # Its heap's end,
    sd      t0, P_BRK(s1)
    ld      t0, P_MAPPED(s0)
    sd      t0, P_MAPPED(s1)
    ld      t0, P_HEAP(s0)
    sd      t0, P_HEAP(s1)
    ld      t0, P_EXE(s0)       # the file it runs from (fault.hob reads
    sd      t0, P_EXE(s1)       # its pages there: those that neither
    ld      t0, P_EXE_SIZE(s0)  # has touched yet),
    sd      t0, P_EXE_SIZE(s1)
    ld      t0, P_EXE_KEPT(s0)
    sd      t0, P_EXE_KEPT(s1)
    ld      t0, P_CODE(s0)      # where its code starts (step 88),
    sd      t0, P_CODE(s1)
    ld      t0, P_GROUP(s0)     # its group: Ctrl-C stops both,
    sd      t0, P_GROUP(s1)
    ld      t0, P_CATCH(s0)     # and whether Ctrl-C is a key.
    sd      t0, P_CATCH(s1)
    li      t0, 0               # The name (24 bytes) and the current
4:  add     t1, s0, t0          # folder (128): 8 bytes at a time.
    ld      t2, P_NAME(t1)
    add     t1, s1, t0
    sd      t2, P_NAME(t1)
    addi    t0, t0, 8
    li      t1, NAME_SIZE
    blt     t0, t1, 4b
    li      t0, 0
4:  add     t1, s0, t0
    ld      t2, P_CWD(t1)
    add     t1, s1, t0
    sd      t2, P_CWD(t1)
    addi    t0, t0, 8
    li      t1, CWD_SIZE
    blt     t0, t1, 4b
    sd      zero, P_KILLED(s1)
    sd      zero, P_CHAN(s1)
    sd      zero, P_WAKE(s1)
    sd      zero, P_EXIT(s1)
    sd      zero, P_CPU(s1)     # (step 148)
    sd      zero, P_DETACHED(s1)    # The parent waits for it (or ends).
    ld      t0, P_NICE(s0)      # As nice as its parent (step 149).
    sd      t0, P_NICE(s1)
    sd      zero, P_SKIP(s1)
    ld      t0, P_USER(s0)      # And its parent's user's (step 205).
    sd      t0, P_USER(s1)
    ld      t0, P_PID(s0)
    sd      t0, P_PARENT(s1)
    li      t0, 1               # The child too.
    sd      t0, P_FORKED(s1)
    addi    a0, s0, P_FILES     # Its descriptors: the parent's.
    addi    a1, s1, P_FILES
    call    file_fork           # (file.hob)

    # --- 5. A trap frame: the parent's, but a0 = 0 ---
    # The parent's is at the top of its kernel stack: it's in this system
    # call. Its sepc is past the ecall already: both go on from there.
    ld      t0, P_KSTACK(s0)
    li      t1, PAGE_SIZE - FRAME_SIZE
    add     t0, t0, t1          # t0 = the parent's frame
    ld      s2, P_KSTACK(s1)
    add     s2, s2, t1          # s2 = the child's
    li      t1, 0
5:  add     t2, t0, t1
    ld      t3, 0(t2)
    add     t2, s2, t1
    sd      t3, 0(t2)
    addi    t1, t1, 8
    li      t2, FRAME_SIZE
    blt     t1, t2, 5b
    sd      zero, F_A0(s2)      # fork() -> 0, for the child.
    mv      a0, s1              # Its float registers: ours, still in the
    call    fregs_save          # processor (the kernel doesn't use them).

    # --- 6. A context: its first turn is a return from the system call ---
    addi    t0, s1, P_CONTEXT
    addi    t1, t0, CONTEXT_SIZE
6:  sd      zero, 0(t0)
    addi    t0, t0, 8
    bltu    t0, t1, 6b
    la      t0, proc_first_run
    sd      t0, P_CONTEXT + C_RA(s1)
    sd      s2, P_CONTEXT + C_SP(s1)

    # --- 7. A PID, and it's ready ---
    la      t0, next_pid
    ld      a0, 0(t0)
    addi    t1, a0, 1
    sd      t1, 0(t0)
    sd      a0, P_PID(s1)
    li      t0, READY
    sd      t0, P_STATE(s1)
    call    harts_nudge
    ld      a0, P_PID(s1)
    j       .Lfork_return

.Lfork_free_all:                # Out of memory halfway: undo it. (Our own
    mv      a0, s2              # pages stay COW: harmless. The first write
    call    vm_free_user        # to one finds nobody else has it.)
.Lfork_free_stack:
    ld      a0, P_KSTACK(s1)
    call    page_free
    sd      zero, P_KSTACK(s1)
.Lfork_no_memory:
    li      a0, -ERR_NO_MEMORY
.Lfork_return:
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

# A new process starts here, on its first turn, with sp = its trap frame.
# Its floating-point registers first: 0 (step 72). Then, if it's debugged
# (step 153), it stops before its first instruction (debug.hob): it may
# sleep there, its registers all saved.
proc_first_run:
    ld      a0, H_PROC(tp)
    call    fregs_load
    mv      a0, sp
    call    debug_first_run
    j       trap_return

# -----------------------------------------------------------------------------
# fregs_save, fregs_load: a0 = a process's slot. Save the floating-point
# registers, f0-f31 and fcsr (its rounding mode and flags), in its P_FREGS,
# or load them from there (step 72).
#
# The kernel doesn't use them: from a program's trap to its schedule(), they
# still hold its values. So schedule() saves them before the next process
# runs, and loads them back when it's the program's turn again: maybe on
# another hart, whose registers held someone else's.
# -----------------------------------------------------------------------------
fregs_save:
    fsd     f0, P_FREGS + 0*8(a0)
    fsd     f1, P_FREGS + 1*8(a0)
    fsd     f2, P_FREGS + 2*8(a0)
    fsd     f3, P_FREGS + 3*8(a0)
    fsd     f4, P_FREGS + 4*8(a0)
    fsd     f5, P_FREGS + 5*8(a0)
    fsd     f6, P_FREGS + 6*8(a0)
    fsd     f7, P_FREGS + 7*8(a0)
    fsd     f8, P_FREGS + 8*8(a0)
    fsd     f9, P_FREGS + 9*8(a0)
    fsd     f10, P_FREGS + 10*8(a0)
    fsd     f11, P_FREGS + 11*8(a0)
    fsd     f12, P_FREGS + 12*8(a0)
    fsd     f13, P_FREGS + 13*8(a0)
    fsd     f14, P_FREGS + 14*8(a0)
    fsd     f15, P_FREGS + 15*8(a0)
    fsd     f16, P_FREGS + 16*8(a0)
    fsd     f17, P_FREGS + 17*8(a0)
    fsd     f18, P_FREGS + 18*8(a0)
    fsd     f19, P_FREGS + 19*8(a0)
    fsd     f20, P_FREGS + 20*8(a0)
    fsd     f21, P_FREGS + 21*8(a0)
    fsd     f22, P_FREGS + 22*8(a0)
    fsd     f23, P_FREGS + 23*8(a0)
    fsd     f24, P_FREGS + 24*8(a0)
    fsd     f25, P_FREGS + 25*8(a0)
    fsd     f26, P_FREGS + 26*8(a0)
    fsd     f27, P_FREGS + 27*8(a0)
    fsd     f28, P_FREGS + 28*8(a0)
    fsd     f29, P_FREGS + 29*8(a0)
    fsd     f30, P_FREGS + 30*8(a0)
    fsd     f31, P_FREGS + 31*8(a0)
    csrr    t0, fcsr
    sd      t0, P_FREGS + 32*8(a0)
    ret

fregs_load:
    fld     f0, P_FREGS + 0*8(a0)
    fld     f1, P_FREGS + 1*8(a0)
    fld     f2, P_FREGS + 2*8(a0)
    fld     f3, P_FREGS + 3*8(a0)
    fld     f4, P_FREGS + 4*8(a0)
    fld     f5, P_FREGS + 5*8(a0)
    fld     f6, P_FREGS + 6*8(a0)
    fld     f7, P_FREGS + 7*8(a0)
    fld     f8, P_FREGS + 8*8(a0)
    fld     f9, P_FREGS + 9*8(a0)
    fld     f10, P_FREGS + 10*8(a0)
    fld     f11, P_FREGS + 11*8(a0)
    fld     f12, P_FREGS + 12*8(a0)
    fld     f13, P_FREGS + 13*8(a0)
    fld     f14, P_FREGS + 14*8(a0)
    fld     f15, P_FREGS + 15*8(a0)
    fld     f16, P_FREGS + 16*8(a0)
    fld     f17, P_FREGS + 17*8(a0)
    fld     f18, P_FREGS + 18*8(a0)
    fld     f19, P_FREGS + 19*8(a0)
    fld     f20, P_FREGS + 20*8(a0)
    fld     f21, P_FREGS + 21*8(a0)
    fld     f22, P_FREGS + 22*8(a0)
    fld     f23, P_FREGS + 23*8(a0)
    fld     f24, P_FREGS + 24*8(a0)
    fld     f25, P_FREGS + 25*8(a0)
    fld     f26, P_FREGS + 26*8(a0)
    fld     f27, P_FREGS + 27*8(a0)
    fld     f28, P_FREGS + 28*8(a0)
    fld     f29, P_FREGS + 29*8(a0)
    fld     f30, P_FREGS + 30*8(a0)
    fld     f31, P_FREGS + 31*8(a0)
    ld      t0, P_FREGS + 32*8(a0)
    csrw    fcsr, t0
    ret

# -----------------------------------------------------------------------------
# context_switch: save the running code's registers, and resume other code.
#   a0 = where to save ours, a1 = where to load the others from
#
# Only ra, sp and s0-s11 are saved: the calling convention lets any function
# destroy the other registers, so the caller of context_switch doesn't
# expect them to survive anyway. (A program's registers are all safe in its
# trap frame, on its kernel stack.)
#
# The trick: we load another ra and sp, so `ret` returns into another
# process, where IT called context_switch earlier. Each process sees a call
# that took a while to return.
# -----------------------------------------------------------------------------
context_switch:
    sd      ra, C_RA(a0)
    sd      sp, C_SP(a0)
    sd      s0, C_S0 + 0*8(a0)
    sd      s1, C_S0 + 1*8(a0)
    sd      s2, C_S0 + 2*8(a0)
    sd      s3, C_S0 + 3*8(a0)
    sd      s4, C_S0 + 4*8(a0)
    sd      s5, C_S0 + 5*8(a0)
    sd      s6, C_S0 + 6*8(a0)
    sd      s7, C_S0 + 7*8(a0)
    sd      s8, C_S0 + 8*8(a0)
    sd      s9, C_S0 + 9*8(a0)
    sd      s10, C_S0 + 10*8(a0)
    sd      s11, C_S0 + 11*8(a0)

    ld      ra, C_RA(a1)
    ld      sp, C_SP(a1)
    ld      s0, C_S0 + 0*8(a1)
    ld      s1, C_S0 + 1*8(a1)
    ld      s2, C_S0 + 2*8(a1)
    ld      s3, C_S0 + 3*8(a1)
    ld      s4, C_S0 + 4*8(a1)
    ld      s5, C_S0 + 5*8(a1)
    ld      s6, C_S0 + 6*8(a1)
    ld      s7, C_S0 + 7*8(a1)
    ld      s8, C_S0 + 8*8(a1)
    ld      s9, C_S0 + 9*8(a1)
    ld      s10, C_S0 + 10*8(a1)
    ld      s11, C_S0 + 11*8(a1)
    ret

# -----------------------------------------------------------------------------
# schedule: give the hart to its scheduler, which picks the next process
# (hart_scheduler, below). Returns when it's the caller's turn again: maybe
# on another hart (step 48)! tp then names that one: context_switch doesn't
# touch tp, which belongs to the hart, not to the process.
# Called with the kernel lock and interrupts off, and returns the same way.
# -----------------------------------------------------------------------------
schedule:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      t0, SSTATUS_SIE
    csrc    sstatus, t0
    csrr    t0, satp            # The page table we use now (see below).
    sd      t0, 0(sp)
    ld      a0, H_PROC(tp)      # Our floating-point registers (step 72).
    call    fregs_save
    ld      a0, H_PROC(tp)
    addi    a0, a0, P_CONTEXT
    addi    a1, tp, H_CONTEXT
    call    context_switch
    ld      a0, H_PROC(tp)      # (Perhaps on another hart: tp is its.)
    call    fregs_load
    ld      t0, 0(sp)           # Back to the page table we used. The hart
    csrr    t1, satp            # that runs us now gave us our own, P_SATP:
    beq     t0, t1, 1f          # proc_spawn may have been using the new
    csrw    satp, t0            # program's, loading it (step 51: it can
    sfence.vma zero, zero       # sleep in the middle, waiting for the disk).
1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# hart_scheduler: what each hart runs between two processes, on its own
# stack (step 48). It gives the hart to the next READY process that no hart
# runs yet, in turn ("round robin"), and gets it back when that process
# calls schedule. Never returns.
#
# Until step 47, schedule switched straight from one process to the next,
# on the stack of the one leaving. With several harts, that stack may be in
# use again before we're off it: the process we leave is READY, another
# hart could pick it and run on it. So a process gives its hart to the
# hart's scheduler, which marks it free to run elsewhere (P_HART = 0) only
# once it's off its stack. And all that with the kernel lock held: from
# the process's schedule to the next process, the lock passes along.
#
# If nobody can run, the hart is IDLE: it lets go of the kernel lock (so
# that the others can work), waits for an interrupt, takes the lock back,
# lets the interrupt be handled, and looks again.
#
# It also does some cleaning: background processes that finished (zombies
# nobody will wait for) get their kernel stack freed, once no hart runs on
# it.
# -----------------------------------------------------------------------------
hart_scheduler:
.Lsched_back:
    ld      s0, H_PROC(tp)      # A process just gave us the hart back?
    beqz    s0, .Lsched_scan
    sd      zero, P_HART(s0)    # It's off its stack: free to run anywhere.
    sd      zero, H_PROC(tp)
    rdtime  t0                  # Count the time it had us.
    ld      t1, H_START(tp)
    sub     t0, t0, t1
    ld      t1, P_CPU(s0)       # (Step 148: the process's time too.)
    add     t1, t1, t0
    sd      t1, P_CPU(s0)
    ld      t1, H_BUSY(tp)
    add     t1, t1, t0
    sd      t1, H_BUSY(tp)
    la      t0, kernel_pagetable    # Back to the kernel's page table: its
    ld      t0, 0(t0)               # own may be freed while we're idle
    srli    t0, t0, 12              # (when it ends, on another hart).
    li      t1, SATP_SV39
    or      t0, t0, t1
    csrw    satp, t0
    sfence.vma zero, zero

.Lsched_scan:
    rdtime  s3                  # s3 = now
    li      s5, 0               # s5 = a nice one passed over (step 149)
    la      t0, sched_last
    ld      s1, 0(t0)           # s1 = the slot given a turn last, by any hart
    li      s2, 1               # Look at slots s1+1, s1+2, ... wrapping
1:  li      t0, MAX_PROCS       # around, ending with s1 itself.
    bgt     s2, t0, .Lsched_idle
    add     t1, s1, s2
    remu    t1, t1, t0
    li      t0, PROC_SIZE
    mul     t1, t1, t0
    la      a0, proc_table
    add     a0, a0, t1          # a0 = the slot
    ld      t2, P_STATE(a0)

    li      t3, ZOMBIE          # A finished background process?
    bne     t2, t3, 2f
    ld      t3, P_HART(a0)      # (Still on its stack? Not yet.)
    bnez    t3, 4f
    ld      t3, P_DETACHED(a0)
    beqz    t3, 4f
    call    reap                # Free its kernel stack and its slot.
    j       4f

2:  li      t3, SLEEPING        # Sleeping with a deadline that has come?
    bne     t2, t3, 3f
    ld      t3, P_WAKE(a0)
    beqz    t3, 4f              # (0: no deadline.)
    bltu    s3, t3, 4f
    li      t2, READY           # Wake it up.
    sd      t2, P_STATE(a0)

3:  li      t3, READY           # Ready, and no hart runs it?
    bne     t2, t3, 4f
    ld      t3, P_HART(a0)
    bnez    t3, 4f
    ld      t3, P_SKIP(a0)      # Nice (step 149): it lets this turn go
    beqz    t3, .Lsched_found   # by, for the others. (If there are
    addi    t3, t3, -1          # none, it's the one: below.)
    sd      t3, P_SKIP(a0)
    bnez    s5, 4f
    mv      s5, a0
4:  addi    s2, s2, 1
    j       1b

.Lsched_idle:
    mv      a0, s5              # Nobody else: the nice one it passed
    bnez    a0, .Lsched_found   # over, after all.
    # Nobody to run. Say we're idle (harts_nudge will wake us when someone
    # gets ready), let go of the lock, and wait (hart_wait, harts.s). Then
    # take the lock back, turn interrupts on for a moment, to let the trap
    # handler deal with the one that woke us, and look again.
    #
    # First, forget the old nudges: from now on, one means "look again".
    # (Nobody nudges us before we say we're idle, and we hold the lock.)
    li      t0, SIP_SSIP
    csrc    sip, t0
    ld      t0, H_STATE(tp)     # Another hart than the boot hart doesn't
    li      t1, HART_BOOT       # need its timer to wait: only a nudge
    beq     t0, t1, 1f          # gives it work. (The boot hart's ticks
    li      t0, SIE_STIE        # still wake it up, to wake the sleepers
    csrc    sie, t0             # whose time has come: step 49.)
1:  ld      t0, H_ID(tp)
    li      t1, 1
    sll     s4, t1, t0          # s4 = our bit
    la      t0, idle_harts
    ld      t1, 0(t0)
    or      t1, t1, s4
    sd      t1, 0(t0)
    call    kernel_unlock
    call    hart_wait
    call    kernel_lock
    li      t0, SIE_STIE        # Our timer again (the tick that may have
    csrs    sie, t0             # come meanwhile: the window below).
    not     t2, s4              # Not idle, not nudged any more.
    la      t0, idle_harts
    ld      t1, 0(t0)
    and     t1, t1, t2
    sd      t1, 0(t0)
    la      t0, nudged_harts
    ld      t1, 0(t0)
    and     t1, t1, t2
    sd      t1, 0(t0)
    li      t0, SSTATUS_SIE
    csrs    sstatus, t0
    csrc    sstatus, t0
    j       .Lsched_scan

.Lsched_found:
    ld      t0, P_NICE(a0)      # Its next turns, after this one: as many
    sd      t0, P_SKIP(a0)      # go by first as it's nice (step 149).
    la      t0, proc_table      # Its turn: remember its slot, for the next
    sub     t1, a0, t0          # scan, on any hart.
    li      t2, PROC_SIZE
    divu    t1, t1, t2
    la      t0, sched_last
    sd      t1, 0(t0)
    sd      a0, H_PROC(tp)      # It's ours.
    sd      tp, P_HART(a0)
    ld      t0, H_TURNS(tp)
    addi    t0, t0, 1
    sd      t0, H_TURNS(tp)
    rdtime  t0
    sd      t0, H_START(tp)
    ld      t0, P_SATP(a0)      # Its page table. The kernel is mapped in
    csrw    satp, t0            # all of them, so we keep running.
    sfence.vma zero, zero
    addi    a1, a0, P_CONTEXT
    addi    a0, tp, H_CONTEXT
    call    context_switch      # Returns when it calls schedule.
    j       .Lsched_back

# reap: a0 = a zombie's slot. Free its kernel stack and the slot.
reap:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    ld      a0, P_KSTACK(s0)
    call    page_free
    sd      zero, P_KSTACK(s0)
    sd      zero, P_PID(s0)
    sd      zero, P_STATE(s0)   # UNUSED
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# yield: let the other READY processes have a turn. Called by the trap
# handler at each timer tick, when a program was running.
# -----------------------------------------------------------------------------
yield:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    harts_nudge         # An idle hart could take us (step 48).
    call    schedule            # We stay READY: we'll get another turn.
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# sleep: wait until someone calls wakeup with the same "channel".
#   a0 = the channel: any address that names what we're waiting for (the
#        keyboard buffer, a process slot...)
# sleep_until: the same, but the scheduler also wakes us at a deadline.
#   a0 = the channel, a1 = the deadline (a value of the time counter), or 0
#
# Call them with interrupts OFF, after checking that what you're waiting for
# hasn't happened yet. Otherwise the wakeup could come between your check
# and the sleep, and you'd sleep forever (the "lost wakeup" of step 2).
# Then check again after it returns: something else may have woken you.
# -----------------------------------------------------------------------------
sleep:
    li      a1, 0               # No deadline.
sleep_until:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    ld      s0, H_PROC(tp)
    sd      a0, P_CHAN(s0)
    sd      a1, P_WAKE(s0)
    li      t0, SLEEPING
    sd      t0, P_STATE(s0)
    call    schedule            # Someone else's turn, until we're READY.
    sd      zero, P_CHAN(s0)
    sd      zero, P_WAKE(s0)
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# wakeup: make every process sleeping on a channel READY.
#   a0 = the channel
# Safe to call from an interrupt handler: it just changes states (and
# nudges the idle harts, step 48).
# -----------------------------------------------------------------------------
wakeup:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      s0, 0               # s0 = 1 if we woke someone up
    la      t0, proc_table
    li      t1, PROC_SIZE * MAX_PROCS
    add     t1, t0, t1
1:  ld      t2, P_STATE(t0)
    li      t3, SLEEPING
    bne     t2, t3, 2f
    ld      t2, P_CHAN(t0)
    beq     t2, a0, 5f
    la      t3, poll_channel    # In poll (step 85): woken by every
    bne     t2, t3, 2f          # wakeup. It looks again.
5:  li      t2, READY
    sd      t2, P_STATE(t0)
    li      s0, 1
2:  addi    t0, t0, PROC_SIZE
    bltu    t0, t1, 1b
    beqz    s0, 3f              # Someone to run: an idle hart can take
    la      t0, idle_harts      # it (step 48). If none is idle: this one,
    ld      t0, 0(t0)           # now (step 51: trap.s, .Lexternal).
    bnez    t0, 4f
    sd      s0, H_WOKE(tp)
4:  call    harts_nudge
3:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# proc_poll_channel: -> a0 = the channel the processes in poll sleep on
# (file.hob, step 85). wakeup wakes them whatever its channel: something
# happened, maybe what they wait for.
proc_poll_channel:
    la      a0, poll_channel
    ret

# -----------------------------------------------------------------------------
# proc_sleep_ms: the sleep system call.
#   a0 = milliseconds
# The process sleeps on CHAN_TIMER, a channel nobody wakes up: only the
# deadline (or kill) ends the sleep.
# -----------------------------------------------------------------------------
proc_sleep_ms:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    ld      s0, H_PROC(tp)
    li      t0, 10000           # 10000 time counts = 1 millisecond.
    mul     a0, a0, t0
    rdtime  t0
    add     s1, a0, t0          # s1 = deadline
1:  ld      t0, P_KILLED(s0)    # Killed meanwhile: stop sleeping.
    bnez    t0, 2f
    rdtime  t0
    bgeu    t0, s1, 2f          # Time's up.
    li      a0, CHAN_TIMER
    mv      a1, s1
    call    sleep_until
    j       1b
2:  li      a0, 0
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# proc_exit: end the running process.
#   a0 = exit code
# Called from the trap handler (exit system call, crash, kill). Never
# returns: the process becomes a ZOMBIE, and a zombie never runs again.
# -----------------------------------------------------------------------------
proc_exit:
    mv      s0, a0
    call    files_exit          # Close its files (step 35): that may write
    call    exe_exit            # to the disk, so it comes first. Its file's
                                # blocks too, if they were kept (step 74).
    csrrci  s1, sstatus, SSTATUS_SIE    # Its shared memory (step 98): the
    la      a0, share_table             # last one to have a region frees
    call    share_exit                  # it. (Interrupts off, as for
    andi    s1, s1, SSTATUS_SIE         # share.)
    csrs    sstatus, s1
    mv      a0, s0
    li      t0, SSTATUS_SIE
    csrc    sstatus, t0
    mv      s0, a0              # s0 = exit code, all 64 bits (Unix keeps
                                # only 8: 0-255). No need to save s
    ld      s1, H_PROC(tp)      # registers: we never return.
                                # s1 = the process

    la      t0, kernel_pagetable    # Back to the kernel's page table, so we
    ld      t0, 0(t0)               # aren't using the one we're freeing.
    srli    t0, t0, 12
    li      t1, SATP_SV39
    or      t0, t0, t1
    csrw    satp, t0
    sfence.vma zero, zero
    sd      t0, P_SATP(s1)

    ld      a0, P_PAGETABLE(s1) # Free its memory and page table. Not its
    sd      zero, P_PAGETABLE(s1)   # kernel stack: we're running on it.
    call    vm_free_user
    ld      a0, P_PID(s1)       # If it had the screen (step 33), the
    call    display_release     # console gets it back.
    sd      s0, P_EXIT(s1)
    li      t0, ZOMBIE
    sd      t0, P_STATE(s1)

    la      t0, proc_table      # Its programs (step 43): nobody will wait
    li      t1, PROC_SIZE * MAX_PROCS   # for them now. The scheduler frees
    add     t1, t0, t1          # them when they're done (or now, if they
    ld      t2, P_PID(s1)       # are already).
3:  ld      t3, P_STATE(t0)
    beqz    t3, 4f              # UNUSED
    ld      t3, P_PARENT(t0)
    bne     t3, t2, 4f
    ld      t3, P_DETACHED(t0)
    bnez    t3, 4f
    li      t3, DETACHED_QUIET
    sd      t3, P_DETACHED(t0)
4:  addi    t0, t0, PROC_SIZE
    bltu    t0, t1, 3b

    ld      t0, P_DETACHED(s1)
    bnez    t0, 1f
    mv      a0, s1              # Someone waits for us (the shell, or the
    call    wakeup              # program that started us): wake it. It
    j       2f                  # will free our slot.
1:  li      t1, DETACHED_QUIET  # Nobody to tell.
    beq     t0, t1, 2f
    la      a0, msg_bg_done     # In the background: say it's over. The
    call    uart_puts           # scheduler will free the slot.
    call    proc_print_current
    la      a0, msg_bg_code
    call    uart_puts
    mv      a0, s0
    call    print_signed
    la      a0, msg_bg_end
    call    uart_puts
2:  call    schedule            # Never returns.

# -----------------------------------------------------------------------------
# proc_wait: wait for a process to finish, then free its slot.
#   a0 = PID
#   returns a0 = its exit code, or -1 if there's no such process
# -----------------------------------------------------------------------------
proc_wait:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      t0, SSTATUS_SIE
    csrc    sstatus, t0
    call    find_pid
    mv      s0, a0
    li      a0, -1
    beqz    s0, 3f
1:  ld      t0, P_STATE(s0)
    li      t1, ZOMBIE
    beq     t0, t1, 2f
    mv      a0, s0              # The channel: the process's slot.
    call    sleep
    j       1b
2:  mv      a0, s0
    call    reap
    ld      a0, P_EXIT(s0)
3:  li      t0, SSTATUS_SIE
    csrs    sstatus, t0
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# proc_wait_child: the wait system call (step 43): wait for a program that
# the running program started (and didn't detach), then free its slot.
#   a0 = PID
#   returns a0 = its exit code, or -ERR_NO_CHILD if it isn't one of ours,
#   or -1 if we were killed meanwhile
# -----------------------------------------------------------------------------
proc_wait_child:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      t0, SSTATUS_SIE
    csrc    sstatus, t0
    call    find_pid
    mv      s0, a0
    li      a0, -ERR_NO_CHILD
    beqz    s0, 3f
    ld      t0, H_PROC(tp)
    ld      t1, P_PID(t0)
    ld      t2, P_PARENT(s0)
    bne     t1, t2, 3f          # Someone else's.
    ld      t2, P_DETACHED(s0)
    bnez    t2, 3f              # Nobody waits for it.
1:  ld      t1, P_STATE(s0)
    li      t2, ZOMBIE
    beq     t1, t2, 2f
    ld      t1, P_KILLED(t0)    # Killed: stop waiting. (The child is
    li      a0, -1              # orphaned when we exit.)
    bnez    t1, 3f
    mv      a0, s0              # The channel: the child's slot.
    call    sleep
    ld      t0, H_PROC(tp)
    j       1b
2:  mv      a0, s0
    call    reap
    ld      a0, P_GROUP(s0)
    call    foreground_back
    ld      a0, P_EXIT(s0)
3:  li      t0, SSTATUS_SIE
    csrs    sstatus, t0
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# foreground_back: the keyboard comes back to the waiter (step 45). A
# program that spawned a group in the foreground (a shell running "ls |
# wc") gets the foreground back once it has waited for the whole group.
#   a0 = the group of the child just reaped
foreground_back:
    la      t0, fg_group
    ld      t1, 0(t0)
    bne     a0, t1, 3f          # Not the foreground group.
    la      t1, proc_table
    li      t2, PROC_SIZE * MAX_PROCS
    add     t2, t1, t2
1:  ld      t3, P_STATE(t1)
    beqz    t3, 2f              # (UNUSED)
    ld      t3, P_GROUP(t1)
    beq     t3, a0, 3f          # One left, running or not waited for yet.
2:  addi    t1, t1, PROC_SIZE
    bltu    t1, t2, 1b
    ld      t1, H_PROC(tp)      # None: back to the waiter's group.
    ld      t1, P_GROUP(t1)
    sd      t1, 0(t0)
3:  ret

# proc_child_group: a0 = a PID -> a0 = its group, if it's a child of the
# running process (and still there); else 0. For spawn.hob: a program
# joins the group of a program its parent started before (a pipe).
proc_child_group:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    find_pid
    beqz    a0, 1f
    ld      t0, H_PROC(tp)
    ld      t0, P_PID(t0)
    ld      t1, P_PARENT(a0)
    bne     t0, t1, 2f
    ld      a0, P_GROUP(a0)
    j       1f
2:  li      a0, 0
1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# proc_kill_child: the kill system call (step 45): stop a program the
# running program started; since step 105, or one that program started,
# and so on down (a terminal stops what its shell runs).
#   a0 = its PID -> a0 = 0, or -ERR_NO_CHILD (not ours, or gone)
proc_kill_child:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    call    proc_descendant
    li      t0, -ERR_NO_CHILD
    beqz    a0, 1f
    mv      a0, s0
    call    proc_kill           # (-1 if it's done already: a zombie.)
    li      t0, 0
    beqz    a0, 1f
    li      t0, -ERR_NO_CHILD
1:  mv      a0, t0
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# proc_descendant: a0 = PID -> a0 = 1 if the running process started
# it, or started the one that did, and so on up its parents; else 0
# (step 105). A chain is never longer than the table.
proc_descendant:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    ld      t0, H_PROC(tp)
    ld      s0, P_PID(t0)       # Us.
    li      s1, MAX_PROCS
1:  call    find_pid
    beqz    a0, 2f              # Gone: not ours (or not any more).
    ld      a0, P_PARENT(a0)    # Its parent: us?
    beq     a0, s0, 3f
    addi    s1, s1, -1          # Else the parent's parent...
    bnez    s1, 1b
2:  li      a0, 0
    j       4f
3:  li      a0, 1
4:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# proc_nice: the nice system call (step 149): how nice a process is to
# the others, 0 (not at all: as it was) to NICE_MOST (it lets 9 turns go
# by for each one it takes, when others are ready to run).
#   a0 = PID: 0 for the caller itself, or a program it started (and so
#   on down, as kill); a1 = the value: below 0 is 0, above NICE_MOST is
#   NICE_MOST -> a0 = 0, or -ERR_NO_CHILD
# The programs it starts from then on are as nice (spawn, fork).
proc_nice:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    bgez    a1, 1f              # The value, between 0 and NICE_MOST.
    li      a1, 0
1:  li      t0, NICE_MOST
    ble     a1, t0, 2f
    mv      a1, t0
2:  mv      s1, a1
    ld      t0, H_PROC(tp)
    ld      t1, P_PID(t0)
    beqz    s0, 3f              # 0, or our own PID: us.
    beq     s0, t1, 3f
    mv      a0, s0              # Else one we started, or below.
    call    proc_descendant
    li      t0, -ERR_NO_CHILD
    beqz    a0, 4f
    mv      a0, s0
    call    find_pid
    li      t0, -ERR_NO_CHILD
    beqz    a0, 4f
    mv      t0, a0
3:  sd      s1, P_NICE(t0)
    sd      zero, P_SKIP(t0)
    li      t0, 0
4:  mv      a0, t0
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# proc_catch_ctrl_c: the catch_ctrl_c system call (step 45).
#   a0 = 1: Ctrl-C doesn't stop the running process any more; when it
#   reads the keyboard, it gets the key (file.hob: an empty line). 0: it
#   does again. -> a0 = 0
proc_catch_ctrl_c:
    ld      t0, H_PROC(tp)
    snez    a0, a0
    sd      a0, P_CATCH(t0)
    li      a0, 0
    ret

# proc_group: -> a0 = the running process's group
proc_group:
    ld      t0, H_PROC(tp)
    ld      a0, P_GROUP(t0)
    ret

# find_pid: a0 = PID -> a0 = its slot, or 0 (not the shell's: PID 0 is
# never found, it can't be waited for or killed)
find_pid:
    beqz    a0, 3f
    la      t0, proc_table
    li      t1, PROC_SIZE * MAX_PROCS
    add     t1, t0, t1
1:  ld      t2, P_STATE(t0)
    beqz    t2, 2f
    ld      t2, P_PID(t0)
    beq     t2, a0, 4f
2:  addi    t0, t0, PROC_SIZE
    bltu    t0, t1, 1b
3:  li      a0, 0
    ret
4:  mv      a0, t0
    ret

# -----------------------------------------------------------------------------
# proc_kill: ask a process to stop.
#   a0 = PID
#   returns a0 = 0, or -1 if there's no such process (or it's finished)
#
# We can't stop it right away: it may be in the middle of something. We set
# its "killed" flag; the trap handler stops it next time it would return to
# user mode. If it's sleeping, we wake it up so that this happens soon.
# Safe to call from an interrupt handler.
# -----------------------------------------------------------------------------
proc_kill:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    find_pid
    beqz    a0, 1f
    ld      t0, P_STATE(a0)
    li      t1, ZOMBIE
    beq     t0, t1, 1f
    li      t1, 1
    sd      t1, P_KILLED(a0)
    li      t1, SLEEPING
    bne     t0, t1, 2f
    li      t1, READY
    sd      t1, P_STATE(a0)
2:  li      a0, 0
    j       3f
1:  li      a0, -1
3:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# The FOREGROUND programs are the ones the shell is waiting for: they get
# the keyboard, and Ctrl-C stops them. Background processes get no keys.
#
# Since step 37 that's a GROUP of processes: "ls | grep a | wc" is three
# programs, which Ctrl-C stops together. Each process has a group number
# (P_GROUP): the first one's PID, which the shell gives the others with
# proc_set_group before it starts them. A program on its own is its own
# group.
# -----------------------------------------------------------------------------

# proc_set_group: a0 = the group of the processes proc_spawn makes next, or
# 0 for a new group each time.
proc_set_group:
    la      t0, spawn_group
    sd      a0, 0(t0)
    ret

# proc_foreground: -> a0 = the foreground group, or 0
proc_foreground:
    la      t0, fg_group
    ld      a0, 0(t0)
    ret

# proc_set_foreground: a0 = a group, or 0 for none
proc_set_foreground:
    la      t0, fg_group
    sd      a0, 0(t0)
    ret

# proc_give_foreground: the foreground system call (step 200): which
# group gets the keyboard, and Ctrl-C. For a shell's fg: a job it started
# in the background comes to the foreground; when it's over, the shell
# takes the keyboard back.
#   a0 = a PID: a program the caller started (or one that one started,
#   and so on down, as kill): its group gets the keyboard. The caller must
#   have it. 0: the caller takes the keyboard back. It may if it has it
#   already, or if every program of the group that has it is one the
#   caller started (and so on down), or if none is left.
#   -> a0 = 0, -ERR_NO_CHILD or -ERR_NOT_FOREGROUND
proc_give_foreground:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0
    call    proc_is_foreground  # a0 = 1: we have it.
    beqz    s0, 5f
    li      t0, -ERR_NOT_FOREGROUND
    beqz    a0, 9f              # Only who has it gives it.
    mv      a0, s0
    call    proc_descendant
    li      t0, -ERR_NO_CHILD
    beqz    a0, 9f
    mv      a0, s0
    call    find_pid
    li      t0, -ERR_NO_CHILD
    beqz    a0, 9f
    ld      t1, P_STATE(a0)
    li      t2, ZOMBIE
    beq     t1, t2, 9f          # Done already.
    ld      a0, P_GROUP(a0)
    j       8f
5:  bnez    a0, 7f              # Back to us: we have it already.
    la      s1, proc_table      # Else the group that has it must be ours.
    li      s2, PROC_SIZE * MAX_PROCS
    add     s2, s1, s2
6:  ld      t1, P_STATE(s1)
    beqz    t1, 4f              # (UNUSED)
    li      t2, ZOMBIE
    beq     t1, t2, 4f          # (Done: it doesn't count.)
    la      t0, fg_group
    ld      t0, 0(t0)
    ld      t1, P_GROUP(s1)
    bne     t1, t0, 4f
    ld      a0, P_PID(s1)       # One of it: ours?
    call    proc_descendant
    li      t0, -ERR_NOT_FOREGROUND
    beqz    a0, 9f
4:  addi    s1, s1, PROC_SIZE
    bltu    s1, s2, 6b
7:  ld      t0, H_PROC(tp)
    ld      a0, P_GROUP(t0)
8:  call    proc_set_foreground
    li      t0, 0
9:  mv      a0, t0
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# proc_user: the user system call (step 205) -> a0 = the caller's user:
# a number, 0 for root. /users gives names to the numbers (users.hob).
proc_user:
    ld      t0, H_PROC(tp)      # (Uses t0 and a0 only: fs.s counts on it.)
    li      a0, 0               # No process: the kernel's own, root's.
    beqz    t0, 1f
    ld      a0, P_USER(t0)
1:  ret

# proc_set_user: the set_user system call (step 205): the caller becomes
# another user, and so do the programs it starts from then on. Only root
# may: once a process is someone else's, it stays theirs, and so do all
# the programs it starts. (login and su are root's, step 208.)
#   a0 = the user's number, 0 or more -> a0 = 0, or -ERR_NOT_ALLOWED
proc_set_user:
    ld      t0, H_PROC(tp)
    ld      t1, P_USER(t0)
    bnez    t1, 1f              # Not root.
    bltz    a0, 1f
    sd      a0, P_USER(t0)
    li      a0, 0
    ret
1:  li      a0, -ERR_NOT_ALLOWED
    ret

# proc_kill_foreground: -> a0 = 1 if one of the foreground group was asked
# to stop (as proc_kill does), 0 if none: then Ctrl-C is a key, for whoever
# reads the keyboard. From the Ctrl-C interrupt. A process that catches
# Ctrl-C (P_CATCH: a shell) isn't stopped.
proc_kill_foreground:
    la      t0, fg_group
    ld      t0, 0(t0)
    li      a0, 0
    beqz    t0, 3f
    la      t1, proc_table
    li      t2, PROC_SIZE * MAX_PROCS
    add     t2, t1, t2
1:  ld      t3, P_STATE(t1)
    beqz    t3, 2f              # UNUSED
    li      t4, ZOMBIE
    beq     t3, t4, 2f
    ld      t4, P_GROUP(t1)
    bne     t4, t0, 2f
    ld      t4, P_CATCH(t1)
    bnez    t4, 2f
    li      t4, 1               # One of the group: killed...
    sd      t4, P_KILLED(t1)
    li      a0, 1
    li      t4, SLEEPING
    bne     t3, t4, 2f
    li      t4, READY           # ...and woken up if it sleeps.
    sd      t4, P_STATE(t1)
2:  addi    t1, t1, PROC_SIZE
    bltu    t1, t2, 1b
3:  ret

# proc_is_foreground: -> a0 = 1 if the running process is in the
# foreground group
proc_is_foreground:
    la      t0, fg_group
    ld      t0, 0(t0)
    ld      t1, H_PROC(tp)
    ld      t1, P_GROUP(t1)
    li      a0, 0
    bne     t0, t1, 1f
    beqz    t0, 1f
    li      a0, 1
1:  ret

# -----------------------------------------------------------------------------
# sleep_unless_killed: sleep on a channel, unless the running process has
# been killed. For file.hob (a pipe, step 37), which can't turn interrupts
# off: Ctrl-C between its check and its sleep would be lost, and it would
# sleep for good.
#   a0 = the channel
#   returns a0 = 1 if the process has been killed (before or meanwhile)
# -----------------------------------------------------------------------------
sleep_unless_killed:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    li      t0, SSTATUS_SIE
    csrc    sstatus, t0
    call    proc_killed
    bnez    a0, 1f
    mv      a0, s0
    call    sleep
    call    proc_killed
1:  li      t0, SSTATUS_SIE
    csrs    sstatus, t0
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# proc_pid: -> a0 = the running process's PID (for display.s, step 33)
proc_pid:
    ld      t0, H_PROC(tp)
    ld      a0, P_PID(t0)
    ret

# -----------------------------------------------------------------------------
# A PROGRAM'S FILE, while it runs (step 74). Its pages are read from the
# disk when it touches them (fault.hob), from the chain of blocks P_EXE
# says. If the file changes meanwhile ("hobc hobc.hob": the compiler
# writes its own file), or is removed, the program still needs the old
# contents: so the file system doesn't free that chain (free_chain, fs.s,
# asks exe_keeps first). The new contents go to new blocks. The old ones
# are freed when the last program using them ends (exe_exit). Unix does
# the same with a file a program has open: removed from its folder, it
# stays on the disk until it's closed.
# -----------------------------------------------------------------------------

# proc_exe: -> a0 = the running program's file: its first block (0: none,
# or empty), a1 = its size
proc_exe:
    ld      t0, H_PROC(tp)
    ld      a0, P_EXE(t0)
    ld      a1, P_EXE_SIZE(t0)
    ret

# proc_code: -> a0 = where the running program's code starts (step 88:
# fault.hob), or 0. proc_set_code: a0 = that address.
proc_code:
    ld      t0, H_PROC(tp)
    ld      a0, P_CODE(t0)
    ret

proc_set_code:
    ld      t0, H_PROC(tp)
    sd      a0, P_CODE(t0)
    ret

# exe_keeps: a0 = the first block of a chain the file system is about to
# free -> a0 = 1 if a program runs from it: then it's KEPT (P_EXE_KEPT, for
# all of them), and not freed; 0 if not. With the file system's lock.
exe_keeps:
    mv      t3, a0
    li      a0, 0
    beqz    t3, 3f              # (An empty file: no chain.)
    la      t0, proc_table
    li      t1, PROC_SIZE * MAX_PROCS
    add     t1, t0, t1
1:  ld      t2, P_STATE(t0)     # Running, ready or sleeping: not a zombie,
    li      t4, READY           # or a free slot.
    beq     t2, t4, 2f
    li      t4, SLEEPING
    bne     t2, t4, 4f
2:  ld      t2, P_EXE(t0)
    bne     t2, t3, 4f
    li      a0, 1
    sd      a0, P_EXE_KEPT(t0)
4:  addi    t0, t0, PROC_SIZE
    bltu    t0, t1, 1b
3:  ret

# exe_exit: the running program ends (proc_exit). Its file's blocks, if
# they were kept for it, are freed now, unless another program still runs
# from them.
exe_exit:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    ld      t0, H_PROC(tp)
    ld      s0, P_EXE(t0)       # s0 = its chain
    ld      t1, P_EXE_KEPT(t0)
    sd      zero, P_EXE(t0)     # Not ours any more.
    sd      zero, P_EXE_KEPT(t0)
    beqz    s0, 3f
    beqz    t1, 3f              # Its file is still there: nothing to free.
    la      t0, proc_table      # Another program, running from it?
    li      t1, PROC_SIZE * MAX_PROCS
    add     t1, t0, t1
1:  ld      t2, P_STATE(t0)
    beqz    t2, 2f
    ld      t2, P_EXE(t0)
    beq     t2, s0, 3f          # Yes: it frees them, when it ends.
2:  addi    t0, t0, PROC_SIZE
    bltu    t0, t1, 1b
    call    fs_lock             # We were the last: free them, as the file
    mv      a0, s0              # system would have (through the journal,
    call    free_chain          # at fs_unlock).
    call    fs_unlock
3:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# proc_slot: a0 = a slot's number (0 to 7) -> a0 = the page table of the
# program running there (0: none, or a zombie, or the kernel's shell), a1 =
# the first block of its file, a2 = its size. For fault.hob: copies of a
# program share their file's pages (step 75). (Not those of a program
# that forked, or was forked: its COW pages may be pages it wrote. Then
# a1 = 0, as if it had no file. Step 87.)
proc_slot:
    li      t0, MAX_PROCS
    bgeu    a0, t0, 1f
    li      t0, PROC_SIZE
    mul     t0, a0, t0
    la      t1, proc_table
    add     t1, t1, t0
    ld      t0, P_STATE(t1)     # Running, ready or sleeping.
    li      t2, READY
    beq     t0, t2, 2f
    li      t2, SLEEPING
    bne     t0, t2, 1f
2:  ld      a0, P_PAGETABLE(t1)
    ld      a1, P_EXE(t1)
    ld      a2, P_EXE_SIZE(t1)
    ld      t0, P_FORKED(t1)
    beqz    t0, 3f
    li      a1, 0
3:  ret
1:  li      a0, 0
    li      a1, 0
    li      a2, 0
    ret

# proc_kept: a0 = a slot's number (0 to 7) -> a0 = the first block of the
# chain kept for its program, or 0. For check.hob: those blocks are in no
# file any more, but they aren't lost.
proc_kept:
    li      t0, MAX_PROCS
    bgeu    a0, t0, 1f
    li      t0, PROC_SIZE
    mul     t0, a0, t0
    la      t1, proc_table
    add     t1, t1, t0
    ld      t0, P_STATE(t1)
    beqz    t0, 1f
    ld      t0, P_EXE_KEPT(t1)
    beqz    t0, 1f
    ld      a0, P_EXE(t1)
    ret
1:  li      a0, 0
    ret

# proc_pagetable: -> a0 = the running process's root page table
proc_pagetable:
    ld      t0, H_PROC(tp)
    ld      a0, P_PAGETABLE(t0)
    ret

# proc_number: -> a0 = the running process's slot, 0 to 7 (for share.hob,
# step 98)
proc_number:
    ld      t0, H_PROC(tp)
    la      t1, proc_table
    sub     t0, t0, t1
    li      t1, PROC_SIZE
    divu    a0, t0, t1
    ret

# proc_slot_of: a0 = a PID -> a0 = its slot's number, if it's running,
# ready to or asleep; -1 if not: no such process, or a zombie (step 153:
# debug.hob)
proc_slot_of:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    find_pid
    ld      ra, 8(sp)
    addi    sp, sp, 16
    beqz    a0, 1f
    ld      t0, P_STATE(a0)
    li      t1, ZOMBIE
    beq     t0, t1, 1f
    la      t1, proc_table
    sub     t0, a0, t1
    li      t1, PROC_SIZE
    divu    a0, t0, t1
    ret
1:  li      a0, -1
    ret

# proc_unshared: a0 = a slot's number: the program there shares its pages
# with no other copy of it (step 153: a debugger may write to its code).
# As if it had forked: proc_slot says it has no file.
proc_unshared:
    li      t0, PROC_SIZE
    mul     t0, a0, t0
    la      t1, proc_table
    add     t1, t1, t0
    li      t0, 1
    sd      t0, P_FORKED(t1)
    ret

# debug_table_address: -> a0 = debug.hob's table (step 153)
debug_table_address:
    la      a0, debug_table
    ret

# code_written: instructions were written (a breakpoint, step 153): this
# hart fetches them anew.
code_written:
    fence.i
    ret

# proc_files: -> a0 = the address of the running process's 32 file
# descriptors (for file.hob, step 35)
proc_files:
    ld      a0, H_PROC(tp)
    addi    a0, a0, P_FILES
    ret

# proc_killed: -> a0 = 1 if the running process has been killed
proc_killed:
    ld      t0, H_PROC(tp)
    ld      a0, P_KILLED(t0)
    ret

# proc_print_current: print "name (pid N)" for the running process
# proc_print_slot: the same for the process at a0
proc_print_current:
    ld      a0, H_PROC(tp)
proc_print_slot:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    addi    a0, s0, P_NAME
    call    uart_puts
    la      a0, msg_pid_open
    call    uart_puts
    ld      a0, P_PID(s0)
    call    print_dec
    li      a0, ')'
    call    uart_putc
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# proc_list: print the process table (the shell's "ps" command).
# -----------------------------------------------------------------------------
proc_list:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      a0, msg_ps_header
    call    uart_puts
    la      s0, proc_table
    li      s1, PROC_SIZE * MAX_PROCS
    add     s1, s0, s1
1:  ld      t0, P_STATE(s0)
    beqz    t0, 4f              # Free slot: skip.
    ld      a0, P_PID(s0)       # PID, right-aligned in 5 columns.
    li      a1, 5
    call    print_dec_padded
    la      a0, msg_two_spaces
    call    uart_puts
    ld      t0, P_STATE(s0)     # State. On a hart: "hart 2".
    ld      t1, P_HART(s0)
    beqz    t1, 5f
    la      a0, msg_on_hart
    call    uart_puts
    ld      t1, P_HART(s0)
    ld      a0, H_ID(t1)        # (One digit: 0 to 7.)
    call    print_dec
    la      a0, msg_four_spaces # 10 columns in all, as the others.
    j       3f
5:  la      t1, state_names
    slli    t0, t0, 3
    add     t1, t1, t0
    ld      a0, 0(t1)
3:  call    uart_puts
    ld      a0, P_PAGETABLE(s0) # Its memory (step 73), in KiB (fault.hob).
    call    user_memory
    li      a1, 6
    call    print_dec_padded
    la      a0, msg_kib
    call    uart_puts
    addi    a0, s0, P_NAME
    call    uart_puts
    ld      t0, P_DETACHED(s0)
    beqz    t0, 2f
    la      a0, msg_background
    call    uart_puts
2:  la      a0, msg_newline
    call    uart_puts
4:  addi    s0, s0, PROC_SIZE
    bltu    s0, s1, 1b
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# proc_entries: the processes, for a program (system call 28, step 45): a
# ps that's a program. proc_list prints; this copies.
#   a0 = where to copy them (PS_SIZE bytes each), a1 = how many fit there
#   returns a0 = how many processes there are (only the first a1 copied)
#
# A copied entry is std.hob's Process: PID, parent, state (READY,
# SLEEPING or ZOMBIE), 64 bits each; the name, 24 bytes, zeros after it;
# then 1 if it's in the background (nobody waits for it), 64 bits; then
# (step 73) its memory, in KiB, 64 bits; then (step 148) its time on the
# harts, in microseconds, the turn going on counted; then (step 149) how
# nice it is, 0 to 9 (proc_nice); then (step 205) whose it is: its user.
# -----------------------------------------------------------------------------
.equ PS_SIZE,       88
.equ PS_COUNTS_PER_US, 10       # The time counter: 10 MHz (timer.s)

proc_entries:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s0, a0              # s0 = where the next entry goes
    mv      s1, a1              # s1 = how many more fit
    li      s2, 0               # s2 = processes seen
    la      s3, proc_table      # s3 = the slot
    li      s4, PROC_SIZE * MAX_PROCS
    add     s4, s3, s4
1:  ld      t2, P_STATE(s3)
    beqz    t2, 4f              # A free slot.
    addi    s2, s2, 1
    beqz    s1, 4f              # No room: only counted.
    ld      t3, P_PID(s3)
    sd      t3, 0(s0)
    ld      t3, P_PARENT(s3)
    sd      t3, 8(s0)
    sd      t2, 16(s0)
    li      t4, 0               # The name, then zeros.
    li      t5, 0               # (t5 = 1 after its 0)
2:  add     t3, s3, t4
    lbu     t3, P_NAME(t3)
    seqz    t6, t3
    or      t5, t5, t6
    beqz    t5, 3f
    li      t3, 0
3:  add     t6, s0, t4
    sb      t3, 24(t6)
    addi    t4, t4, 1
    li      t6, NAME_SIZE
    bltu    t4, t6, 2b
    ld      t3, P_DETACHED(s3)
    snez    t3, t3
    sd      t3, 48(s0)
    ld      a0, P_PAGETABLE(s3) # Its memory, in KiB (step 73).
    call    user_memory
    sd      a0, 56(s0)
    ld      t3, P_CPU(s3)       # Its time (step 148), and its turn if a
    ld      t4, P_HART(s3)      # hart runs it now (us, at least).
    beqz    t4, 5f
    rdtime  t5
    ld      t6, H_START(t4)
    sub     t5, t5, t6
    add     t3, t3, t5
5:  li      t4, PS_COUNTS_PER_US
    divu    t3, t3, t4
    sd      t3, 64(s0)
    ld      t3, P_NICE(s3)      # How nice (step 149).
    sd      t3, 72(s0)
    ld      t3, P_USER(s3)      # Whose (step 205).
    sd      t3, 80(s0)
    addi    s0, s0, PS_SIZE
    addi    s1, s1, -1
4:  addi    s3, s3, PROC_SIZE
    bltu    s3, s4, 1b
    mv      a0, s2
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# hart_entries: the harts, for a program (system call 29, step 49): what
# each one did since it started, to measure how well they share the work.
#   a0 = where to copy them (HS_SIZE bytes each), a1 = how many fit there
#   returns a0 = how many harts there are (only the first a1 copied)
#
# A copied entry is std.hob's Hart, 64 bits each: its id; the PID of the
# process it runs, or -1; then, in microseconds, how long since it started,
# how long it ran processes (busy: their code, and the kernel's for them),
# how long it waited for the kernel lock; and how many turns it gave.
# Busy counts the turn going on: the caller's own, at least.
#
# Every hart writes its numbers with the kernel lock held, as we read
# them: they don't change under us.
# -----------------------------------------------------------------------------
.equ HS_SIZE,       48
.equ COUNTS_PER_US, 10          # The time counter: 10 MHz (timer.s)

hart_entries:
    li      a2, 0               # a2 = harts seen
    rdtime  a3                  # a3 = now
    li      a4, COUNTS_PER_US
    la      t0, harts
    li      t1, HART_SIZE * MAX_HARTS
    add     t1, t0, t1
1:  ld      t2, H_STATE(t0)
    li      t3, HART_STARTED    # (Absent, or never came: not a hart of
    bltu    t2, t3, 4f          # ours.)
    addi    a2, a2, 1
    beqz    a1, 4f              # No room: only counted.
    ld      t3, H_ID(t0)
    sd      t3, 0(a0)
    li      t3, -1              # Its process's PID, or -1.
    ld      t4, H_PROC(t0)      # t4 = its process, or 0
    beqz    t4, 2f
    ld      t3, P_PID(t4)
2:  sd      t3, 8(a0)
    ld      t3, H_UP(t0)        # Up since...
    sub     t3, a3, t3
    divu    t3, t3, a4
    sd      t3, 16(a0)
    ld      t3, H_BUSY(t0)      # Busy, with the turn going on.
    beqz    t4, 3f
    ld      t5, H_START(t0)
    sub     t5, a3, t5
    add     t3, t3, t5
3:  divu    t3, t3, a4
    sd      t3, 24(a0)
    ld      t3, H_WAITED(t0)
    divu    t3, t3, a4
    sd      t3, 32(a0)
    ld      t3, H_TURNS(t0)
    sd      t3, 40(a0)
    addi    a0, a0, HS_SIZE
    addi    a1, a1, -1
4:  addi    t0, t0, HART_SIZE
    bltu    t0, t1, 1b
    mv      a0, a2
    ret

# print_dec_padded: a0 = number, a1 = width. Print it right-aligned.
print_dec_padded:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1
    mv      t0, a0              # Count the digits.
    li      t1, 10
1:  addi    s1, s1, -1
    divu    t0, t0, t1
    bnez    t0, 1b
2:  blez    s1, 3f              # Spaces for the rest of the width.
    li      a0, ' '
    call    uart_putc
    addi    s1, s1, -1
    j       2b
3:  mv      a0, s0
    call    print_dec
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# proc_cwd: -> a0 = the address of the current process's current folder, a
# path from the root without the final "/" ("/src"; "" for the root). The
# file system resolves the paths that don't start with "/" from it, and
# "cd" changes it (fs_chdir). A program starts in its parent's (the shell's).
# -----------------------------------------------------------------------------
proc_cwd:
    ld      a0, H_PROC(tp)
    addi    a0, a0, P_CWD
    ret

# -----------------------------------------------------------------------------
# proc_sbrk: grow the running program's heap; or, since step 135, shrink
# it: its pages past the new end are given back (heap_unmap, fault.hob).
#   a0 = number of bytes to add (negative: to take away)
#   returns a0 = the start of the new bytes (the old end of the heap),
#           or -1 if that's too much, or below where the heap starts
# -----------------------------------------------------------------------------
proc_sbrk:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    ld      s3, H_PROC(tp)      # s3 = the process
    ld      s0, P_BRK(s3)       # s0 = old end
    add     s1, s0, a0          # s1 = new end
    bltz    a0, .Lsbrk_shrink
    bltu    s1, s0, .Lsbrk_fail # Wrapped around.
    li      t0, HEAP_LIMIT
    bgtu    s1, t0, .Lsbrk_fail
    ld      s2, P_MAPPED(s3)    # s2 = end of the pages mapped so far
1:  bgeu    s2, s1, 2f          # Map pages until they cover the new end.
    ld      a0, P_PAGETABLE(s3)
    mv      a1, s2
    li      a2, PTE_R | PTE_W | PTE_U
    call    vm_map_page
    bnez    a0, .Lsbrk_fail     # (Pages mapped so far stay; freed at exit.)
    li      t0, PAGE_SIZE
    add     s2, s2, t0
    sd      s2, P_MAPPED(s3)
    j       1b
2:  sfence.vma zero, zero       # Forget any cached "not mapped" answers.
    sd      s1, P_BRK(s3)
    mv      a0, s0
    j       3f
.Lsbrk_shrink:                  # Smaller (step 135):
    bgeu    s1, s0, .Lsbrk_fail # (wrapped around)
    ld      t0, P_HEAP(s3)      # not below the heap's start.
    bltu    s1, t0, .Lsbrk_fail
    li      t0, PAGE_SIZE - 1   # s2 = the first page wholly past the new
    add     s2, s1, t0          # end: from there on, given back.
    srli    s2, s2, 12
    slli    s2, s2, 12
    mv      a0, s2
    ld      a1, P_MAPPED(s3)
    call    heap_unmap          # (fault.hob)
    sd      s2, P_MAPPED(s3)
    sd      s1, P_BRK(s3)
    mv      a0, s0
    j       3f
.Lsbrk_fail:
    li      a0, -1
3:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# check_user_range: is this memory the running program's own?
#   a0 = address, a1 = length
#   returns a0 = 1 if all of it is in the program's file+heap or its stack
#           (or if the length is 0: then nothing will be touched), 0 if not
#
# The stack's pages that aren't there yet are mapped (step 73: fault.hob,
# user_range), and the file's are read (step 74): the kernel is about to
# touch them, and mustn't fault. check_user_write, for memory the kernel
# will write to: the same, and the pages of the file it hasn't written yet,
# perhaps shared with another copy of the program, copied (step 75). If memory runs out for them, the answer
# is 0 too. That may sleep (the disk): never call it without the kernel
# lock, or with a spinlock held.
#
# The CPU protects the kernel from a program's own loads and stores. But
# when a program passes an address to a system call, it's the KERNEL that
# reads or writes there, and the kernel may touch any page. Without this
# check, "please print what's at <kernel address>" would leak kernel
# memory, and "please read a file into <kernel address>" would overwrite it.
# -----------------------------------------------------------------------------
check_user_write:
    la      t5, user_range_write    # (Step 75: the pages it will write to:
    j       3f                      # the file's, not written yet, copied.)
check_user_range:
    la      t5, user_range
3:  beqz    a1, 2f              # Nothing at all: fine, wherever it is.
    add     t0, a0, a1          # t0 = end
    bltu    t0, a0, 1f          # Wrapped around: certainly not OK.
    li      t1, USER_BASE
    bltu    a0, t1, 1f
    ld      t2, H_PROC(tp)      # Inside the program and its heap?
    ld      t2, P_BRK(t2)
    bleu    t0, t2, 2f
    li      t1, STACK_BOTTOM    # Inside the stack?
    bltu    a0, t1, 1f
    li      t1, USER_TOP
    bgtu    t0, t1, 1f
2:  jr      t5                  # Yes: its pages, there (1, or 0 if no
1:  li      a0, 0                   # memory was left for them).
    ret

.section .rodata
shell_name:     .asciz "shell (kernel)"
msg_bg_done:    .asciz "\r\n["
msg_bg_code:    .asciz " exited with code "
msg_bg_end:     .asciz "]\r\n"
msg_pid_open:   .asciz " (pid "
msg_ps_header:  .asciz "  PID  STATE      MEMORY  NAME\r\n"
msg_kib:        .asciz "K  "
msg_two_spaces: .asciz "  "
msg_background: .asciz "  (background)"
msg_newline:    .asciz "\r\n"
msg_on_hart:    .asciz "hart "
msg_four_spaces:.asciz "    "
state_unused:   .asciz "unused    "
state_ready:    .asciz "ready     "
state_sleeping: .asciz "sleeping  "
state_zombie:   .asciz "zombie    "
.balign 8
state_names:    .dword state_unused, state_ready, state_sleeping, state_zombie

.section .bss
.balign 8
proc_table:     .space PROC_SIZE * MAX_PROCS
share_table:    .space Shares.SIZE  # Memory processes share (share.hob)
debug_table:    .space Debugs.SIZE  # Programs debugged (debug.hob, step 153)
sched_last:     .dword 0        # The slot that got the last turn
next_pid:       .dword 0        # PID for the next process
fg_group:       .dword 0        # The foreground group, 0 if none
poll_channel:   .dword 0        # (Its address: poll's channel. Step 85.)
spawn_group:    .dword 0        # For proc_spawn: see proc_set_group
