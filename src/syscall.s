# =============================================================================
# syscall.s - system calls: the services the kernel offers to programs
# =============================================================================
#
# A program asks for a service like this:
#
#     li    a7, 1           # which service: 1 = write
#     la    a0, message     # its arguments in a0, a1, a2, a3
#     li    a1, 6
#     ecall                 # trap into the kernel
#     # the result is now in a0
#
# ecall causes an exception ("ecall from user mode"). The trap handler saves
# the registers in the trap frame and calls syscall_handle, which reads the
# arguments from the frame, does the work, and writes the result into the
# frame's a0. When the trap returns, the program finds the result in a0.
#
#   a7  name        arguments                    result
#   0   exit        a0 = exit code               (doesn't return)
#   1   write       a0 = text, a1 = length       length, or < 0 (to the
#                                                standard output, fd 1)
#   2   getc        -                            a character, or -1 (Ctrl-C,
#                                                or not in the foreground)
#   3   read_file   a0 = name, a1 = its length,  the file's size, or < 0
#                   a2 = buffer, a3 = its size
#   4   write_file  a0 = name, a1 = its length,  0, or < 0
#                   a2 = data, a3 = its length
#   5   uptime      -                            milliseconds since boot
#   6   sbrk        a0 = bytes (< 0: given back) start of the new memory, or -1
#   7   sleep       a0 = milliseconds            0
#   8   getc_timeout a0 = milliseconds           a character, -1 (as getc),
#                                                or -2 if none came in time
#                                                (2 and 8, since step 112:
#                                                from the standard input if
#                                                it isn't the console)
#   9   screen      a0 = info (3 numbers)        0, or < 0 (step 33: the
#                                                screen, for this program)
#   10  flush       a0, a1 = x, y,               0, or -1 (show what the
#                   a2, a3 = width, height       program drew there)
#   11  key_event   -                            +code (a key went down),
#                                                -code (up), or 0 (none)
#   12  open        a0 = name, a1 = its length,  a file descriptor, or < 0
#                   a2 = mode (0 read, 1 write,
#                   2 append)
#   13  close       a0 = fd                      0, or < 0
#   14  read        a0 = fd, a1 = buffer,        bytes read (0: the end),
#                   a2 = its size                or < 0
#   15  write_fd    a0 = fd, a1 = data,          bytes written, or < 0
#                   a2 = its length
#   16  socket      a0 = protocol (17: UDP),     a file descriptor, or < 0
#                   a1 = IP address (0: listen),
#                   a2 = port, a3 = local port
#   17  accept      a0 = fd (a listening TCP     a file descriptor, or < 0
#                   socket)
#   18  spawn       a0 = a Spawn: the command,   its PID, or < 0
#                   its input, output, error fds,
#                   will the caller wait?
#   19  wait        a0 = PID (a program the      its exit code, or < 0
#                   caller spawned)
#   20  pipe        a0 = 2 numbers, for the two  0, or < 0
#                   descriptors (read, write)
#   21  chdir       a0 = path, a1 = its length   0, or < 0
#   22  getcwd      a0 = buffer, a1 = its size   the current folder's length
#                                                ("/src": 4; only what fits
#                                                is copied)
#   23  list        a0 = path, a1 = its length,  how many entries the folder
#                   a2 = buffer, a3 = how many   holds, or < 0 (only what
#                   entries fit there (72 bytes  fits is copied: fs_entries)
#                   each)
#   24  mkdir       a0 = path, a1 = its length   0, or < 0
#   25  remove      a0 = path, a1 = its length   0, or < 0 (a file, or an
#                                                empty folder)
#   26  catch_ctrl_c a0 = 1: Ctrl-C doesn't stop  0
#                   the caller (it reads it as a
#                   key), 0: it does
#   27  kill        a0 = PID (a program the      0, or < 0
#                   caller started, or one it
#                   started, and so on: 105)
#   28  processes   a0 = buffer, a1 = how many   how many processes there
#                   entries fit there (88 bytes  are (only what fits is
#                   each: 205)                   copied: proc_entries)
#   29  harts       a0 = buffer, a1 = how many   how many harts there are
#                   entries fit there (48 bytes  (only what fits is copied:
#                   each)                        hart_entries, step 49)
#   30  poll        a0 = descriptors (8 bytes    a bit for each one that can
#                   each), a1 = how many (1-8),  be read without waiting, 0
#                   a2 = milliseconds (-1: for   if the time ran out, or < 0
#                   ever, 0: just look)          (file_poll, step 85)
#   31  shutdown    a0 = a TCP socket's fd       0, or < 0: FIN, but the
#                                                socket still reads (86)
#   32  fork        -                            the child's PID, 0 in the
#                                                child, or < 0 (proc_fork,
#                                                step 87)
#   33  mouse       -                            x | y << 16 | buttons << 32,
#                                                or -1 (no mouse, or not the
#                                                program that has the
#                                                screen: step 91)
#   34  clock       -                            seconds since 1970-01-01
#                                                00:00 UTC (the board's
#                                                clock: step 93)
#   35  power       a0 = 0: power off, 1:        only if the firmware
#                   restart                      refused: -1 (step 95)
#   36  share       a0 = key (not 0),            the address it's at, or
#                   a1 = size in bytes           < 0 (share.hob, step 98)
#   37  unshare     a0 = the address share       0, or < 0
#                   gave
#   38  try_write   a0 = fd, a1 = data,          bytes written: all, or 0
#                   a2 = its length              (no room in the pipe); or
#                                                < 0 (file.hob, step 103)
#   39  rename      a0 = path, a1 = its length,  0, or < 0 (a file or a
#                   a2 = new path, a3 = its      folder; to another folder
#                   length                       too: step 110)
#   40  terminal    a0 = fd, a1 = 1: mark it     1 if a Terminal window
#                   (a pipe's write end), 0:     shows it, 0 if not, or < 0
#                   just ask                     (file.hob, step 111)
#   41  network     a0 = 5 numbers of 8 bytes:   0, or < 0 (net.hob's
#                   address, mask, gateway, DNS  net_configure, step 125)
#                   server, MAC; a1 = 0: the
#                   kernel's, written there, 1:
#                   the first 4 become the
#                   kernel's (dhcp)
#   42  system      a0 = 4 numbers of 8 bytes:   0, or < 0 (step 132)
#                   the pages of 4 KiB, free
#                   ones, the disk's blocks for
#                   files, free ones
#   43  sound       (sound.s, step 141)
#   44  tone        a0 = Hz, a1 = ms             0, or < 0 (sound.s, 142)
#   45  nice        a0 = PID (0: the caller),    0, or < 0 (proc_nice,
#                   a1 = 0 to 9                  step 149)
#   46  debug       a0 = what, a1 = PID,         0, or < 0 (debug.hob,
#                   a2, a3: see debug.hob        step 153)
#   51  user        -                            the caller's user (0:
#                                                root; step 205)
#   52  set_user    a0 = a user's number         0, or < 0: only root may
#                                                (proc_set_user)
#   53  chown       a0 = path, a1 = its length,  0, or < 0: only root may
#                   a2 = a user's number, 0 to   (fs_chown, step 206)
#                   255
#   54  chmod       a0 = path, a1 = its length,  0, or < 0: only its owner
#                   a2 = what others may not do  or root may (fs_chmod,
#                   now, a3 = what they may:     step 207)
#                   1 read, 2 change, each
#
# 18 and 19 (step 43): programs start programs (spawn.hob). 20 to 25
# (step 44): what the shell did itself, for a shell that's a program. 26
# to 28 (step 45), for that shell: proc.s does them. (Since step 45, a
# Spawn also says the new program's group, and if it gets the keyboard.)
# 9 to 11 and 33 are in display.s. 12 to 17 (step 35, 41, 42) work on FILE
# DESCRIPTORS: file.hob does the work. Errors 11 and 12 are theirs: no
# free descriptor, and a descriptor that isn't open (or not that way). A
# socket's descriptor (step 41) is read and written like a file's: read
# takes a datagram, write sends one. (net.hob)
#
# Errors are negative numbers: minus the file system's error codes (see
# fs.s: -1 for "no such file", ...), and -6 for an address that isn't the
# program's.
#
# File names (paths, since step 29: "src/kernel.s", from the program's
# current folder) are passed as an address AND a length, with no zero at the end:
# that's how Hob, our language, stores text. (Until step 9 they ended with a
# zero byte, the C way.) Text for write is passed the same way.
#
# RULE: never trust what a program passes. Every address is checked with
# check_user_range before the kernel touches it: check_user_write (step
# 75) if the kernel writes there.
# =============================================================================

