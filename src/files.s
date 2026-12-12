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
# (docs/35-file-descriptors.md)
# =============================================================================

.equ FILES_ROOM,    24576       # Room for file.hob's Files structure

.section .text
.global files_init
.global files_exit
.global file_table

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

.section .rodata
msg_room:   .asciz "files.s: FILES_ROOM is too small for file.hob's table"

.section .bss
.balign 8
file_table: .space FILES_ROOM
