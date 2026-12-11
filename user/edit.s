# =============================================================================
# edit - a full-screen text editor
# =============================================================================
#
#   edit <file>
#
# Keys: arrows, Home, End, Page Up, Page Down, Backspace, Delete, Enter, Tab
# (4 spaces), Ctrl-S to save, Ctrl-Q to quit. ASCII text only.
#
# HOW IT DRAWS. The terminal (your terminal, at the other end of the serial
# line) understands ESCAPE SEQUENCES: ESC [ ... commands mixed with the text.
#   ESC [ row ; col H   move the cursor        ESC [ K    clear to end of line
#   ESC [ 7 m           reverse video on       ESC [ m    back to normal
#   ESC [ ? 25 l / h    hide / show the cursor
# After each key, we rebuild the whole screen in a buffer (outbuf) and send
# it with a single write.
#
# HOW IT STORES THE TEXT: a GAP BUFFER. One block of memory holds the text,
# with a hole (the gap) at the cursor:
#
#   buf:  H e l l o _ _ _ _ _ _ w o r l d
#                   ^gap_start  ^gap_end        cursor = gap_start
#
#   - typing a character writes it at gap_start, and gap_start moves right;
#   - Backspace just moves gap_start left (the character is now in the gap);
#   - moving the cursor moves ONE character across the gap.
# Every operation at the cursor is instant, however big the file. Editors
# like Emacs use this. When the gap is full, the buffer grows (with sbrk).
# =============================================================================

.equ KEY_TAB,       9
.equ KEY_LF,        10
.equ KEY_CR,        13
.equ KEY_CTRL_Q,    17
.equ KEY_CTRL_S,    19
.equ KEY_ESC,       27
.equ KEY_BS,        8
.equ KEY_BACKSPACE, 127
# Special keys arrive as escape sequences; read_key turns them into these
# numbers, above any character.
.equ KEY_LEFT,      1000
.equ KEY_RIGHT,     1001
.equ KEY_UP,        1002
.equ KEY_DOWN,      1003
.equ KEY_HOME,      1004
.equ KEY_END,       1005
.equ KEY_DELETE,    1006
.equ KEY_PAGE_UP,   1007
.equ KEY_PAGE_DOWN, 1008

.equ GROW,          4096        # The gap grows by this much when it's full
.equ TAB_SPACES,    4
.equ MAX_ROWS,      100         # Limits for the screen size
.equ MAX_COLS,      250

.section .text
.global main

# -----------------------------------------------------------------------------
# main: a0 = arguments (the file name)
# -----------------------------------------------------------------------------
main:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0

    lbu     t0, 0(s0)           # A file name is required.
    bnez    t0, 1f
    la      a0, msg_usage
    call    print
    li      a0, 1
    j       .Lmain_return
1:  mv      t0, s0              # Cut it at the first space.
2:  lbu     t1, 0(t0)
    beqz    t1, 3f
    li      t2, ' '
    beq     t1, t2, 4f
    addi    t0, t0, 1
    j       2b
4:  sb      zero, 0(t0)         # (The zero is for printing the name.)
3:  sub     t1, t0, s0          # The kernel takes the name's length.
    la      t2, filename_len
    sd      t1, 0(t2)
    la      t0, filename
    sd      s0, 0(t0)

    li      a0, 0               # In the background, there's no keyboard
    call    getc_timeout        # (getc says -1 at once), and drawing a
    li      t0, -1              # screen over the shell's would be a mess.
    bne     a0, t0, 5f
    la      a0, msg_background
    call    print
    li      a0, 1
    j       .Lmain_return

5:  call    get_window_size

    la      t0, screen_rows     # The output buffer: room for the whole
    ld      t1, 0(t0)           # screen, with escape sequences:
    la      t0, screen_cols     # (rows + 2) * (cols + 16) + 256
    ld      t2, 0(t0)
    addi    t1, t1, 2
    addi    t2, t2, 16
    mul     a0, t1, t2
    addi    a0, a0, 256
    call    sbrk                # (Allocated BEFORE the text buffer, which
    li      t0, -1              # must stay last to grow in place.)
    beq     a0, t0, .Lno_memory
    la      t0, outbuf
    sd      a0, 0(t0)

    call    load_file
    bnez    a0, .Lno_memory

.Lmain_loop:
    call    refresh
    call    read_key
    bltz    a0, .Lmain_quit     # -1: killed, or we're in the background.
    call    handle_key
    beqz    a0, .Lmain_loop

.Lmain_quit:
    la      a0, esc_clear       # Leave a clean screen for the shell.
    call    print
    li      a0, 0
    j       .Lmain_return

.Lno_memory:
    la      a0, msg_no_memory
    call    print
    li      a0, 2
