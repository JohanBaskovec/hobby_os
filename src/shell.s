# =============================================================================
# shell.s - a small command shell
# =============================================================================
#
# The shell loops forever:
#   1. print a prompt
#   2. read a line, letting the user edit it (backspace, Ctrl-C)
#   3. split it into a command name and its arguments
#   4. look the name up in the command table and run the matching function
#
# Adding a command = writing its function + adding one line to the table at
# the end of this file.
# =============================================================================

.include "riscv.inc"

.equ LINE_MAX,  128             # Longest line we accept, including the final 0
.equ HELP_COL,  21              # Column where descriptions start in "help"

# Command table: one record of 4 addresses (32 bytes) per command.
.equ CMD_NAME,      0           # What the user types
.equ CMD_USAGE,     8           # How "help" shows it, with its arguments
.equ CMD_DESC,      16          # What "help" says it does
.equ CMD_FUNC,      24          # The function to run (receives a0 = arguments)
.equ CMD_SIZE,      32

.section .text
.global shell_run

# -----------------------------------------------------------------------------
# shell_run: the shell's main loop. Never returns.
# -----------------------------------------------------------------------------
shell_run:
    la      a0, msg_welcome
    call    uart_puts
1:  call    print_prompt
    call    read_line
    call    execute_line
    j       1b

# -----------------------------------------------------------------------------
# print_prompt: "hobby> " in the root folder, else "hobby:/src> ", with the
# current folder.
# -----------------------------------------------------------------------------
print_prompt:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    la      a0, msg_prompt_start
    call    uart_puts
    call    proc_cwd
    mv      s0, a0
    lbu     t0, 0(s0)
    beqz    t0, 1f
    li      a0, ':'
    call    uart_putc
    mv      a0, s0
    call    uart_puts
1:  la      a0, msg_prompt_end
    call    uart_puts
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# read_line: read a line of text into line_buf, echoing and editing it.
#
# Keys handled:
#   Enter       finish the line
#   Backspace   erase the last character
#   Ctrl-C      abandon the line
#   arrows etc. ignored (see below)
#
# Arrow keys and some others don't send one character: they send an "escape
# sequence" like ESC [ A (up arrow). We skip those: after ESC and '[', we
# ignore everything up to the sequence's last character, which is always
# between '@' and '~'.
# -----------------------------------------------------------------------------
.equ KEY_CTRL_C,    3
.equ KEY_BS,        8
.equ KEY_LF,        10
.equ KEY_CR,        13
.equ KEY_ESC,       27
.equ KEY_DEL,       127

.equ ESC_NONE,      0           # Normal typing
.equ ESC_GOT_ESC,   1           # Just received ESC
.equ ESC_IN_SEQ,    2           # Inside ESC [ ... : waiting for the final character

read_line:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)

    la      s0, line_buf        # s0 = the buffer
    li      s1, 0               # s1 = number of characters in it
    li      s2, ESC_NONE        # s2 = escape-sequence state

.Lread_key:
    call    console_getc        # a0 = next key (sleeps until there is one)

    # --- Escape sequences ---
    li      t0, ESC_GOT_ESC
    bne     s2, t0, 1f
    li      s2, ESC_NONE        # After ESC: a '[' starts a sequence,
    li      t0, '['             # anything else ends it.
    bne     a0, t0, .Lread_key
    li      s2, ESC_IN_SEQ
    j       .Lread_key
1:  li      t0, ESC_IN_SEQ
    bne     s2, t0, 2f
    li      t0, '@'             # Inside a sequence: skip until its final
    blt     a0, t0, .Lread_key  # character, '@'..'~'.
    li      t0, '~'
    bgt     a0, t0, .Lread_key
    li      s2, ESC_NONE
    j       .Lread_key
2:  li      t0, KEY_ESC
    bne     a0, t0, 3f
    li      s2, ESC_GOT_ESC
    j       .Lread_key

    # --- Special keys ---