.include "trap.inc"
.include "riscv.inc"           # SSTATUS_SIE (step 98)

.equ SYS_COUNT,         55
.equ SPAWN_SIZE,        56      # std.hob's Spawn
.equ LIST_SIZE,         72      # std.hob's Entry (fs_entries)
.equ LIST_MAX,          65536   # More entries than a disk can hold
.equ PS_SIZE,           88      # std.hob's Process (proc_entries)
.equ PS_MAX,            1024    # More than the process table holds
.equ HS_SIZE,           48      # std.hob's Hart (hart_entries)
.equ HS_MAX,            1024    # More than there are harts
.equ FS_BAD_NAME,       2       # (Same values as in fs.s.)
.equ FS_BAD_ADDRESS,    6
.equ ERR_BAD_FD,        12      # (file.hob's: a descriptor not open)
.equ ERR_NOT_ALLOWED,   29      # (proc.s's: only root may)
.equ OWNER_MOST,        255     # A file's owner: a byte on the disk
.equ NAME_SIZE,         128     # Longer than any valid path (127 characters)
.equ NAME_FRAME,        NAME_SIZE + 32  # Stack frames with room for a name
.equ NAME_FRAME_16,     NAME_SIZE + 16  # (copy_name)

.section .text
.global syscall_handle
.global syscall_unlocked