.Lmain_return:
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# get_window_size: ask the terminal how big it is.
#
# We move the cursor as far as it goes (row 999, column 999: the terminal
# stops it at its last row and column), then send ESC [ 6 n: "where is the
# cursor?". The terminal answers by "typing" ESC [ rows ; cols R. If it
# doesn't answer within a second, we assume 24 x 80.
# -----------------------------------------------------------------------------
get_window_size:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      a0, esc_query_size
    call    print
    li      a0, 1000
    call    getc_timeout
    li      t0, KEY_ESC
    bne     a0, t0, .Lsize_default
    li      a0, 100
    call    getc_timeout
    li      t0, '['
    bne     a0, t0, .Lsize_default
    call    read_number         # a0 = rows, a1 = the character after it
    li      t0, ';'
    bne     a1, t0, .Lsize_default
    mv      s0, a0
    call    read_number         # a0 = columns
    li      t0, 'R'
    bne     a1, t0, .Lsize_default
    mv      s1, a0
    li      t0, 4               # Keep it within limits.
    bge     s0, t0, 1f
    mv      s0, t0
1:  li      t0, MAX_ROWS
    ble     s0, t0, 2f
    mv      s0, t0
2:  li      t0, 20
    bge     s1, t0, 3f
    mv      s1, t0
3:  li      t0, MAX_COLS
    ble     s1, t0, 4f
    mv      s1, t0
4:  j       .Lsize_store
.Lsize_default:
    li      s0, 24
    li      s1, 80
.Lsize_store:
    la      t0, screen_rows
    sd      s0, 0(t0)
    la      t0, screen_cols
    sd      s1, 0(t0)
    addi    s0, s0, -2          # The last 2 rows: status bar and message.
    la      t0, text_rows
    sd      s0, 0(t0)
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# read_number: read decimal digits from the keyboard.
#   returns a0 = the number, a1 = the first character that isn't a digit
#   (or -2 if none came in time)
read_number:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      s0, 0
1:  li      a0, 100
    call    getc_timeout
    li      t0, '0'
    blt     a0, t0, 2f
    li      t0, '9'
    bgt     a0, t0, 2f
    li      t0, 10
    mul     s0, s0, t0
    addi    a0, a0, -'0'
    add     s0, s0, a0
    j       1b
2:  mv      a1, a0
    mv      a0, s0
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# load_file: read the file into a new gap buffer, the cursor at the start.
#   returns a0 = 0, or -1 if there's not enough memory
#
# With the cursor at the start, the gap comes first and the text after it:
#   buf:  _ _ _ _ _ _ _ _ H e l l o
# -----------------------------------------------------------------------------
load_file:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      t0, filename
    ld      a0, 0(t0)
    la      t0, filename_len
    ld      a1, 0(t0)
    li      a2, 0               # Size only.
    li      a3, 0
    call    read_file
    mv      s0, a0              # s0 = size
    la      a0, msg_help
    bgez    s0, 1f
    li      s0, 0               # No such file: start with an empty one.
    la      a0, msg_new_file
1:  la      t0, message
    sd      a0, 0(t0)

    li      t0, GROW
    add     a0, s0, t0          # Capacity: the text + an empty gap.
    mv      s1, a0
    call    sbrk
    li      t0, -1
    beq     a0, t0, 2f
    la      t0, buf
    sd      a0, 0(t0)
    la      t0, buf_cap
    sd      s1, 0(t0)
    la      t0, gap_start
    sd      zero, 0(t0)
    sub     t1, s1, s0          # gap_end = capacity - size
    la      t0, gap_end
    sd      t1, 0(t0)
    beqz    s0, 3f
    add     a2, a0, t1          # Read the text after the gap.
    la      t0, filename
    ld      a0, 0(t0)
    la      t0, filename_len
    ld      a1, 0(t0)
    mv      a3, s0
    call    read_file
3:  li      a0, 0
    j       4f
2:  li      a0, -1
4:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# =============================================================================
# The gap buffer
# =============================================================================

# text_len: -> a0 = number of characters in the text
text_len:
    la      t0, buf_cap
    ld      a0, 0(t0)
    la      t0, gap_end
    ld      t1, 0(t0)
    sub     a0, a0, t1
    la      t0, gap_start
    ld      t1, 0(t0)
    add     a0, a0, t1
    ret

# char_at: a0 = position in the text -> a0 = the character there
# (Positions after the cursor are stored after the gap: skip over it.)
char_at:
    la      t0, gap_start
    ld      t1, 0(t0)
    bltu    a0, t1, 1f
    la      t0, gap_end
    ld      t2, 0(t0)
    sub     t2, t2, t1          # + the gap's size
    add     a0, a0, t2
1:  la      t0, buf
    ld      t0, 0(t0)
    add     t0, t0, a0
    lbu     a0, 0(t0)
    ret