3:  li      t0, KEY_CR
    beq     a0, t0, .Lenter
    li      t0, KEY_LF
    beq     a0, t0, .Lenter
    li      t0, KEY_DEL
    beq     a0, t0, .Lbackspace
    li      t0, KEY_BS
    beq     a0, t0, .Lbackspace
    li      t0, KEY_CTRL_C
    beq     a0, t0, .Lcancel

    # --- Ordinary characters ---
    li      t0, ' '             # Ignore other control characters
    blt     a0, t0, .Lread_key  # (anything below space).
    li      t0, LINE_MAX - 1
    bge     s1, t0, .Lread_key  # Line full: ignore the key.
    add     t0, s0, s1
    sb      a0, 0(t0)           # line_buf[length] = key
    addi    s1, s1, 1
    call    uart_putc           # Echo it, so the user sees it.
    j       .Lread_key

.Lbackspace:
    beqz    s1, .Lread_key      # Nothing to erase.
    addi    s1, s1, -1
    la      a0, msg_erase       # Back one column, overwrite with a space,
    call    uart_puts           # back again.
    j       .Lread_key

.Lcancel:
    li      s1, 0               # Forget the line.
    la      a0, msg_ctrl_c
    call    uart_puts
    j       .Lfinish

.Lenter:
    la      a0, msg_newline
    call    uart_puts

.Lfinish:
    add     t0, s0, s1
    sb      zero, 0(t0)         # Terminate the string.

    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# execute_line: split line_buf into a command and its arguments, then run it.
#
#   "  peek   0x80200000"
#      ^cmd   ^args
# We write a 0 after the command name, so it becomes a string of its own.
#
# A line ending with "&" runs a program in the BACKGROUND: the shell doesn't
# wait for it to finish.
# -----------------------------------------------------------------------------
execute_line:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)

    # Remove spaces at the end, and one "&" (remembered in s3).
    la      a0, line_buf
    call    str_len
    la      t0, line_buf
    add     t1, t0, a0          # t1 = end of the line
    li      s3, 0               # s3 = 1 if it ended with "&"
1:  beq     t1, t0, 3f          # Nothing left.
    lbu     t2, -1(t1)          # The last character.
    li      t3, ' '
    beq     t2, t3, 2f
    li      t3, '&'
    bne     t2, t3, 3f
    bnez    s3, 3f              # (Only one "&".)
    li      s3, 1
2:  addi    t1, t1, -1          # Cut it off.
    sb      zero, 0(t1)
    j       1b
3:
    la      a0, line_buf
    call    skip_spaces
    lbu     t0, 0(a0)
    beqz    t0, .Lexec_done     # Empty line: nothing to do.
    mv      s0, a0              # s0 = start of the command name

    # Find the end of the command name: a space or the end of the line.
    mv      t0, s0
    li      t2, ' '
1:  lbu     t1, 0(t0)
    beqz    t1, 2f              # End of line: there are no arguments.
    beq     t1, t2, 3f          # A space: arguments may follow.
    addi    t0, t0, 1
    j       1b
2:  mv      s1, t0              # s1 = arguments = the empty string at the end
    j       4f
3:  sb      zero, 0(t0)         # Cut the name off here...
    addi    a0, t0, 1
    call    skip_spaces
    mv      s1, a0              # ...arguments start after the spaces.

    # Look the name up in the command table.
4:  la      s2, commands        # s2 = current record
5:  ld      a1, CMD_NAME(s2)
    beqz    a1, .Lunknown       # A zero name marks the end of the table.
    mv      a0, s0
    call    str_equal
    bnez    a0, 6f
    addi    s2, s2, CMD_SIZE    # Next record.
    j       5b

6:  ld      t0, CMD_FUNC(s2)
    mv      a0, s1              # Pass the arguments...
    jalr    t0                  # ...and call the function whose address is in t0.
    j       .Lexec_done

.Lunknown:
    # Not a built-in command: maybe a program on the disk?
    mv      a0, s0
    mv      a1, s1
    mv      a2, s3              # Background or not.
    call    proc_spawn          # a0 = its PID, or an error (negative).
    li      t0, -1
    bne     a0, t0, 12f         # -1: no such file. Then, if the name has no
    mv      a0, s0              # "/" (it isn't a path: "hello", not
    call    root_path           # "work/hello"), try in the root folder:
    beqz    a0, 7f              # "/hello". That's where the programs are.
    mv      a1, s1
    mv      a2, s3
    call    proc_spawn