# -----------------------------------------------------------------------------
# WITHOUT THE KERNEL LOCK (step 52). Since step 48, a hart runs kernel code
# only with the big kernel lock: one system call at a time, for all the
# harts. Some don't need it: they touch nothing another hart could touch at
# the same time.
#
#   5   uptime  reads the time counter;
#   6   sbrk    the program's own page table and memory, and pages from the
#               page allocator, which has its own lock now (page.s). Unless
#               it gives memory back (step 135): a page may be another
#               program's too, after a fork; asking takes the lock;
#   22  getcwd  the program's own current folder (only chdir, which the
#               program itself calls, changes it). Unless its buffer's
#               pages aren't all there yet: reading one from the disk
#               (step 74) needs the lock. Then it takes it.
#
# trap_entry asks syscall_unlocked first, before it takes the kernel lock:
# if the call is one of those, it runs at once, and the program goes on
# without the lock ever being taken. Interrupts stay off meanwhile (the
# CPU turned them off for the trap): their handlers need the lock.
#
# A call that sleeps, or wakes someone up, or reads a table other harts
# change, can't be here: the scheduler's tables, the files, the console
# are all the kernel lock's.
# -----------------------------------------------------------------------------
.equ LOCK_FREE,         0x400060    # Bits 5, 6 and 22: uptime, sbrk, getcwd
.equ SYS_GETCWD,        22
.equ SYS_SBRK,          6

# syscall_unlocked: a0 = the trap frame of a system call. If it's one of
# those, run it -> a0 = 1; else -> a0 = 0, and nothing done.
syscall_unlocked:
    ld      t0, F_A7(a0)        # Its number: a bit of LOCK_FREE?
    li      t1, 64
    bgeu    t0, t1, 1f          # (Unsigned: a "negative" number is huge.)
    li      t1, LOCK_FREE
    srl     t1, t1, t0
    andi    t1, t1, 1
    beqz    t1, 1f
    li      t1, SYS_SBRK        # sbrk giving memory back (step 135) asks
    bne     t1, t0, 3f          # whether other programs have its pages
    ld      t1, F_A0(a0)        # (fork): it reads their page tables. With
    bltz    t1, 1f              # the lock.
3:  addi    sp, sp, -16
    sd      ra, 8(sp)
    li      t1, SYS_GETCWD      # getcwd writes in the program's memory:
    bne     t0, t1, 2f          # are its pages there, writable (steps 74,
    sd      a0, 0(sp)           # 75)? Reading one from the disk, or copying
                                # a shared one, needs the lock.
    ld      a1, F_A1(a0)
    ld      a0, F_A0(a0)
    call    user_range_ready    # (fault.hob)
    mv      t0, a0
    ld      a0, 0(sp)
    bnez    t0, 2f
    ld      ra, 8(sp)           # No: with the lock, then.
    addi    sp, sp, 16
    li      a0, 0
    ret
2:  ld      t0, F_SEPC(a0)      # Resume after the ecall (as trap_handler
    addi    t0, t0, 4           # does).
    sd      t0, F_SEPC(a0)
    call    syscall_handle
    li      a0, 1
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
1:  li      a0, 0
    ret

# -----------------------------------------------------------------------------
# syscall_handle: run the system call described by a trap frame.
#   a0 = the trap frame
# -----------------------------------------------------------------------------
syscall_handle:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0              # s0 = frame

    ld      t0, F_A7(s0)        # t0 = system call number
    li      a0, -1
    li      t1, SYS_COUNT       # Unknown number: return -1. (Unsigned
    bgeu    t0, t1, 1f          # compare: a "negative" number is huge.)
    la      t1, syscall_table   # Same trick as the shell's command table:
    slli    t0, t0, 3           # an array of function addresses.
    add     t1, t1, t0
    ld      t1, 0(t1)
    ld      a0, F_A0(s0)        # The arguments, as the program left them.
    ld      a1, F_A1(s0)
    ld      a2, F_A2(s0)
    ld      a3, F_A3(s0)
    jalr    t1
1:  sd      a0, F_A0(s0)        # The result goes into the program's a0.
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- 0: exit(code) -----------------------------------------------------------
sys_exit:
    j       proc_exit           # Never returns.

# --- 1: write(text, length) --------------------------------------------------
# Since step 35: write_fd(1, text, length), to the standard output. It's
# the terminal, unless the shell made it a file (step 36).
sys_write:
    mv      a2, a1
    mv      a1, a0
    li      a0, 1
    j       sys_write_fd

# --- 2: getc() ---------------------------------------------------------------
# Only the foreground process gets keys. A background one gets -1 at once:
# otherwise two programs would compete for every key you type.
sys_getc:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      a0, -1              # A pipe (step 112): a byte from it, when
    call    stdin_getc          # one comes.
    li      t0, -3
    bne     a0, t0, 2f
    call    proc_is_foreground  # The console:
    beqz    a0, 1f
    call    console_getc        # Waits for a key; -1 if Ctrl-C was pressed.
    j       2f