# move_left: move the cursor one character left.
#   returns a0 = 1 if it moved, 0 if it was at the start
#   buf: H e l l o _ _ _ w o r l d  ->  H e l l _ _ _ o w o r l d
move_left:
    la      t0, gap_start
    ld      t1, 0(t0)
    beqz    t1, 1f
    la      t2, gap_end
    ld      t3, 0(t2)
    addi    t1, t1, -1
    addi    t3, t3, -1
    sd      t1, 0(t0)
    sd      t3, 0(t2)
    la      t4, buf
    ld      t4, 0(t4)
    add     t5, t4, t1          # The character before the gap...
    lbu     t6, 0(t5)
    add     t5, t4, t3          # ...goes to just before the text after it.
    sb      t6, 0(t5)
    li      a0, 1
    ret
1:  li      a0, 0
    ret

# move_right: move the cursor one character right.
#   returns a0 = 1 if it moved, 0 if it was at the end
move_right:
    la      t2, gap_end
    ld      t3, 0(t2)
    la      t0, buf_cap
    ld      t0, 0(t0)
    bgeu    t3, t0, 1f
    la      t0, gap_start
    ld      t1, 0(t0)
    la      t4, buf
    ld      t4, 0(t4)
    add     t5, t4, t3          # The character after the gap...
    lbu     t6, 0(t5)
    add     t5, t4, t1          # ...goes to the start of the gap.
    sb      t6, 0(t5)
    addi    t1, t1, 1
    addi    t3, t3, 1
    sd      t1, 0(t0)
    sd      t3, 0(t2)
    li      a0, 1
    ret
1:  li      a0, 0
    ret

# char_before: -> a0 = the character just before the cursor, or -1
char_before:
    la      t0, gap_start
    ld      t1, 0(t0)
    beqz    t1, 1f
    la      t0, buf
    ld      t0, 0(t0)
    add     t0, t0, t1
    lbu     a0, -1(t0)
    ret
1:  li      a0, -1
    ret

# char_after: -> a0 = the character just after the cursor, or -1
char_after:
    la      t0, gap_end
    ld      t1, 0(t0)
    la      t2, buf_cap
    ld      t2, 0(t2)
    bgeu    t1, t2, 1f
    la      t0, buf
    ld      t0, 0(t0)
    add     t0, t0, t1
    lbu     a0, 0(t0)
    ret
1:  li      a0, -1
    ret

# insert_char: a0 = character to insert at the cursor
insert_char:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    la      t0, gap_start
    ld      t1, 0(t0)
    la      t0, gap_end
    ld      t2, 0(t0)
    bltu    t1, t2, 1f          # Room in the gap?
    call    grow_gap
    bnez    a0, 2f              # No memory: don't insert.
1:  la      t0, gap_start
    ld      t1, 0(t0)
    la      t2, buf
    ld      t2, 0(t2)
    add     t2, t2, t1
    sb      s0, 0(t2)           # Write it at the start of the gap...
    addi    t1, t1, 1
    sd      t1, 0(t0)           # ...which shrinks by one.
    la      t0, modified
    li      t1, 1
    sd      t1, 0(t0)
2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# grow_gap: make the gap GROW bytes bigger.
#   returns a0 = 0, or -1 if there's no memory left
#
# The buffer is the last thing we allocated, so sbrk extends it in place.
# Then the text after the gap moves to the new end:
#   H e l l o w o r l d + [new]  ->  H e l l o _ _ _ _ w o r l d
grow_gap:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      a0, GROW
    call    sbrk
    li      t0, -1
    beq     a0, t0, 2f
    la      t0, buf
    ld      t0, 0(t0)           # t0 = buf
    la      t1, buf_cap
    ld      t2, 0(t1)           # t2 = old capacity
    la      t3, gap_end
    ld      t4, 0(t3)           # t4 = old gap_end
    add     t5, t0, t2          # Copy backwards (source and destination
    li      t6, GROW            # overlap): from the old end down to gap_end.
1:  add     a0, t0, t4
    bleu    t5, a0, 3f
    addi    t5, t5, -1
    lbu     a1, 0(t5)
    add     a2, t5, t6
    sb      a1, 0(a2)
    j       1b
3:  add     t2, t2, t6
    sd      t2, 0(t1)           # capacity += GROW
    add     t4, t4, t6
    sd      t4, 0(t3)           # gap_end += GROW
    li      a0, 0
    j       4f
2:  la      t0, message
    la      t1, msg_out_of_memory
    sd      t1, 0(t0)
    li      a0, -1
4:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# cursor_position: -> a0 = the cursor's line, a1 = its column (from 0)
# Everything before the cursor is before the gap, in buf[0 .. gap_start).
cursor_position:
    la      t0, buf
    ld      t0, 0(t0)
    la      t1, gap_start
    ld      t1, 0(t1)
    li      a0, 0               # a0 = line
    li      t2, 0               # t2 = where the current line starts
    li      t3, 0               # t3 = position