12: li      t0, -1
    beq     a0, t0, 7f          # -1: no such file.
    li      t0, -2
    beq     a0, t0, 8f          # -2: not enough memory.
    li      t0, -3
    beq     a0, t0, 9f          # -3: too many processes.
    mv      s2, a0              # s2 = PID

    beqz    s3, 10f             # In the background: say so, and carry on.
    la      a0, msg_started
    call    uart_puts
    mv      a0, s2
    call    print_dec
    la      a0, msg_started_end
    call    uart_puts
    j       .Lexec_done

10: mv      a0, s2              # In the foreground: it gets the keyboard,
    call    proc_set_foreground # and we wait (sleeping) until it's done.
    mv      a0, s2
    call    proc_wait
    mv      s2, a0              # s2 = exit code
    li      a0, 0
    call    proc_set_foreground
    beqz    s2, .Lexec_done     # 0: all went well, nothing to say.
    la      a0, msg_exit_code   # Anything else: show the exit code.
    call    uart_puts
    mv      a0, s2
    call    print_signed        # (An exit code can be negative.)
    la      a0, msg_exit_end
    call    uart_puts
    j       .Lexec_done
9:  la      a0, msg_too_many
    call    uart_puts
    j       .Lexec_done
8:  la      a0, msg_no_memory
    call    uart_puts
    j       .Lexec_done
7:  la      a0, msg_unknown
    call    uart_puts
    mv      a0, s0
    call    uart_puts
    la      a0, msg_try_help
    call    uart_puts

.Lexec_done:
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# =============================================================================
# The commands. Each receives a0 = its arguments (possibly an empty string).
# =============================================================================

# --- help: list all commands, straight from the command table ----------------
cmd_help:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)

    la      a0, msg_help_title
    call    uart_puts
    la      s0, commands
1:  ld      t0, CMD_NAME(s0)
    beqz    t0, 3f              # End of the table.
    la      a0, msg_indent
    call    uart_puts
    ld      a0, CMD_USAGE(s0)
    call    uart_puts
    ld      a0, CMD_USAGE(s0)   # Pad with spaces up to HELP_COL, so the
    call    str_len             # descriptions line up.
    li      s1, HELP_COL
    sub     s1, s1, a0
2:  li      a0, ' '
    call    uart_putc
    addi    s1, s1, -1
    bgtz    s1, 2b
    ld      a0, CMD_DESC(s0)
    call    uart_puts
    la      a0, msg_newline
    call    uart_puts
    addi    s0, s0, CMD_SIZE
    j       1b

3:  la      a0, msg_help_programs
    call    uart_puts
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# --- echo: print the arguments back ------------------------------------------
cmd_echo:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    uart_puts           # a0 is already the arguments.
    la      a0, msg_newline
    call    uart_puts
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- uptime: time since boot, from the timer's tick counter ------------------
cmd_uptime:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)

    la      t0, ticks
    ld      s0, 0(t0)
    li      t0, TICK_HZ
    divu    s0, s0, t0          # s0 = seconds since boot
    la      a0, msg_up
    call    uart_puts
    li      t0, 60
    divu    a0, s0, t0          # minutes = seconds / 60
    call    print_dec
    la      a0, msg_min
    call    uart_puts
    li      t0, 60
    remu    a0, s0, t0          # remaining seconds = seconds % 60
    call    print_dec
    la      a0, msg_sec
    call    uart_puts

    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- ps: list the processes ---------------------------------------------------
cmd_ps:
    j       proc_list

# --- kill: stop a process ------------------------------------------------------
cmd_kill:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    parse_dec           # a0 = PID, a1 = 0 if it's a valid number
    bnez    a1, 1f
    beqz    a0, 3f
    call    proc_kill
    beqz    a0, 2f
    la      a0, msg_no_process
    call    uart_puts
    j       2f
1:  la      a0, msg_kill_usage
    call    uart_puts
    j       2f
3:  la      a0, msg_kill_shell
    call    uart_puts
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- clear: ask the terminal to clear its window -----------------------------
# The OS draws nothing itself: it sends an escape sequence that the terminal
# understands. ESC [2J = clear the screen, ESC [H = cursor to the top left.
cmd_clear:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, msg_clear
    call    uart_puts
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- peek: show 64 bytes of memory as hex and as text ------------------------
#   0x0000000080200000: 17 21 00 00 13 01 01 6c  .!.....l
.equ PEEK_LINES,    8
.equ PEEK_PER_LINE, 8

