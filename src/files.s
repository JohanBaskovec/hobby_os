# =============================================================================
# files.s - the open files: their table, between the kernel's assembly and
# file.hob (step 35)
# =============================================================================
#
# file.hob, in Hob, does the work: open, read, write, close. A part of the
# kernel in Hob has no global variables, so the table of open files lives
# here, in the .bss, and file.hob gets its address. Here too: the moments
# the rest of the kernel calls it. At boot (files_init), when a process is
# created (proc_spawn: its descriptors, from file_table's "spawn") and when
# it ends (proc_exit: whatever it left open is closed).
#
# And the CAPTURE (step 36): while one of the shell's own commands runs with
# its output redirected ("ls > list.txt"), uart_putc gives what it prints to
# capture_putc, which writes it into the file.
# (docs/35-file-descriptors.md, docs/36-redirection.md)
# =============================================================================

.equ FILES_ROOM,    24576       # Room for file.hob's Files structure

.include "hart.inc"

.section .text
.global files_init
.global files_exit
.global file_table
.global shell_capture
.global capture_proc
.global capture_set
.global capture_putc

# files_init: an empty table, and the console for descriptors 0, 1, 2.
files_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, file_table
    li      a1, FILES_ROOM
    call    files_setup
    bnez    a0, 1f
    la      a0, msg_room        # (A bigger Files structure needs more
    call    panic               # room here.)
1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# files_exit: the running process ends: close its files.
files_exit:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    proc_files
    mv      a1, a0
    la      a0, file_table
    call    file_close_all
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# capture_set: a0 = the File to capture uart_putc into, or 0 to stop.
# Only what the process calling it prints is captured (step 51).
capture_set:
    la      t0, shell_capture
    sd      a0, 0(t0)
    ld      t1, H_PROC(tp)
    la      t0, capture_proc
    sd      t1, 0(t0)
    ret

# -----------------------------------------------------------------------------
# capture_putc: uart_putc, while the output is captured. It may change t0
# and t1 only, like uart_putc: so it saves every other register file.hob
# may change.
#   a0 = the character. A "\r" is left out: a file's lines end with "\n".
# -----------------------------------------------------------------------------
capture_putc:
    li      t0, '\r'
    beq     a0, t0, 1f
    addi    sp, sp, -128
    sd      ra, 0(sp)
    sd      t2, 8(sp)
    sd      t3, 16(sp)
    sd      t4, 24(sp)
    sd      t5, 32(sp)
    sd      t6, 40(sp)
    sd      a0, 48(sp)
    sd      a1, 56(sp)
    sd      a2, 64(sp)
    sd      a3, 72(sp)
    sd      a4, 80(sp)
    sd      a5, 88(sp)
    sd      a6, 96(sp)
    sd      a7, 104(sp)
    mv      a1, a0              # file_put_char(file, c)
    la      t0, shell_capture
    ld      a0, 0(t0)
    call    file_put_char
    ld      ra, 0(sp)
    ld      t2, 8(sp)
    ld      t3, 16(sp)
    ld      t4, 24(sp)
    ld      t5, 32(sp)
    ld      t6, 40(sp)
    ld      a0, 48(sp)
    ld      a1, 56(sp)
    ld      a2, 64(sp)
    ld      a3, 72(sp)
    ld      a4, 80(sp)
    ld      a5, 88(sp)
    ld      a6, 96(sp)
    ld      a7, 104(sp)
    addi    sp, sp, 128
1:  ret

.section .rodata
msg_room:   .asciz "files.s: FILES_ROOM is too small for file.hob's table"

.section .bss
.balign 8
shell_capture: .dword 0         # The File uart_putc writes into, or 0
capture_proc:  .dword 0         # ...for what this process prints
file_table: .space FILES_ROOM