1:  bgeu    t3, t1, 2f
    add     t4, t0, t3
    lbu     t5, 0(t4)
    addi    t3, t3, 1
    li      t6, '\n'
    bne     t5, t6, 1b
    addi    a0, a0, 1
    mv      t2, t3
    j       1b
2:  sub     a1, t1, t2
    ret

# count_lines: -> a0 = number of lines (newlines + 1)
count_lines:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    call    text_len
    mv      s1, a0              # s1 = length
    li      s0, 0               # s0 = position
    li      s2, 1               # s2 = lines
1:  bgeu    s0, s1, 2f
    mv      a0, s0
    call    char_at
    addi    s0, s0, 1
    li      t0, '\n'
    bne     a0, t0, 1b
    addi    s2, s2, 1
    j       1b
2:  mv      a0, s2
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# line_start: a0 = line number -> a0 = position where it starts
line_start:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s2, a0              # s2 = newlines still to pass
    call    text_len
    mv      s1, a0
    li      s0, 0
1:  beqz    s2, 2f
    bgeu    s0, s1, 2f
    mv      a0, s0
    call    char_at
    addi    s0, s0, 1
    li      t0, '\n'
    bne     a0, t0, 1b
    addi    s2, s2, -1
    j       1b
2:  mv      a0, s0
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# =============================================================================
# Keys
# =============================================================================

# -----------------------------------------------------------------------------
# read_key: wait for a key.
#   returns a0 = a character, one of the KEY_ numbers, or -1 (killed, or
#   running in the background, where there's no keyboard)
#
# Arrow keys and others send escape sequences, like ESC [ A for "up". But
# the Esc key alone sends just ESC. To tell them apart, we wait a little
# after an ESC: the rest of a sequence arrives at once, a human doesn't type
# that fast.
# -----------------------------------------------------------------------------
read_key:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    call    getc
    li      t0, KEY_ESC
    bne     a0, t0, .Lkey_return
    li      a0, 50              # ESC: is a sequence following?
    call    getc_timeout
    li      t0, '['
    beq     a0, t0, 1f
    li      t0, 'O'
    beq     a0, t0, 5f
    j       .Lkey_esc           # Anything else: a lone Esc.

1:  li      a0, 50              # ESC [ ...
    call    getc_timeout
    li      s0, KEY_UP
    li      t0, 'A'
    beq     a0, t0, .Lkey_s0
    li      s0, KEY_DOWN
    li      t0, 'B'
    beq     a0, t0, .Lkey_s0
    li      s0, KEY_RIGHT
    li      t0, 'C'
    beq     a0, t0, .Lkey_s0
    li      s0, KEY_LEFT
    li      t0, 'D'
    beq     a0, t0, .Lkey_s0
    li      s0, KEY_HOME
    li      t0, 'H'
    beq     a0, t0, .Lkey_s0
    li      s0, KEY_END
    li      t0, 'F'
    beq     a0, t0, .Lkey_s0
    li      t0, '0'             # ESC [ digit ~
    blt     a0, t0, .Lkey_esc
    li      t0, '9'
    bgt     a0, t0, .Lkey_esc
    mv      s0, a0
    li      a0, 50
    call    getc_timeout
    li      t0, '~'
    bne     a0, t0, .Lkey_esc
    mv      a0, s0
    li      s0, KEY_HOME
    li      t0, '1'
    beq     a0, t0, .Lkey_s0
    li      t0, '7'
    beq     a0, t0, .Lkey_s0
    li      s0, KEY_END
    li      t0, '4'
    beq     a0, t0, .Lkey_s0
    li      t0, '8'
    beq     a0, t0, .Lkey_s0
    li      s0, KEY_DELETE
    li      t0, '3'
    beq     a0, t0, .Lkey_s0
    li      s0, KEY_PAGE_UP
    li      t0, '5'
    beq     a0, t0, .Lkey_s0
    li      s0, KEY_PAGE_DOWN
    li      t0, '6'
    beq     a0, t0, .Lkey_s0
    j       .Lkey_esc

5:  li      a0, 50              # ESC O H / ESC O F (some terminals)
    call    getc_timeout
    li      s0, KEY_HOME
    li      t0, 'H'
    beq     a0, t0, .Lkey_s0
    li      s0, KEY_END
    li      t0, 'F'
    beq     a0, t0, .Lkey_s0

.Lkey_esc:
    li      a0, KEY_ESC
    j       .Lkey_return
.Lkey_s0:
    mv      a0, s0