cmd_peek:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)

    call    parse_hex           # a0 = address, a1 = 0 if it was valid
    bnez    a1, .Lpeek_usage
    mv      s0, a0              # s0 = address of the current line

    # Check in the page tables that the first and last bytes are mapped:
    # reading an unmapped address would be a page fault (a kernel panic).
    call    vm_translate
    bltz    a0, .Lpeek_unmapped
    addi    a0, s0, PEEK_LINES * PEEK_PER_LINE - 1
    call    vm_translate
    bltz    a0, .Lpeek_unmapped

    li      s1, PEEK_LINES      # s1 = lines left

.Lpeek_line:
    mv      a0, s0
    call    print_hex
    la      a0, msg_colon
    call    uart_puts

    li      s2, 0               # The bytes in hex
1:  add     t0, s0, s2
    lbu     a0, 0(t0)
    call    print_hex_byte
    li      a0, ' '
    call    uart_putc
    addi    s2, s2, 1
    li      t0, PEEK_PER_LINE
    blt     s2, t0, 1b

    li      a0, ' '
    call    uart_putc
    li      s2, 0               # The same bytes as characters
2:  add     t0, s0, s2
    lbu     a0, 0(t0)
    li      t0, ' '             # Unprintable bytes are shown as '.'
    blt     a0, t0, 3f
    li      t0, '~'
    bgt     a0, t0, 3f
    j       4f
3:  li      a0, '.'
4:  call    uart_putc
    addi    s2, s2, 1
    li      t0, PEEK_PER_LINE
    blt     s2, t0, 2b

    la      a0, msg_newline
    call    uart_puts
    addi    s0, s0, PEEK_PER_LINE
    addi    s1, s1, -1
    bnez    s1, .Lpeek_line
    j       .Lpeek_done

.Lpeek_unmapped:
    la      a0, msg_not_mapped
    call    uart_puts
    j       .Lpeek_done

.Lpeek_usage:
    la      a0, msg_peek_usage
    call    uart_puts

.Lpeek_done:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# root_path: a0 = a name -> a0 = "/" and the name (in path_buf), or 0 if
# the name has a "/" already, or is too long to be a file's name.
root_path:
    la      t1, path_buf
    li      t2, '/'
    sb      t2, 0(t1)
    li      t3, 24              # 23 characters, and the 0.
1:  lbu     t0, 0(a0)
    beq     t0, t2, 2f
    addi    t1, t1, 1
    sb      t0, 0(t1)
    beqz    t0, 3f
    addi    a0, a0, 1
    addi    t3, t3, -1
    bnez    t3, 1b
2:  li      a0, 0
    ret
3:  la      a0, path_buf
    ret

# --- ls: list the files of a folder -------------------------------------------
cmd_ls:
    lbu     t0, 0(a0)
    bnez    t0, 1f
    la      a0, str_dot         # No folder given: the current one.
1:  j       fs_list             # Tail call: fs_list returns to our caller.

# --- cd: change the current folder ----------------------------------------------
cmd_cd:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    lbu     t0, 0(a0)
    bnez    t0, 1f
    la      a0, str_slash       # No folder given: the root.
1:  call    fs_chdir
    beqz    a0, 2f
    call    fs_print_error
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- mkdir: create a folder -----------------------------------------------------
cmd_mkdir:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    lbu     t0, 0(a0)
    beqz    t0, 1f
    call    fs_mkdir
    beqz    a0, 2f
    call    fs_print_error
    j       2f
1:  la      a0, msg_mkdir_usage
    call    uart_puts
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- cat: print a file ------------------------------------------------------------
cmd_cat:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    lbu     t0, 0(a0)
    beqz    t0, 1f              # No name given.
    call    fs_cat
    beqz    a0, 2f
    call    fs_print_error
    j       2f
1:  la      a0, msg_cat_usage
    call    uart_puts
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- rm: delete a file ------------------------------------------------------------
cmd_rm:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    lbu     t0, 0(a0)
    beqz    t0, 1f
    call    fs_delete
    beqz    a0, 2f
    call    fs_print_error
    j       2f