1:  li      a0, -1
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# stdin_getc: getc from the standard input, if it isn't the console (step
# 112: a Terminal window's pipe). file_getc(table, fds, ms).
#   a0 = milliseconds (-1: for ever) -> a0 = the byte, -1 (the end), -2
#   (none in time), or -3 (the standard input is the console)
stdin_getc:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    call    proc_files
    mv      a1, a0
    la      a0, file_table
    mv      a2, s0
    call    file_getc
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- 3: read_file(name, name_length, buffer, size) ---------------------------
sys_read_file:
    addi    sp, sp, -NAME_FRAME
    sd      ra, NAME_SIZE + 24(sp)
    sd      s1, NAME_SIZE + 8(sp)
    sd      s2, NAME_SIZE + 0(sp)
    mv      s1, a2              # s1 = buffer
    mv      s2, a3              # s2 = size
    mv      a2, sp              # The name goes on our stack (copy_name).
    call    copy_name
    bnez    a0, 1f              # (An error: return it.)
    mv      a0, s1
    mv      a1, s2
    call    check_user_write
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 1f
    mv      a0, sp
    mv      a1, s1
    mv      a2, s2
    call    fs_read
1:  ld      ra, NAME_SIZE + 24(sp)
    ld      s1, NAME_SIZE + 8(sp)
    ld      s2, NAME_SIZE + 0(sp)
    addi    sp, sp, NAME_FRAME
    ret

# --- 4: write_file(name, name_length, data, length) --------------------------
sys_write_file:
    addi    sp, sp, -NAME_FRAME
    sd      ra, NAME_SIZE + 24(sp)
    sd      s1, NAME_SIZE + 8(sp)
    sd      s2, NAME_SIZE + 0(sp)
    mv      s1, a2              # s1 = data
    mv      s2, a3              # s2 = length
    mv      a2, sp
    call    copy_name
    bnez    a0, 1f
    mv      a0, s1
    mv      a1, s2
    call    check_user_range
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 1f
    mv      a0, sp
    mv      a1, s1
    mv      a2, s2
    call    fs_write            # Returns an error code, 0 = OK...
    neg     a0, a0              # ...that we make negative.
1:  ld      ra, NAME_SIZE + 24(sp)
    ld      s1, NAME_SIZE + 8(sp)
    ld      s2, NAME_SIZE + 0(sp)
    addi    sp, sp, NAME_FRAME
    ret

# --- 5: uptime() -------------------------------------------------------------
sys_uptime:
    rdtime  a0                  # The timer counts at 10 MHz:
    li      t0, 10000           # 10000 counts = 1 millisecond.
    divu    a0, a0, t0
    ret

# --- 34: clock() (step 93) ----------------------------------------------------
# The time of day, from QEMU's virt board's real-time clock (Google's
# "goldfish" RTC): nanoseconds since 1970, in two 32-bit registers. Reading
# the low half first makes it keep the high half of that same moment, for
# the second read: the two halves can't come from two different times.
.equ RTC_BASE,          0x00101000
sys_clock:
    li      t0, RTC_BASE
    lwu     t1, 0(t0)           # TIME_LOW: first
    lwu     t2, 4(t0)           # TIME_HIGH
    slli    t2, t2, 32
    or      t1, t1, t2
    li      t0, 1000000000
    divu    a0, t1, t0          # -> seconds
    ret

# --- 35: power(how) (step 95) -------------------------------------------------
# What the shell's shutdown and reboot do, for a program: the desktop's
# "Shut Down" menu. The disk needs nothing first: the block cache writes
# through (step 50).
sys_power:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    bnez    a0, 1f
    la      a0, msg_power_off
    call    uart_puts
    call    sbi_shutdown        # Doesn't return if it worked.
    j       2f
1:  la      a0, msg_restart
    call    uart_puts
    call    sbi_reboot
2:  li      a0, -1
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- 36: share(key, size), 37: unshare(address) (step 98) ------------------
# Memory that processes share: share.hob does the work, with the table
# (proc.s), interrupts off: it holds a spin lock, and a hart mustn't be
# switched to another process that wants the same lock while it does.
sys_share:
    mv      a2, a1
    mv      a1, a0
    la      a0, share_table
    la      t2, share
    j       with_interrupts_off

sys_unshare:
    mv      a1, a0
    la      a0, share_table
    la      t2, unshare

# with_interrupts_off: call t2 (a0 to a2 for it), interrupts off.
with_interrupts_off:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    csrrci  t0, sstatus, SSTATUS_SIE
    andi    t0, t0, SSTATUS_SIE
    sd      t0, 0(sp)
    jalr    t2
    ld      t0, 0(sp)
    csrs    sstatus, t0
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- 6: sbrk(bytes) ----------------------------------------------------------
sys_sbrk:
    j       proc_sbrk

# --- 7: sleep(milliseconds) --------------------------------------------------
sys_sleep:
    addi    sp, sp, -16         # Step 31: show the screen's changes before
    sd      ra, 8(sp)           # a pause (a program often draws, then
    call    display_flush       # sleeps). display_flush keeps a0.
    ld      ra, 8(sp)
    addi    sp, sp, 16
    j       proc_sleep_ms       # Other processes run meanwhile.