.Lkey_return:
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# handle_key: do what a key says.
#   a0 = the key
#   returns a0 = 1 to quit, 0 to carry on
# -----------------------------------------------------------------------------
handle_key:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0              # s0 = key

    la      t0, message         # The help line, unless something below
    la      t1, msg_help        # has more to say.
    sd      t1, 0(t0)
    la      t0, quit_confirm    # quit_confirm: Ctrl-Q was just pressed once.
    ld      s1, 0(t0)           # s1 = its old value
    sd      zero, 0(t0)

    li      t0, KEY_CTRL_Q
    beq     s0, t0, .Lhk_quit
    li      t0, KEY_CTRL_S
    beq     s0, t0, .Lhk_save
    li      t0, KEY_CR
    beq     s0, t0, .Lhk_enter
    li      t0, KEY_LF
    beq     s0, t0, .Lhk_enter
    li      t0, KEY_TAB
    beq     s0, t0, .Lhk_tab
    li      t0, KEY_BACKSPACE
    beq     s0, t0, .Lhk_backspace
    li      t0, KEY_BS
    beq     s0, t0, .Lhk_backspace
    li      t0, KEY_DELETE
    beq     s0, t0, .Lhk_delete
    li      t0, KEY_LEFT
    beq     s0, t0, .Lhk_left
    li      t0, KEY_RIGHT
    beq     s0, t0, .Lhk_right
    li      t0, KEY_UP
    beq     s0, t0, .Lhk_up
    li      t0, KEY_DOWN
    beq     s0, t0, .Lhk_down
    li      t0, KEY_HOME
    beq     s0, t0, .Lhk_home
    li      t0, KEY_END
    beq     s0, t0, .Lhk_end
    li      t0, KEY_PAGE_UP
    beq     s0, t0, .Lhk_page_up
    li      t0, KEY_PAGE_DOWN
    beq     s0, t0, .Lhk_page_down
    li      t0, ' '             # Other control characters, and Esc: ignored.
    blt     s0, t0, .Lhk_done
    li      t0, 256             # Other special keys: ignored.
    bge     s0, t0, .Lhk_done
    mv      a0, s0              # An ordinary character: insert it.
    call    insert_char
    j       .Lhk_done

.Lhk_quit:
    la      t0, modified
    ld      t0, 0(t0)
    beqz    t0, .Lhk_exit       # Nothing to lose: quit.
    bnez    s1, .Lhk_exit       # Second Ctrl-Q in a row: quit anyway.
    la      t0, quit_confirm
    li      t1, 1
    sd      t1, 0(t0)
    la      t0, message
    la      t1, msg_unsaved
    sd      t1, 0(t0)
    j       .Lhk_done
.Lhk_exit:
    li      a0, 1
    j       .Lhk_return

.Lhk_save:
    call    save_file
    j       .Lhk_done

.Lhk_enter:
    li      a0, '\n'
    call    insert_char
    j       .Lhk_done

.Lhk_tab:
    li      s1, TAB_SPACES
1:  li      a0, ' '
    call    insert_char
    addi    s1, s1, -1
    bnez    s1, 1b
    j       .Lhk_done

.Lhk_backspace:                 # Delete the character before the cursor:
    la      t0, gap_start       # it just joins the gap.
    ld      t1, 0(t0)
    beqz    t1, .Lhk_done
    addi    t1, t1, -1
    sd      t1, 0(t0)
    j       .Lhk_changed

.Lhk_delete:                    # Delete the character after the cursor.
    la      t0, gap_end
    ld      t1, 0(t0)
    la      t2, buf_cap
    ld      t2, 0(t2)
    bgeu    t1, t2, .Lhk_done
    addi    t1, t1, 1
    sd      t1, 0(t0)
.Lhk_changed:
    la      t0, modified
    li      t1, 1
    sd      t1, 0(t0)
    j       .Lhk_done

.Lhk_left:
    call    move_left
    j       .Lhk_done
.Lhk_right:
    call    move_right
    j       .Lhk_done
.Lhk_up:
    call    cursor_up
    j       .Lhk_done
.Lhk_down:
    call    cursor_down
    j       .Lhk_done
.Lhk_home:
    call    line_home
    j       .Lhk_done
.Lhk_end:
    call    line_end
    j       .Lhk_done

.Lhk_page_up:
    la      t0, text_rows
    ld      s1, 0(t0)
1:  call    cursor_up
    addi    s1, s1, -1
    bnez    s1, 1b
    j       .Lhk_done
.Lhk_page_down:
    la      t0, text_rows
    ld      s1, 0(t0)
1:  call    cursor_down
    addi    s1, s1, -1
    bnez    s1, 1b

.Lhk_done:
    li      a0, 0
.Lhk_return:
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# line_home: move the cursor to the start of its line.
line_home:
    addi    sp, sp, -16
    sd      ra, 8(sp)
1:  call    char_before
    li      t0, '\n'
    beq     a0, t0, 2f
    bltz    a0, 2f              # Start of the text.
    call    move_left
    j       1b
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# line_end: move the cursor to the end of its line.
line_end:
    addi    sp, sp, -16
    sd      ra, 8(sp)