1:  la      a0, msg_rm_usage
    call    uart_puts
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- write: create a file containing one line of text --------------------------
#   write notes.txt Buy milk      ->   notes.txt = "Buy milk\n"
cmd_write:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)

    mv      s0, a0              # s0 = name
    lbu     t0, 0(s0)
    beqz    t0, .Lwrite_usage

    mv      t0, s0              # Find the end of the name.
    li      t2, ' '
1:  lbu     t1, 0(t0)
    beqz    t1, 2f              # No text: an empty file.
    beq     t1, t2, 3f
    addi    t0, t0, 1
    j       1b
2:  mv      s1, t0              # s1 = text (empty), s2 = size 0
    li      s2, 0
    j       4f
3:  sb      zero, 0(t0)         # Cut the name off; the text starts after
    addi    a0, t0, 1           # the spaces.
    call    skip_spaces
    mv      s1, a0
    call    str_len
    mv      s2, a0
    beqz    s2, 4f
    add     t0, s1, s2          # Replace the text's terminating zero with a
    li      t1, '\n'            # new line: files end their lines with "\n".
    sb      t1, 0(t0)
    addi    s2, s2, 1

4:  mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    call    fs_write
    beqz    a0, 5f
    call    fs_print_error
    j       .Lwrite_done
5:  la      a0, msg_wrote
    call    uart_puts
    mv      a0, s2
    call    print_dec
    la      a0, msg_bytes_to
    call    uart_puts
    mv      a0, s0
    call    uart_puts
    la      a0, msg_newline
    call    uart_puts
    j       .Lwrite_done

.Lwrite_usage:
    la      a0, msg_write_usage
    call    uart_puts
.Lwrite_done:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# --- sector: show a raw 512-byte sector of the disk -----------------------------
#   0000: 48 4f 42 42 59 46 53 00 00 10 00 00 01 00 00 00  HOBBYFS.........
.equ SECTOR_SIZE,       512
.equ DUMP_PER_LINE,     16

cmd_sector:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)

    la      t0, disk_present
    ld      t0, 0(t0)
    beqz    t0, .Lsector_no_disk
    call    parse_dec           # Sector numbers are in decimal.
    bnez    a1, .Lsector_usage
    la      t0, disk_sectors
    ld      t0, 0(t0)
    bgeu    a0, t0, .Lsector_usage
    la      a1, sector_buf
    call    disk_read

    li      s0, 0               # s0 = offset of the current line
.Lsector_line:
    srli    a0, s0, 8           # Offset as 4 hex digits
    call    print_hex_byte
    mv      a0, s0
    call    print_hex_byte
    la      a0, msg_colon
    call    uart_puts

    li      s1, 0               # The bytes in hex
1:  la      t0, sector_buf
    add     t0, t0, s0
    add     t0, t0, s1
    lbu     a0, 0(t0)
    call    print_hex_byte
    li      a0, ' '
    call    uart_putc
    addi    s1, s1, 1
    li      t0, DUMP_PER_LINE
    blt     s1, t0, 1b

    li      a0, ' '
    call    uart_putc
    li      s1, 0               # The same bytes as characters
2:  la      t0, sector_buf
    add     t0, t0, s0
    add     t0, t0, s1
    lbu     a0, 0(t0)
    li      t0, ' '
    blt     a0, t0, 3f
    li      t0, '~'
    bleu    a0, t0, 4f
3:  li      a0, '.'
4:  call    uart_putc
    addi    s1, s1, 1
    li      t0, DUMP_PER_LINE
    blt     s1, t0, 2b

    la      a0, msg_newline
    call    uart_puts
    addi    s0, s0, DUMP_PER_LINE
    li      t0, SECTOR_SIZE
    blt     s0, t0, .Lsector_line
    j       .Lsector_done

.Lsector_no_disk:
    la      a0, msg_no_disk
    call    uart_puts
    j       .Lsector_done
.Lsector_usage:
    la      a0, msg_sector_usage
    call    uart_puts
.Lsector_done:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# --- poke: write one byte to memory -------------------------------------------
# It checks that the address is mapped, but NOT that it's writable: writing
# to read-only memory is how you see the hardware protection at work.
cmd_poke:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)

    call    parse_hex           # The address...
    bnez    a1, .Lpoke_usage
    mv      s0, a0
    mv      a0, a2              # ...then, after spaces, the value.
    call    skip_spaces
    call    parse_hex
    bnez    a1, .Lpoke_usage
    li      t0, 255
    bgtu    a0, t0, .Lpoke_usage
    mv      s1, a0

    mv      a0, s0
    call    vm_translate
    bltz    a0, .Lpoke_unmapped
    sb      s1, 0(s0)           # The write itself.
    la      a0, msg_poked
    call    uart_puts
    j       .Lpoke_done