# --- 8: getc_timeout(milliseconds) -------------------------------------------
sys_getc_timeout:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      t0, -1              # (-1 would mean "forever" for the kernel's
    bne     a0, t0, 4f          # functions: a program wanting that calls
    li      a0, 0               # getc. Treat it as 0.)
4:  mv      s0, a0
    call    stdin_getc          # A pipe (step 112)?
    li      t0, -3
    bne     a0, t0, 3f
    call    proc_is_foreground  # The console.
    beqz    a0, 1f
    mv      a0, s0
2:  call    console_getc_timeout
    j       3f
1:  li      a0, -1
3:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- 12: open(name, name_length, mode) ---------------------------------------
sys_open:
    addi    sp, sp, -NAME_FRAME_16
    sd      ra, NAME_SIZE + 8(sp)
    sd      s0, NAME_SIZE + 0(sp)
    mv      s0, a2              # s0 = mode
    mv      a2, sp
    call    copy_name
    bnez    a0, 1f
    call    proc_files          # file_open(table, fds, name, mode)
    mv      a1, a0
    la      a0, file_table
    mv      a2, sp
    mv      a3, s0
    call    file_open
1:  ld      ra, NAME_SIZE + 8(sp)
    ld      s0, NAME_SIZE + 0(sp)
    addi    sp, sp, NAME_FRAME_16
    ret

# --- 13: close(fd) ------------------------------------------------------------
sys_close:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    call    proc_files          # file_close(table, fds, fd)
    mv      a1, a0
    la      a0, file_table
    mv      a2, s0
    call    file_close
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- 40: terminal(fd, mark) (step 111) ------------------------------------------
sys_terminal:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1
    call    proc_files          # file_terminal(table, fds, fd, mark)
    mv      a1, a0
    la      a0, file_table
    mv      a2, s0
    mv      a3, s1
    call    file_terminal
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# --- 41: network(info, set) (step 125) -----------------------------------------
# The network's addresses: read, or set by dhcp. 40 bytes, the program's:
# checked as if the kernel wrote them (set reads them; get writes them).
sys_network:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1
    li      a1, 40
    call    check_user_write
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 1f
    mv      a0, s0
    mv      a1, s1
    call    net_config          # (network.s: none without a card)
1:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# --- 42: system(info) (step 132) ----------------------------------------------
# What desk's About window shows: 4 numbers of 8 bytes, the program's: the
# pages of 4 KiB the kernel manages (page.s) and how many are free now;
# the disk's blocks of 512 bytes for files' contents, and how many are
# free (fs.s). Each number is true when it's read: another hart may
# change it the next moment.
sys_system:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    li      a1, 32
    call    check_user_write
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 1f
    call    fs_space
    sd      a0, 16(s0)
    sd      a1, 24(s0)
    la      t0, pages_total
    ld      t0, 0(t0)
    sd      t0, 0(s0)
    la      t0, pages_free
    ld      t0, 0(t0)
    sd      t0, 8(s0)
    li      a0, 0
1:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- 14: read(fd, buffer, size) and 15: write_fd(fd, data, length) -----------
# The same, but for the function file.hob runs. The memory is checked first:
# it must all be the program's.
sys_read:
    la      a3, file_read
    j       1f
# --- 38: try_write(fd, data, length) (step 103) ---------------------------------
# As write_fd, without waiting for room, or stopping the caller.
sys_try_write:
    la      a3, file_try_write
    j       1f
sys_write_fd:
    la      a3, file_write
1:  addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0              # s0 = fd
    mv      s1, a1              # s1 = memory
    mv      s2, a2              # s2 = size
    mv      s3, a3              # s3 = the function
    mv      a0, a1
    mv      a1, a2
    la      t0, file_read       # read writes in the memory: its pages,
    beq     s3, t0, 3f          # ready for it (step 75).
    call    check_user_range
    j       4f
3:  call    check_user_write
4:  mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 2f
    call    proc_files          # function(table, fds, fd, memory, size)
    mv      a1, a0
    la      a0, file_table
    mv      a2, s0
    mv      a3, s1
    mv      a4, s2
    jalr    s3
2:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# --- 16: socket(protocol, ip, port, local_port) ------------------------------
# file_socket(table, fds, protocol, ip, port, local_port). (step 41)
sys_socket:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      a0, 0(sp)
    sd      a1, 8(sp)
    sd      a2, 16(sp)
    sd      a3, 24(sp)
    call    proc_files
    mv      a1, a0
    la      a0, file_table
    ld      a2, 0(sp)
    ld      a3, 8(sp)
    ld      a4, 16(sp)
    ld      a5, 24(sp)
    call    file_socket
    ld      ra, 40(sp)
    addi    sp, sp, 48
    ret