1:  call    char_after
    li      t0, '\n'
    beq     a0, t0, 2f
    bltz    a0, 2f              # End of the text.
    call    move_right
    j       1b
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# move_to_column: move right along the current line, up to a0 characters
# (stopping at the end of the line).
move_to_column:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
1:  beqz    s0, 2f
    call    char_after
    li      t0, '\n'
    beq     a0, t0, 2f
    bltz    a0, 2f
    call    move_right
    addi    s0, s0, -1
    j       1b
2:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# cursor_up: to the same column on the previous line (or as close as it
# gets, if that line is shorter).
cursor_up:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    call    cursor_position
    mv      s0, a1              # s0 = column
    beqz    a0, 1f              # First line: nowhere to go.
    call    line_home
    call    move_left           # Onto the end of the previous line...
    call    line_home           # ...to its start...
    mv      a0, s0
    call    move_to_column      # ...and along to the column.
1:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# cursor_down: to the same column on the next line.
cursor_down:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    call    cursor_position
    mv      s0, a1              # s0 = column
    call    line_end
    call    char_after
    bltz    a0, 1f              # Last line: stay at its end.
    call    move_right          # Past the newline: start of the next line.
    mv      a0, s0
    call    move_to_column
1:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# save_file: write the text to the file.
#
# The file needs the text in one piece, but the gap splits it. So we move
# the cursor to the end (the gap is then after all the text), write
# buf[0 .. length), and move the cursor back where it was.
# -----------------------------------------------------------------------------
save_file:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      t0, gap_start
    ld      s0, 0(t0)           # s0 = cursor position
1:  call    move_right
    bnez    a0, 1b
    la      t0, filename
    ld      a0, 0(t0)
    la      t0, filename_len
    ld      a1, 0(t0)
    la      t0, buf
    ld      a2, 0(t0)
    la      t0, gap_start
    ld      a3, 0(t0)           # = the length, now
    mv      s1, a3
    call    write_file
    mv      t0, a0
    la      t1, message
    la      t2, msg_save_failed
    sd      t2, 0(t1)
    bltz    t0, 2f
    la      t0, modified
    sd      zero, 0(t0)
    la      a1, msg_buf         # "Saved 123 bytes."
    la      a0, msg_saved
    call    fmt_str
    mv      a1, a0
    mv      a0, s1
    call    fmt_dec
    mv      a1, a0
    la      a0, msg_bytes
    call    fmt_str
    sb      zero, 0(a0)
    la      t0, message
    la      t1, msg_buf
    sd      t1, 0(t0)
2:  la      t0, gap_start       # Back to where the cursor was.
    ld      t0, 0(t0)
    bleu    t0, s0, 3f
    call    move_left
    j       2b
3:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# =============================================================================
# Drawing
# =============================================================================

# fmt_str: copy a string (without its 0) to a1 -> a0 = the end of the copy
fmt_str:
1:  lbu     t0, 0(a0)
    beqz    t0, 2f
    sb      t0, 0(a1)
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       1b
2:  mv      a0, a1
    ret

# fmt_dec: write a0 in decimal at a1 -> a0 = the end
fmt_dec:
    mv      t0, a0              # Count the digits, to write them from the
    li      t1, 10              # last one backwards.
    mv      t2, a1
1:  addi    t2, t2, 1
    divu    t0, t0, t1
    bnez    t0, 1b
    mv      t3, t2              # t3 = the end
2:  remu    t0, a0, t1
    addi    t0, t0, '0'
    addi    t2, t2, -1
    sb      t0, 0(t2)
    divu    a0, a0, t1
    bnez    a0, 2b
    mv      a0, t3
    ret

# out_ptr: -> a0 = where the next output byte goes (outbuf + outlen)
out_ptr:
    la      t0, outbuf
    ld      a0, 0(t0)
    la      t0, outlen
    ld      t0, 0(t0)
    add     a0, a0, t0
    ret

# out_set_end: a0 = new end of the output -> updates outlen
out_set_end:
    la      t0, outbuf
    ld      t0, 0(t0)
    sub     a0, a0, t0
    la      t0, outlen
    sd      a0, 0(t0)
    ret

# out_str: append a string to the output
out_str:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    call    out_ptr
    mv      a1, a0
    mv      a0, s0
    call    fmt_str
    call    out_set_end
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# out_dec: append a number to the output
out_dec:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    call    out_ptr
    mv      a1, a0
    mv      a0, s0
    call    fmt_dec
    call    out_set_end
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# out_char: append one character to the output
out_char:
    la      t0, outbuf
    ld      t0, 0(t0)
    la      t1, outlen
    ld      t2, 0(t1)
    add     t0, t0, t2
    sb      a0, 0(t0)
    addi    t2, t2, 1
    sd      t2, 0(t1)
    ret

# out_text_char: append a character of the text, made safe to display:
# a tab shows as a space, other control characters and non-ASCII as '?'
# (sending them raw could confuse the terminal).
out_text_char:
    li      t0, '\t'
    bne     a0, t0, 1f
    li      a0, ' '