.Lpoke_unmapped:
    la      a0, msg_not_mapped
    call    uart_puts
    j       .Lpoke_done
.Lpoke_usage:
    la      a0, msg_poke_usage
    call    uart_puts
.Lpoke_done:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# --- translate: show how the page tables translate an address -----------------
cmd_translate:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    parse_hex
    bnez    a1, 1f
    call    vm_print_walk
    j       2f
1:  la      a0, msg_translate_usage
    call    uart_puts
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# --- mem: show the memory map and the page allocator's state -----------------
cmd_mem:
    addi    sp, sp, -16
    sd      ra, 8(sp)

    la      a0, label_ram
    la      a1, ram_start
    ld      a1, 0(a1)
    la      a2, ram_end
    ld      a2, 0(a2)
    call    print_range
    la      a0, label_firmware  # Firmware: from the start of RAM to us.
    la      a1, ram_start
    ld      a1, 0(a1)
    la      a2, __kernel_start
    call    print_range
    la      a0, label_kernel    # The kernel: symbols from the linker script.
    la      a1, __kernel_start
    la      a2, __kernel_end
    call    print_range
    la      a0, label_dtb
    la      a1, dtb_start
    ld      a1, 0(a1)
    la      a2, dtb_end
    ld      a2, 0(a2)
    call    print_range

    la      a0, label_pages     # "Pages: 32000 free of 32245 (125 MiB free)"
    call    uart_puts
    la      a0, pages_free
    ld      a0, 0(a0)
    call    print_dec
    la      a0, msg_free_of
    call    uart_puts
    la      a0, pages_total
    ld      a0, 0(a0)
    call    print_dec
    la      a0, msg_open_paren
    call    uart_puts
    la      a0, pages_free
    ld      a0, 0(a0)
    srli    a0, a0, 8           # 256 pages of 4 KiB = 1 MiB
    call    print_dec
    la      a0, msg_mib_free
    call    uart_puts

    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# print_range: print "<label>0x... - 0x...  (size)".
#   a0 = label, a1 = start address, a2 = end address
print_range:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a1
    mv      s1, a2

    call    uart_puts           # The label
    mv      a0, s0
    call    print_hex
    la      a0, msg_dash
    call    uart_puts
    mv      a0, s1
    call    print_hex
    la      a0, msg_open_paren
    call    uart_puts

    sub     s0, s1, s0          # s0 = size in bytes
    srli    a0, s0, 20          # At least 1 MiB? Show MiB, else KiB.
    beqz    a0, 1f
    call    print_dec
    la      a0, msg_mib
    j       2f
1:  srli    a0, s0, 10
    call    print_dec
    la      a0, msg_kib
2:  call    uart_puts

    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# --- alloc: take a page from the page allocator -------------------------------
cmd_alloc:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)

    call    page_alloc
    mv      s0, a0
    bnez    s0, 1f
    la      a0, msg_out_of_memory
    call    uart_puts
    j       2f
1:  la      a0, msg_allocated
    call    uart_puts
    mv      a0, s0
    call    print_hex
    la      a0, msg_newline
    call    uart_puts

2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- free: give a page back to the page allocator -----------------------------
cmd_free:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)

    call    parse_hex           # a0 = address, a1 = 0 if valid
    bnez    a1, 1f
    mv      s0, a0
    call    page_free           # Panics if it isn't a page we manage.
    la      a0, msg_freed
    call    uart_puts
    mv      a0, s0
    call    print_hex
    la      a0, msg_newline
    call    uart_puts
    j       2f
1:  la      a0, msg_free_usage
    call    uart_puts

2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# --- reboot / shutdown: ask the firmware ---------------------------------------
cmd_reboot:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, msg_rebooting
    call    uart_puts
    call    sbi_reboot          # Doesn't return if it worked.
    j       .Lreset_failed

cmd_shutdown:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, msg_powering_off
    call    uart_puts
    call    sbi_shutdown        # Doesn't return if it worked.