# --- 17: accept(fd) -----------------------------------------------------------
# file_accept(table, fds, fd). (step 42)
sys_accept:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      a0, 0(sp)
    call    proc_files
    mv      a1, a0
    la      a0, file_table
    ld      a2, 0(sp)
    call    file_accept
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- 18: spawn(request) -------------------------------------------------------
# spawn_program(table, fds, request), once the request is checked: it must
# be in the program's memory. (step 43)
sys_spawn:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    li      a1, SPAWN_SIZE
    call    check_user_range
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 1f
    call    proc_files
    mv      a1, a0
    la      a0, file_table
    mv      a2, s0
    call    spawn_program
1:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- 19: wait(pid) -------------------------------------------------------------
sys_wait:
    j       proc_wait_child

# --- 20: pipe(ends) ------------------------------------------------------------
# file_pipe_fds(table, fds, ends), once ends is checked: 2 numbers, 16 bytes.
sys_pipe:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    li      a1, 16
    call    check_user_write
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 1f
    call    proc_files
    mv      a1, a0
    la      a0, file_table
    mv      a2, s0
    call    file_pipe_fds
1:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- 21: chdir(path), 24: mkdir(path), 25: remove(path) -----------------------
# The same: copy the path, and call fs.s's function with it. It returns an
# error code, 0 = OK, that we make negative.
sys_chdir:
    la      a2, fs_chdir
    j       path_call
sys_mkdir:
    la      a2, fs_mkdir
    j       path_call
sys_remove:
    la      a2, fs_delete
path_call:
    addi    sp, sp, -NAME_FRAME_16
    sd      ra, NAME_SIZE + 8(sp)
    sd      s0, NAME_SIZE + 0(sp)
    mv      s0, a2              # s0 = the function
    mv      a2, sp
    call    copy_name
    bnez    a0, 1f
    mv      a0, sp
    jalr    s0
    neg     a0, a0
1:  ld      ra, NAME_SIZE + 8(sp)
    ld      s0, NAME_SIZE + 0(sp)
    addi    sp, sp, NAME_FRAME_16
    ret

# --- 53: chown(path, length, user) (step 206) -----------------------------
# Give a file to another user: only root may (else anyone could give
# theirs away, or take someone else's).
sys_chown:
    addi    sp, sp, -NAME_FRAME_16
    sd      ra, NAME_SIZE + 8(sp)
    sd      s0, NAME_SIZE + 0(sp)
    mv      s0, a2              # s0 = the user
    mv      a2, sp
    call    copy_name
    bnez    a0, 1f
    call    proc_user
    li      t0, -ERR_NOT_ALLOWED
    bnez    a0, 2f              # Not root.
    li      t1, OWNER_MOST
    bgtu    s0, t1, 2f          # (Unsigned: below 0 too.)
    mv      a0, sp
    mv      a1, s0
    call    fs_chown
    neg     a0, a0
    j       1f
2:  mv      a0, t0
1:  ld      ra, NAME_SIZE + 8(sp)
    ld      s0, NAME_SIZE + 0(sp)
    addi    sp, sp, NAME_FRAME_16
    ret

# --- 54: chmod(path, length, deny, allow) (step 207) ------------------------
# What others may do with a file: fs_chmod checks it's ours.
sys_chmod:
    addi    sp, sp, -NAME_FRAME
    sd      ra, NAME_SIZE + 24(sp)
    sd      s0, NAME_SIZE + 16(sp)
    sd      s1, NAME_SIZE + 8(sp)
    mv      s0, a2              # s0, s1 = deny, allow
    mv      s1, a3
    mv      a2, sp
    call    copy_name
    bnez    a0, 1f
    mv      a0, sp
    mv      a1, s0
    mv      a2, s1
    call    fs_chmod
    neg     a0, a0
1:  ld      ra, NAME_SIZE + 24(sp)
    ld      s0, NAME_SIZE + 16(sp)
    ld      s1, NAME_SIZE + 8(sp)
    addi    sp, sp, NAME_FRAME
    ret

# --- 48: symlink(target, length, path, length) (step 189) -----------------
# A link at path, to target: fs_symlink, both copied as sys_rename does.
sys_symlink:
    addi    sp, sp, -(2 * NAME_SIZE + 32)
    sd      ra, 2 * NAME_SIZE + 24(sp)
    sd      s0, 2 * NAME_SIZE + 16(sp)
    sd      s1, 2 * NAME_SIZE + 8(sp)
    mv      s0, a2              # s0, s1 = the link's path, its length
    mv      s1, a3
    mv      a2, sp
    call    copy_name
    bnez    a0, 1f
    mv      a0, s0
    mv      a1, s1
    addi    a2, sp, NAME_SIZE
    call    copy_name
    bnez    a0, 1f
    mv      a0, sp
    addi    a1, sp, NAME_SIZE
    call    fs_symlink
    neg     a0, a0
1:  ld      ra, 2 * NAME_SIZE + 24(sp)
    ld      s0, 2 * NAME_SIZE + 16(sp)
    ld      s1, 2 * NAME_SIZE + 8(sp)
    addi    sp, sp, 2 * NAME_SIZE + 32
    ret