1:  li      t0, ' '
    blt     a0, t0, 2f
    li      t0, 127
    bge     a0, t0, 2f
    j       out_char
2:  li      a0, '?'
    j       out_char

# -----------------------------------------------------------------------------
# refresh: redraw the whole screen.
#
#   rows 1 .. text_rows    the text, from line top_line, column left_col
#   row text_rows + 1      the status bar, in reverse video
#   last row               the message (help, "Saved", warnings)
# -----------------------------------------------------------------------------
refresh:
    addi    sp, sp, -80
    sd      ra, 72(sp)
    sd      s0, 64(sp)
    sd      s1, 56(sp)
    sd      s2, 48(sp)
    sd      s3, 40(sp)
    sd      s4, 32(sp)
    sd      s5, 24(sp)
    sd      s6, 16(sp)
    sd      s7, 8(sp)

    call    cursor_position
    mv      s0, a0              # s0 = cursor line
    mv      s1, a1              # s1 = cursor column

    # --- Scroll, so that the cursor is on the screen ---
    la      t0, top_line
    ld      t1, 0(t0)
    la      t2, text_rows
    ld      t2, 0(t2)
    bgeu    s0, t1, 1f          # Above the screen: scroll up to it.
    mv      t1, s0
1:  add     t3, t1, t2          # Below the screen: scroll down to it.
    bltu    s0, t3, 2f
    sub     t1, s0, t2
    addi    t1, t1, 1
2:  sd      t1, 0(t0)
    la      t0, left_col        # Same thing sideways, for long lines.
    ld      t1, 0(t0)
    la      t2, screen_cols
    ld      t2, 0(t2)
    bgeu    s1, t1, 3f
    mv      t1, s1
3:  add     t3, t1, t2
    bltu    s1, t3, 4f
    sub     t1, s1, t2
    addi    t1, t1, 1
4:  sd      t1, 0(t0)

    la      t0, outlen
    sd      zero, 0(t0)
    la      a0, esc_hide_home   # Hide the cursor while drawing (no
    call    out_str             # flicker), and start at the top left.

    # --- The text ---
    call    count_lines
    mv      s7, a0              # s7 = number of lines
    call    text_len
    mv      s3, a0              # s3 = text length
    la      t0, top_line
    ld      s5, 0(t0)           # s5 = line being drawn
    mv      a0, s5
    call    line_start
    mv      s2, a0              # s2 = position in the text
    li      s4, 0               # s4 = screen row
.Lrow:
    la      t0, text_rows
    ld      t0, 0(t0)
    bgeu    s4, t0, .Lstatus
    la      a0, esc_clear_line  # Clear the row first. (Clearing after the
    call    out_str             # text could erase a full row's last char.)
    bltu    s5, s7, 5f
    li      a0, '~'             # Past the end of the text.
    call    out_char
    j       .Lrow_end

5:  la      t0, left_col        # Skip the columns scrolled off on the left.
    ld      s6, 0(t0)
6:  beqz    s6, 7f
    bgeu    s2, s3, 7f
    mv      a0, s2
    call    char_at
    li      t0, '\n'
    beq     a0, t0, 7f
    addi    s2, s2, 1
    addi    s6, s6, -1
    j       6b
7:  li      s6, 0               # s6 = characters drawn on this row
8:  bgeu    s2, s3, .Lrow_end
    mv      a0, s2
    call    char_at
    addi    s2, s2, 1
    li      t0, '\n'
    beq     a0, t0, .Lrow_end
    la      t0, screen_cols     # Past the right edge: skip, but keep going
    ld      t0, 0(t0)           # to find the end of the line.
    bgeu    s6, t0, 8b
    call    out_text_char
    addi    s6, s6, 1
    j       8b
.Lrow_end:
    la      a0, esc_newline
    call    out_str
    addi    s4, s4, 1
    addi    s5, s5, 1
    j       .Lrow

    # --- The status bar: " name [modified]       line 3/40, column 7 " ---
.Lstatus:
    la      a0, esc_reverse
    call    out_str
    call    out_ptr
    mv      s2, a0              # s2 = where the bar's text starts
    li      a0, ' '
    call    out_char
    la      t0, filename
    ld      a0, 0(t0)
    call    out_str
    la      t0, modified
    ld      t0, 0(t0)
    beqz    t0, 1f
    la      a0, msg_modified
    call    out_str