.Lreset_failed:
    la      a0, msg_reset_failed
    call    uart_puts
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# =============================================================================
# Data
# =============================================================================
.section .rodata

# The command table. Order here = order in "help". Ends with a zero.
.balign 8
commands:
    .dword name_help,     name_help,      desc_help,     cmd_help
    .dword name_echo,     usage_echo,     desc_echo,     cmd_echo
    .dword name_uptime,   name_uptime,    desc_uptime,   cmd_uptime
    .dword name_clear,    name_clear,     desc_clear,    cmd_clear
    .dword name_peek,     usage_peek,     desc_peek,     cmd_peek
    .dword name_poke,     usage_poke,     desc_poke,     cmd_poke
    .dword name_translate,usage_translate,desc_translate,cmd_translate
    .dword name_ls,       usage_ls,       desc_ls,       cmd_ls
    .dword name_cd,       usage_cd,       desc_cd,       cmd_cd
    .dword name_mkdir,    usage_mkdir,    desc_mkdir,    cmd_mkdir
    .dword name_cat,      usage_cat,      desc_cat,      cmd_cat
    .dword name_write,    usage_write,    desc_write,    cmd_write
    .dword name_rm,       usage_rm,       desc_rm,       cmd_rm
    .dword name_sector,   usage_sector,   desc_sector,   cmd_sector
    .dword name_ps,       name_ps,        desc_ps,       cmd_ps
    .dword name_kill,     usage_kill,     desc_kill,     cmd_kill
    .dword name_mem,      name_mem,       desc_mem,      cmd_mem
    .dword name_alloc,    name_alloc,     desc_alloc,    cmd_alloc
    .dword name_free,     usage_free,     desc_free,     cmd_free
    .dword name_reboot,   name_reboot,    desc_reboot,   cmd_reboot
    .dword name_shutdown, name_shutdown,  desc_shutdown, cmd_shutdown
    .dword 0

name_help:      .asciz "help"
desc_help:      .asciz "show this list"
name_echo:      .asciz "echo"
usage_echo:     .asciz "echo <text>"
desc_echo:      .asciz "print the text"
name_uptime:    .asciz "uptime"
desc_uptime:    .asciz "time since boot"
name_clear:     .asciz "clear"
desc_clear:     .asciz "clear the screen"
name_peek:      .asciz "peek"
usage_peek:     .asciz "peek <address>"
desc_peek:      .asciz "show 64 bytes of memory (hex address)"
name_ls:        .asciz "ls"
usage_ls:       .asciz "ls [folder]"
desc_ls:        .asciz "list the files of a folder"
name_cd:        .asciz "cd"
usage_cd:       .asciz "cd [folder]"
desc_cd:        .asciz "go into a folder (.. = up, / = the root)"
name_mkdir:     .asciz "mkdir"
usage_mkdir:    .asciz "mkdir <folder>"
desc_mkdir:     .asciz "create a folder"
name_cat:       .asciz "cat"
usage_cat:      .asciz "cat <file>"
desc_cat:       .asciz "print a file"
name_write:     .asciz "write"
usage_write:    .asciz "write <file> <text>"
desc_write:     .asciz "create a file with a line of text"
name_rm:        .asciz "rm"
usage_rm:       .asciz "rm <file>"
desc_rm:        .asciz "delete a file, or an empty folder"
name_sector:    .asciz "sector"
usage_sector:   .asciz "sector <number>"
desc_sector:    .asciz "show a raw sector of the disk"
name_poke:      .asciz "poke"
usage_poke:     .asciz "poke <addr> <byte>"
desc_poke:      .asciz "write one byte to memory (hex)"
name_translate: .asciz "translate"
usage_translate:.asciz "translate <addr>"
desc_translate: .asciz "show how an address is translated"
name_ps:        .asciz "ps"
desc_ps:        .asciz "list the running programs"
name_kill:      .asciz "kill"
usage_kill:     .asciz "kill <pid>"
desc_kill:      .asciz "stop a program"
name_mem:       .asciz "mem"
desc_mem:       .asciz "show the memory map and free pages"
name_alloc:     .asciz "alloc"
desc_alloc:     .asciz "allocate a page of memory"
name_free:      .asciz "free"
usage_free:     .asciz "free <address>"
desc_free:      .asciz "give a page back"
name_reboot:    .asciz "reboot"
desc_reboot:    .asciz "restart the computer"
name_shutdown:  .asciz "shutdown"
desc_shutdown:  .asciz "power off (this quits QEMU)"