# --- 49: read_link(path, length, buffer, size) (step 189) -------------------
# Where a link points, into the buffer, as much as fits -> its length, or
# -error (-28: not a link). links.hob's link_read reads it into the second
# NAME_SIZE bytes; then it's copied out.
sys_read_link:
    addi    sp, sp, -(2 * NAME_SIZE + 32)
    sd      ra, 2 * NAME_SIZE + 24(sp)
    sd      s0, 2 * NAME_SIZE + 16(sp)
    sd      s1, 2 * NAME_SIZE + 8(sp)
    mv      s0, a2              # s0, s1 = the buffer, its size
    mv      s1, a3
    mv      a2, sp
    call    copy_name
    bnez    a0, 3f
    mv      a0, s0
    mv      a1, s1
    call    check_user_write
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 3f
    mv      a0, sp
    addi    a1, sp, NAME_SIZE
    call    fs_read_link
    bltz    a0, 3f
    mv      t0, a0              # t0 = what's copied: all, or what fits
    bleu    t0, s1, 1f
    mv      t0, s1
1:  li      t1, 0
2:  beq     t1, t0, 3f
    addi    t2, sp, NAME_SIZE
    add     t2, t2, t1
    lbu     t3, 0(t2)
    add     t2, s0, t1
    sb      t3, 0(t2)
    addi    t1, t1, 1
    j       2b
3:  ld      ra, 2 * NAME_SIZE + 24(sp)
    ld      s0, 2 * NAME_SIZE + 16(sp)
    ld      s1, 2 * NAME_SIZE + 8(sp)
    addi    sp, sp, 2 * NAME_SIZE + 32
    ret

# --- 39: rename(path, new path) ---------------------------------------------
# path_call with two paths: both copied, each in its NAME_SIZE bytes.
sys_rename:
    addi    sp, sp, -(2 * NAME_SIZE + 32)
    sd      ra, 2 * NAME_SIZE + 24(sp)
    sd      s0, 2 * NAME_SIZE + 16(sp)
    sd      s1, 2 * NAME_SIZE + 8(sp)
    mv      s0, a2              # s0, s1 = the new path, its length
    mv      s1, a3
    mv      a2, sp
    call    copy_name
    bnez    a0, 1f
    mv      a0, s0
    mv      a1, s1
    addi    a2, sp, NAME_SIZE
    call    copy_name
    bnez    a0, 1f
    mv      a0, sp
    addi    a1, sp, NAME_SIZE
    call    fs_rename
    neg     a0, a0
1:  ld      ra, 2 * NAME_SIZE + 24(sp)
    ld      s0, 2 * NAME_SIZE + 16(sp)
    ld      s1, 2 * NAME_SIZE + 8(sp)
    addi    sp, sp, 2 * NAME_SIZE + 32
    ret

# --- 22: getcwd(buffer, size) ---------------------------------------------------
# Copy the current folder's path, as much as fits (no 0 after it: a Hob
# program knows the length). The kernel keeps "" for the root: that's "/".
sys_getcwd:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0              # s0 = buffer
    mv      s1, a1              # s1 = size
    call    check_user_write
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 4f
    call    proc_cwd
    lbu     t0, 0(a0)
    bnez    t0, 1f
    la      a0, root_path_text
1:  li      t0, 0               # t0 = index
2:  add     t1, a0, t0
    lbu     t1, 0(t1)
    beqz    t1, 3f
    bgeu    t0, s1, 5f          # (No room left for it: just count it.)
    add     t2, s0, t0
    sb      t1, 0(t2)
5:  addi    t0, t0, 1
    j       2b
3:  mv      a0, t0
4:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# --- 23: list(path, buffer, count) ----------------------------------------------
# fs_entries(path, buffer, count), once the buffer is checked: count
# entries of LIST_SIZE bytes. (count is checked first, so that count *
# LIST_SIZE can't wrap around.)
sys_list:
    addi    sp, sp, -NAME_FRAME
    sd      ra, NAME_SIZE + 24(sp)
    sd      s1, NAME_SIZE + 8(sp)
    sd      s2, NAME_SIZE + 0(sp)
    mv      s1, a2              # s1 = buffer
    mv      s2, a3              # s2 = count
    mv      a2, sp
    call    copy_name
    bnez    a0, 1f
    li      a0, -FS_BAD_ADDRESS
    li      t0, LIST_MAX
    bgeu    s2, t0, 1f          # (Unsigned: refuses a "negative" count.)
    mv      a0, s1
    li      t0, LIST_SIZE
    mul     a1, s2, t0
    call    check_user_write
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 1f
    mv      a0, sp
    mv      a1, s1
    mv      a2, s2
    call    fs_entries
1:  ld      ra, NAME_SIZE + 24(sp)
    ld      s1, NAME_SIZE + 8(sp)
    ld      s2, NAME_SIZE + 0(sp)
    addi    sp, sp, NAME_FRAME
    ret