1:  call    out_ptr
    mv      s3, a0              # s3 = where the right part starts
    la      a0, msg_line
    call    out_str
    addi    a0, s0, 1           # Lines and columns count from 1 for humans.
    call    out_dec
    li      a0, '/'
    call    out_char
    mv      a0, s7
    call    out_dec
    la      a0, msg_column
    call    out_str
    addi    a0, s1, 1
    call    out_dec
    li      a0, ' '
    call    out_char
    call    out_ptr
    mv      s4, a0              # s4 = end of the bar's text
    # Width so far = s4 - s2. Pad the middle with spaces up to the screen
    # width, moving the right part to the right edge; or cut if too long.
    la      t0, screen_cols
    ld      t0, 0(t0)
    sub     t1, s4, s2
    sub     t2, t0, t1          # t2 = spaces to add
    blez    t2, 3f
    mv      t3, s4              # Move the right part t2 bytes further,
2:  bleu    t3, s3, 4f          # copying backwards.
    addi    t3, t3, -1
    lbu     t4, 0(t3)
    add     t5, t3, t2
    sb      t4, 0(t5)
    j       2b
4:  add     t3, s3, t2          # Fill the hole with spaces.
    li      t4, ' '
5:  bgeu    s3, t3, 6f
    sb      t4, 0(s3)
    addi    s3, s3, 1
    j       5b
6:  add     a0, s4, t2
    call    out_set_end
    j       7f
3:  add     a0, s2, t0          # Too long: cut at the screen width.
    call    out_set_end
7:  la      a0, esc_normal
    call    out_str
    la      a0, esc_newline
    call    out_str

    # --- The message line ---
    la      a0, esc_clear_line
    call    out_str
    la      t0, message
    ld      s2, 0(t0)
    la      t0, screen_cols
    ld      s3, 0(t0)           # At most a screen width.
8:  lbu     a0, 0(s2)
    beqz    a0, 9f
    beqz    s3, 9f
    call    out_char
    addi    s2, s2, 1
    addi    s3, s3, -1
    j       8b

    # --- Put the cursor where it belongs, show it, send it all ---
9:  la      a0, esc_csi
    call    out_str
    la      t0, top_line
    ld      t0, 0(t0)
    sub     a0, s0, t0
    addi    a0, a0, 1
    call    out_dec
    li      a0, ';'
    call    out_char
    la      t0, left_col
    ld      t0, 0(t0)
    sub     a0, s1, t0
    addi    a0, a0, 1
    call    out_dec
    li      a0, 'H'
    call    out_char
    la      a0, esc_show
    call    out_str

    la      t0, outbuf
    ld      a0, 0(t0)
    la      t0, outlen
    ld      a1, 0(t0)
    call    write

    ld      ra, 72(sp)
    ld      s0, 64(sp)
    ld      s1, 56(sp)
    ld      s2, 48(sp)
    ld      s3, 40(sp)
    ld      s4, 32(sp)
    ld      s5, 24(sp)
    ld      s6, 16(sp)
    ld      s7, 8(sp)
    addi    sp, sp, 80
    ret

.section .rodata
esc_query_size: .asciz "\033[999;999H\033[6n"
esc_hide_home:  .asciz "\033[?25l\033[H"
esc_clear_line: .asciz "\033[K"
esc_newline:    .asciz "\r\n"
esc_reverse:    .asciz "\033[7m"
esc_normal:     .asciz "\033[m"
esc_csi:        .asciz "\033["
esc_show:       .asciz "\033[?25h"
esc_clear:      .asciz "\033[2J\033[H"
msg_usage:      .asciz "Usage: edit <file>\n"
msg_no_memory:  .asciz "edit: not enough memory\n"
msg_background: .asciz "edit: can't run in the background\n"
msg_help:       .asciz "Ctrl-S: save   Ctrl-Q: quit"
msg_new_file:   .asciz "New file. Ctrl-S: save   Ctrl-Q: quit"
msg_unsaved:    .asciz "Unsaved changes! Ctrl-S to save, or Ctrl-Q again to quit without saving."
msg_save_failed:.asciz "Can't save! (Name too long, or disk full?)"
msg_out_of_memory: .asciz "Out of memory: can't add more text."
msg_saved:      .asciz "Saved "
msg_bytes:      .asciz " bytes."
msg_modified:   .asciz " [modified]"
msg_line:       .asciz "line "
msg_column:     .asciz ", column "

.section .bss
.balign 8
filename:       .dword 0        # The file's name (in the arguments)
filename_len:   .dword 0        # ...and its length
screen_rows:    .dword 0
screen_cols:    .dword 0
text_rows:      .dword 0        # screen_rows - 2
buf:            .dword 0        # The gap buffer
buf_cap:        .dword 0        # Its size
gap_start:      .dword 0        # The gap: buf[gap_start .. gap_end)
gap_end:        .dword 0
top_line:       .dword 0        # First line on the screen
left_col:       .dword 0        # First column on the screen
modified:       .dword 0        # 1 if there are unsaved changes
quit_confirm:   .dword 0        # 1 right after a first Ctrl-Q
message:        .dword 0        # The message line's text
outbuf:         .dword 0        # The screen being built
outlen:         .dword 0
msg_buf:        .space 48       # For "Saved 123 bytes."
