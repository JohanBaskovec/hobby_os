# =============================================================================
# string.s - small helpers for zero-terminated strings
# =============================================================================

.section .text
.global str_equal
.global str_starts_with
.global str_len
.global skip_spaces
.global parse_hex
.global parse_dec

# -----------------------------------------------------------------------------
# str_equal: compare two strings.
#   a0, a1 = addresses of the strings
#   returns a0 = 1 if they are identical, 0 otherwise
# -----------------------------------------------------------------------------
str_equal:
1:  lbu     t0, 0(a0)
    lbu     t1, 0(a1)
    bne     t0, t1, 2f          # Different characters: not equal.
    beqz    t0, 3f              # Both reached the end together: equal.
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       1b
2:  li      a0, 0
    ret
3:  li      a0, 1
    ret

# -----------------------------------------------------------------------------
# str_starts_with: does a string begin with a given prefix?
#   a0 = address of the string, a1 = address of the prefix
#   returns a0 = 1 if it does, 0 otherwise
# -----------------------------------------------------------------------------
str_starts_with:
1:  lbu     t1, 0(a1)
    beqz    t1, 2f              # Reached the end of the prefix: it matches.
    lbu     t0, 0(a0)
    bne     t0, t1, 3f          # A difference: it doesn't.
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       1b
2:  li      a0, 1
    ret
3:  li      a0, 0
    ret

# -----------------------------------------------------------------------------
# str_len: count the characters before the terminating zero.
#   a0 = address of the string
#   returns a0 = its length
# -----------------------------------------------------------------------------
str_len:
    mv      t0, a0
1:  lbu     t1, 0(t0)
    beqz    t1, 2f
    addi    t0, t0, 1
    j       1b
2:  sub     a0, t0, a0          # length = end address - start address
    ret

# -----------------------------------------------------------------------------
# skip_spaces: move past any spaces.
#   a0 = address in a string
#   returns a0 = address of the first character that isn't a space
# -----------------------------------------------------------------------------
skip_spaces:
    li      t1, ' '
1:  lbu     t0, 0(a0)
    bne     t0, t1, 2f
    addi    a0, a0, 1
    j       1b
2:  ret

# -----------------------------------------------------------------------------
# parse_hex: read a hexadecimal number, like "80200000" or "0x80200000".
# Stops at a space or at the end of the string.
#   a0 = address of the text
#   returns a0 = the value, a1 = 0 on success or 1 if the text isn't a number,
#           a2 = address where the number ended (to read what follows)
# -----------------------------------------------------------------------------
parse_hex:
    mv      t0, a0              # t0 = current character's address
    li      a0, 0               # a0 = value so far
    li      t3, 0               # t3 = number of digits seen

    # Skip an optional "0x" or "0X" prefix.
    lbu     t1, 0(t0)
    li      t2, '0'
    bne     t1, t2, .Ldigit
    lbu     t1, 1(t0)
    ori     t1, t1, 0x20        # Setting bit 5 turns 'X' into 'x' (ASCII trick).
    li      t2, 'x'
    bne     t1, t2, .Ldigit
    addi    t0, t0, 2

.Ldigit:
    lbu     t1, 0(t0)
    beqz    t1, .Lend           # End of the string.
    li      t2, ' '
    beq     t1, t2, .Lend       # A space also ends the number.

    li      t2, '0'             # '0'..'9' ?
    blt     t1, t2, .Lerror
    li      t2, '9'
    ble     t1, t2, .Ldecimal
    ori     t1, t1, 0x20        # 'A'..'F' -> 'a'..'f'
    li      t2, 'a'
    blt     t1, t2, .Lerror
    li      t2, 'f'
    bgt     t1, t2, .Lerror
    addi    t1, t1, 10 - 'a'    # 'a' -> 10, ..., 'f' -> 15
    j       .Ladd
.Ldecimal:
    addi    t1, t1, -'0'        # '0' -> 0, ..., '9' -> 9
.Ladd:
    slli    a0, a0, 4           # value = value * 16 + digit
    or      a0, a0, t1
    addi    t3, t3, 1
    addi    t0, t0, 1
    j       .Ldigit

.Lend:
    beqz    t3, .Lerror         # No digits at all: not a number.
    li      a1, 0
    mv      a2, t0
    ret
.Lerror:
    li      a1, 1
    ret

# -----------------------------------------------------------------------------
# parse_dec: read a decimal number, like "17". Stops at a space or the end.
#   a0 = address of the text
#   returns a0 = the value, a1 = 0 on success or 1 if the text isn't a number,
#           a2 = address where the number ended
# -----------------------------------------------------------------------------
parse_dec:
    mv      t0, a0              # t0 = current character's address
    li      a0, 0               # a0 = value so far
    li      t3, 0               # t3 = number of digits seen
    li      t4, 10
1:  lbu     t1, 0(t0)
    beqz    t1, 2f              # End of the string or a space: done.
    li      t2, ' '
    beq     t1, t2, 2f
    addi    t1, t1, -'0'        # '0'..'9' -> 0..9. Anything else becomes a
    bgeu    t1, t4, 3f          # huge unsigned number, caught here.
    mul     a0, a0, t4          # value = value * 10 + digit
    add     a0, a0, t1
    addi    t3, t3, 1
    addi    t0, t0, 1
    j       1b
2:  beqz    t3, 3f              # No digits at all: not a number.
    li      a1, 0
    mv      a2, t0
    ret
3:  li      a1, 1
    ret