# --- 28: processes(buffer, count) -------------------------------------------
# proc_entries(buffer, count), once the buffer is checked (count first, as
# for list).
sys_processes:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1
    li      a0, -FS_BAD_ADDRESS
    li      t0, PS_MAX
    bgeu    s1, t0, 1f
    mv      a0, s0
    li      t0, PS_SIZE
    mul     a1, s1, t0
    call    check_user_write
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 1f
    mv      a0, s0
    mv      a1, s1
    call    proc_entries
1:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# --- 29: harts(buffer, count) -------------------------------------------------
# hart_entries(buffer, count), once the buffer is checked (step 49).
sys_harts:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1
    li      a0, -FS_BAD_ADDRESS
    li      t0, HS_MAX
    bgeu    s1, t0, 1f
    mv      a0, s0
    li      t0, HS_SIZE
    mul     a1, s1, t0
    call    check_user_write
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 1f
    mv      a0, s0
    mv      a1, s1
    call    hart_entries
1:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# --- 31: shutdown(fd) ----------------------------------------------------------
# file_shutdown(our descriptors, fd) (step 86).
sys_shutdown:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    call    proc_files
    mv      a1, s0
    call    file_shutdown
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- 30: poll(fds, count, ms) ---------------------------------------------------
# file_poll(table, our descriptors, fds, count, ms), once the list is
# checked: 1 to 32 descriptors of 8 bytes (step 85; 8 until step 99, 16
# until step 104).
sys_poll:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    li      a0, -ERR_BAD_FD
    addi    t0, s1, -1          # count - 1, unsigned, below 32?
    li      t1, 32
    bgeu    t0, t1, 1f
    mv      a0, s0
    slli    a1, s1, 3
    call    check_user_range
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 1f
    call    proc_files
    mv      a1, a0
    la      a0, file_table
    mv      a2, s0
    mv      a3, s1
    mv      a4, s2
    call    file_poll
1:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# copy_name: copy a file name from the program's memory into the kernel,
# and put a zero after it for the file system's functions.
#   a0 = the name's address, in the program's memory, a1 = its length,
#   a2 = where to copy it: NAME_SIZE bytes, on the caller's stack
#   returns a0 = 0, or -FS_BAD_NAME (too long, or contains a zero byte),
#           or -FS_BAD_ADDRESS (not all in the program's memory)
#
# Why copy it, rather than use it where it is? Because then nothing can
# change it while the kernel is using it, and the file system functions only
# ever see kernel memory.
#
# The length is checked FIRST: a huge length could wrap around in the range
# check's addition, and a name can't be longer than NAME_SIZE anyway. A zero
# byte inside the name is refused too: "a\0b" would quietly open "a".
#
# Until step 51 the copy went to one place, name_buf, for every process:
# a system call ran from start to end without another running meanwhile.
# Now it may sleep (for the disk, for the file system's lock), and another
# process's name would replace ours. So each one keeps its own: on its
# kernel stack.
# -----------------------------------------------------------------------------
copy_name:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0              # s0 = source
    mv      s1, a1              # s1 = length
    mv      s2, a2              # s2 = destination
    li      t0, NAME_SIZE       # Unsigned: a "negative" length is huge,
    bgeu    s1, t0, .Lname_bad  # so this refuses it too.
    call    check_user_range    # a0, a1 are still the address and length.
    beqz    a0, .Lname_bad_address
    mv      t2, s2
    li      t3, 0               # t3 = index
1:  beq     t3, s1, 2f
    add     t0, s0, t3
    lbu     t1, 0(t0)
    beqz    t1, .Lname_bad
    add     t0, t2, t3
    sb      t1, 0(t0)
    addi    t3, t3, 1
    j       1b
2:  add     t0, t2, s1          # The zero after it.
    sb      zero, 0(t0)
    li      a0, 0
    j       3f
.Lname_bad:
    li      a0, -FS_BAD_NAME
    j       3f
.Lname_bad_address:
    li      a0, -FS_BAD_ADDRESS
3:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

.section .rodata
.balign 8
syscall_table:
    .dword sys_exit, sys_write, sys_getc, sys_read_file
    .dword sys_write_file, sys_uptime, sys_sbrk, sys_sleep
    .dword sys_getc_timeout, display_take, display_present, display_key
    .dword sys_open, sys_close, sys_read, sys_write_fd
    .dword sys_socket, sys_accept, sys_spawn, sys_wait
    .dword sys_pipe, sys_chdir, sys_getcwd, sys_list
    .dword sys_mkdir, sys_remove, proc_catch_ctrl_c, proc_kill_child
    .dword sys_processes, sys_harts, sys_poll, sys_shutdown
    .dword proc_fork, display_mouse, sys_clock, sys_power
    .dword sys_share, sys_unshare, sys_try_write, sys_rename
    .dword sys_terminal, sys_network, sys_system, sys_sound
    .dword sys_tone, proc_nice, sys_debug, sys_hostname
    .dword sys_symlink, sys_read_link, proc_give_foreground, proc_user
    .dword proc_set_user, sys_chown, sys_chmod

msg_power_off:  .asciz "Powering off. Bye!\r\n"
msg_restart:    .asciz "Rebooting...\r\n"
root_path_text: .asciz "/"