msg_welcome:      .asciz "\r\nWelcome to hobby_os! Type 'help' to see the commands.\r\n\r\n"
msg_prompt_start: .asciz "hobby"
msg_prompt_end:   .asciz "> "
str_dot:          .asciz "."
str_slash:        .asciz "/"
msg_newline:      .asciz "\r\n"
msg_erase:        .asciz "\b \b"
msg_ctrl_c:       .asciz "^C\r\n"
msg_unknown:      .asciz "Unknown command or program: "
msg_try_help:     .asciz ". Type 'help' to see the commands.\r\n"
msg_help_title:   .asciz "Commands:\r\n"
msg_help_programs:.asciz "To run a program from the disk, type its name, for example: hello\r\n(It's looked for in the current folder, then in the root.)\r\nAdd & at the end to run it in the background: spin &\r\n"
msg_exit_code:    .asciz "[exited with code "
msg_exit_end:     .asciz "]\r\n"
msg_no_memory:    .asciz "Not enough memory to run it.\r\n"
msg_too_many:     .asciz "Too many programs running (7 at most).\r\n"
msg_started:      .asciz "[started in the background: pid "
msg_started_end:  .asciz "]\r\n"
msg_no_process:   .asciz "No such process.\r\n"
msg_kill_shell:   .asciz "PID 0 is the shell itself: it can't be stopped.\r\n"
msg_kill_usage:   .asciz "Usage: kill <pid> (see ps)\r\n"
msg_indent:       .asciz "  "
msg_up:           .asciz "Up for "
msg_min:          .asciz " min "
msg_sec:          .asciz " s\r\n"
msg_clear:        .asciz "\033[2J\033[H"
msg_colon:        .asciz ": "
msg_peek_usage:   .asciz "Usage: peek <address>, for example: peek 0x80200000\r\n"
label_ram:        .asciz "RAM          "
label_firmware:   .asciz "  firmware   "
label_kernel:     .asciz "  kernel     "
label_dtb:        .asciz "  dev. tree  "
label_pages:      .asciz "Pages        "
msg_dash:         .asciz " - "
msg_open_paren:   .asciz "  ("
msg_mib:          .asciz " MiB)\r\n"
msg_kib:          .asciz " KiB)\r\n"
msg_free_of:      .asciz " free of "
msg_mib_free:     .asciz " MiB free)\r\n"
msg_allocated:    .asciz "Allocated a page at "
msg_out_of_memory:.asciz "Out of memory!\r\n"
msg_freed:        .asciz "Freed the page at "
msg_free_usage:   .asciz "Usage: free <address>, with an address given by alloc\r\n"
msg_cat_usage:    .asciz "Usage: cat <file>. Type 'ls' to see the files.\r\n"
msg_rm_usage:     .asciz "Usage: rm <file>\r\n"
msg_mkdir_usage:  .asciz "Usage: mkdir <folder>\r\n"
msg_write_usage:  .asciz "Usage: write <file> <text>, for example: write notes.txt Buy milk\r\n"
msg_wrote:        .asciz "Wrote "
msg_bytes_to:     .asciz " bytes to "
msg_no_disk:      .asciz "There's no disk.\r\n"
msg_sector_usage: .asciz "Usage: sector <number>, a decimal number below the disk's size in sectors\r\n"
msg_not_mapped:   .asciz "That address is not mapped in the page table.\r\n"
msg_poked:        .asciz "Done.\r\n"
msg_poke_usage:   .asciz "Usage: poke <address> <byte>, for example on a page given by alloc\r\n"
msg_translate_usage: .asciz "Usage: translate <address>, for example: translate 80200000\r\n"
msg_rebooting:    .asciz "Rebooting...\r\n"
msg_powering_off: .asciz "Powering off. Bye!\r\n"
msg_reset_failed: .asciz "The firmware refused.\r\n"

# --- The line being typed ------------------------------------------------------
.section .bss
line_buf:   .space LINE_MAX
path_buf:   .space 32            # "/" and a program's name
sector_buf: .space 512           # For the "sector" command
