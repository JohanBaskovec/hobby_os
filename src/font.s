# =============================================================================
# font.s - hobby_os's font: the 95 printable ASCII characters (step 31)
# =============================================================================
#
# Each character is 5 pixels wide and 8 tall: 8 bytes, one per row, from the
# top. In a row, bit 4 is the leftmost pixel and bit 0 the rightmost, so
# the binary numbers below show the character's shape (1 = a pixel).
# Capitals take rows 0 to 6; row 7 is for the tails of g, j, p, q and y.
#
# The screen (src/screen.hob) draws each pixel as a 2 x 2 square, in a cell
# of 6 x 9 pixels (a column and a row of space around the character): 12 x
# 18 on the screen. Characters 32 (space) to 126 (~), in order: the
# character c starts at font + (c - 32) * 8.
#
# Drawn for hobby_os, in this file. Change a character here, rebuild the
# kernel, and the screen shows the new one.
# =============================================================================

.section .rodata
.global font
font:

# space (32)
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000

# '!' (33)
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00000
    .byte   0b00100
    .byte   0b00000

# '"' (34)
    .byte   0b01010
    .byte   0b01010
    .byte   0b01010
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000

# '#' (35)
    .byte   0b01010
    .byte   0b01010
    .byte   0b11111
    .byte   0b01010
    .byte   0b11111
    .byte   0b01010
    .byte   0b01010
    .byte   0b00000

# '$' (36)
    .byte   0b00100
    .byte   0b01111
    .byte   0b10100
    .byte   0b01110
    .byte   0b00101
    .byte   0b11110
    .byte   0b00100
    .byte   0b00000

# '%' (37)
    .byte   0b11000
    .byte   0b11001
    .byte   0b00010
    .byte   0b00100
    .byte   0b01000
    .byte   0b10011
    .byte   0b00011
    .byte   0b00000

# '&' (38)
    .byte   0b01100
    .byte   0b10010
    .byte   0b10100
    .byte   0b01000
    .byte   0b10101
    .byte   0b10010
    .byte   0b01101
    .byte   0b00000

# "'" (39)
    .byte   0b00100
    .byte   0b00100
    .byte   0b01000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000

# '(' (40)
    .byte   0b00010
    .byte   0b00100
    .byte   0b01000
    .byte   0b01000
    .byte   0b01000
    .byte   0b00100
    .byte   0b00010
    .byte   0b00000

# ')' (41)
    .byte   0b01000
    .byte   0b00100
    .byte   0b00010
    .byte   0b00010
    .byte   0b00010
    .byte   0b00100
    .byte   0b01000
    .byte   0b00000

# '*' (42)
    .byte   0b00000
    .byte   0b00100
    .byte   0b10101
    .byte   0b01110
    .byte   0b10101
    .byte   0b00100
    .byte   0b00000
    .byte   0b00000

# '+' (43)
    .byte   0b00000
    .byte   0b00100
    .byte   0b00100
    .byte   0b11111
    .byte   0b00100
    .byte   0b00100
    .byte   0b00000
    .byte   0b00000

# ',' (44)
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b01100
    .byte   0b00100
    .byte   0b01000

# '-' (45)
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b11111
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000

# '.' (46)
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b01100
    .byte   0b01100
    .byte   0b00000

# '/' (47)
    .byte   0b00000
    .byte   0b00001
    .byte   0b00010
    .byte   0b00100
    .byte   0b01000
    .byte   0b10000
    .byte   0b00000
    .byte   0b00000

# '0' (48)
    .byte   0b01110
    .byte   0b10001
    .byte   0b10011
    .byte   0b10101
    .byte   0b11001
    .byte   0b10001
    .byte   0b01110
    .byte   0b00000

# '1' (49)
    .byte   0b00100
    .byte   0b01100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b01110
    .byte   0b00000

# '2' (50)
    .byte   0b01110
    .byte   0b10001
    .byte   0b00001
    .byte   0b00010
    .byte   0b00100
    .byte   0b01000
    .byte   0b11111
    .byte   0b00000

# '3' (51)
    .byte   0b11111
    .byte   0b00010
    .byte   0b00100
    .byte   0b00010
    .byte   0b00001
    .byte   0b10001
    .byte   0b01110
    .byte   0b00000

# '4' (52)
    .byte   0b00010
    .byte   0b00110
    .byte   0b01010
    .byte   0b10010
    .byte   0b11111
    .byte   0b00010
    .byte   0b00010
    .byte   0b00000

# '5' (53)
    .byte   0b11111
    .byte   0b10000
    .byte   0b11110
    .byte   0b00001
    .byte   0b00001
    .byte   0b10001
    .byte   0b01110
    .byte   0b00000

# '6' (54)
    .byte   0b00110
    .byte   0b01000
    .byte   0b10000
    .byte   0b11110
    .byte   0b10001
    .byte   0b10001
    .byte   0b01110
    .byte   0b00000

# '7' (55)
    .byte   0b11111
    .byte   0b00001
    .byte   0b00010
    .byte   0b00100
    .byte   0b01000
    .byte   0b01000
    .byte   0b01000
    .byte   0b00000

# '8' (56)
    .byte   0b01110
    .byte   0b10001
    .byte   0b10001
    .byte   0b01110
    .byte   0b10001
    .byte   0b10001
    .byte   0b01110
    .byte   0b00000

# '9' (57)
    .byte   0b01110
    .byte   0b10001
    .byte   0b10001
    .byte   0b01111
    .byte   0b00001
    .byte   0b00010
    .byte   0b01100
    .byte   0b00000

# ':' (58)
    .byte   0b00000
    .byte   0b01100
    .byte   0b01100
    .byte   0b00000
    .byte   0b01100
    .byte   0b01100
    .byte   0b00000
    .byte   0b00000

# ';' (59)
    .byte   0b00000
    .byte   0b01100
    .byte   0b01100
    .byte   0b00000
    .byte   0b01100
    .byte   0b00100
    .byte   0b01000
    .byte   0b00000

# '<' (60)
    .byte   0b00010
    .byte   0b00100
    .byte   0b01000
    .byte   0b10000
    .byte   0b01000
    .byte   0b00100
    .byte   0b00010
    .byte   0b00000

# '=' (61)
    .byte   0b00000
    .byte   0b00000
    .byte   0b11111
    .byte   0b00000
    .byte   0b11111
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000

# '>' (62)
    .byte   0b01000
    .byte   0b00100
    .byte   0b00010
    .byte   0b00001
    .byte   0b00010
    .byte   0b00100
    .byte   0b01000
    .byte   0b00000

# '?' (63)
    .byte   0b01110
    .byte   0b10001
    .byte   0b00001
    .byte   0b00010
    .byte   0b00100
    .byte   0b00000
    .byte   0b00100
    .byte   0b00000

# '@' (64)
    .byte   0b01110
    .byte   0b10001
    .byte   0b00001
    .byte   0b01101
    .byte   0b10101
    .byte   0b10101
    .byte   0b01110
    .byte   0b00000

# 'A' (65)
    .byte   0b01110
    .byte   0b10001
    .byte   0b10001
    .byte   0b11111
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b00000

# 'B' (66)
    .byte   0b11110
    .byte   0b10001
    .byte   0b10001
    .byte   0b11110
    .byte   0b10001
    .byte   0b10001
    .byte   0b11110
    .byte   0b00000

# 'C' (67)
    .byte   0b01110
    .byte   0b10001
    .byte   0b10000
    .byte   0b10000
    .byte   0b10000
    .byte   0b10001
    .byte   0b01110
    .byte   0b00000

# 'D' (68)
    .byte   0b11100
    .byte   0b10010
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10010
    .byte   0b11100
    .byte   0b00000

# 'E' (69)
    .byte   0b11111
    .byte   0b10000
    .byte   0b10000
    .byte   0b11110
    .byte   0b10000
    .byte   0b10000
    .byte   0b11111
    .byte   0b00000

# 'F' (70)
    .byte   0b11111
    .byte   0b10000
    .byte   0b10000
    .byte   0b11110
    .byte   0b10000
    .byte   0b10000
    .byte   0b10000
    .byte   0b00000

# 'G' (71)
    .byte   0b01110
    .byte   0b10001
    .byte   0b10000
    .byte   0b10111
    .byte   0b10001
    .byte   0b10001
    .byte   0b01111
    .byte   0b00000

# 'H' (72)
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b11111
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b00000

# 'I' (73)
    .byte   0b01110
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b01110
    .byte   0b00000

# 'J' (74)
    .byte   0b00111
    .byte   0b00010
    .byte   0b00010
    .byte   0b00010
    .byte   0b00010
    .byte   0b10010
    .byte   0b01100
    .byte   0b00000

# 'K' (75)
    .byte   0b10001
    .byte   0b10010
    .byte   0b10100
    .byte   0b11000
    .byte   0b10100
    .byte   0b10010
    .byte   0b10001
    .byte   0b00000

# 'L' (76)
    .byte   0b10000
    .byte   0b10000
    .byte   0b10000
    .byte   0b10000
    .byte   0b10000
    .byte   0b10000
    .byte   0b11111
    .byte   0b00000

# 'M' (77)
    .byte   0b10001
    .byte   0b11011
    .byte   0b10101
    .byte   0b10101
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b00000

# 'N' (78)
    .byte   0b10001
    .byte   0b10001
    .byte   0b11001
    .byte   0b10101
    .byte   0b10011
    .byte   0b10001
    .byte   0b10001
    .byte   0b00000

# 'O' (79)
    .byte   0b01110
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b01110
    .byte   0b00000

# 'P' (80)
    .byte   0b11110
    .byte   0b10001
    .byte   0b10001
    .byte   0b11110
    .byte   0b10000
    .byte   0b10000
    .byte   0b10000
    .byte   0b00000

# 'Q' (81)
    .byte   0b01110
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10101
    .byte   0b10010
    .byte   0b01101
    .byte   0b00000

# 'R' (82)
    .byte   0b11110
    .byte   0b10001
    .byte   0b10001
    .byte   0b11110
    .byte   0b10100
    .byte   0b10010
    .byte   0b10001
    .byte   0b00000

# 'S' (83)
    .byte   0b01111
    .byte   0b10000
    .byte   0b10000
    .byte   0b01110
    .byte   0b00001
    .byte   0b00001
    .byte   0b11110
    .byte   0b00000

# 'T' (84)
    .byte   0b11111
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00000

# 'U' (85)
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b01110
    .byte   0b00000

# 'V' (86)
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b01010
    .byte   0b00100
    .byte   0b00000

# 'W' (87)
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10101
    .byte   0b10101
    .byte   0b10101
    .byte   0b01010
    .byte   0b00000

# 'X' (88)
    .byte   0b10001
    .byte   0b10001
    .byte   0b01010
    .byte   0b00100
    .byte   0b01010
    .byte   0b10001
    .byte   0b10001
    .byte   0b00000

# 'Y' (89)
    .byte   0b10001
    .byte   0b10001
    .byte   0b01010
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00000

# 'Z' (90)
    .byte   0b11111
    .byte   0b00001
    .byte   0b00010
    .byte   0b00100
    .byte   0b01000
    .byte   0b10000
    .byte   0b11111
    .byte   0b00000

# '[' (91)
    .byte   0b01110
    .byte   0b01000
    .byte   0b01000
    .byte   0b01000
    .byte   0b01000
    .byte   0b01000
    .byte   0b01110
    .byte   0b00000

# '\\' (92)
    .byte   0b00000
    .byte   0b10000
    .byte   0b01000
    .byte   0b00100
    .byte   0b00010
    .byte   0b00001
    .byte   0b00000
    .byte   0b00000

# ']' (93)
    .byte   0b01110
    .byte   0b00010
    .byte   0b00010
    .byte   0b00010
    .byte   0b00010
    .byte   0b00010
    .byte   0b01110
    .byte   0b00000

# '^' (94)
    .byte   0b00100
    .byte   0b01010
    .byte   0b10001
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000

# '_' (95)
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b11111

# '`' (96)
    .byte   0b01000
    .byte   0b00100
    .byte   0b00010
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000

# 'a' (97)
    .byte   0b00000
    .byte   0b00000
    .byte   0b01110
    .byte   0b00001
    .byte   0b01111
    .byte   0b10001
    .byte   0b01111
    .byte   0b00000

# 'b' (98)
    .byte   0b10000
    .byte   0b10000
    .byte   0b10110
    .byte   0b11001
    .byte   0b10001
    .byte   0b10001
    .byte   0b11110
    .byte   0b00000

# 'c' (99)
    .byte   0b00000
    .byte   0b00000
    .byte   0b01110
    .byte   0b10000
    .byte   0b10000
    .byte   0b10001
    .byte   0b01110
    .byte   0b00000

# 'd' (100)
    .byte   0b00001
    .byte   0b00001
    .byte   0b01101
    .byte   0b10011
    .byte   0b10001
    .byte   0b10001
    .byte   0b01111
    .byte   0b00000

# 'e' (101)
    .byte   0b00000
    .byte   0b00000
    .byte   0b01110
    .byte   0b10001
    .byte   0b11111
    .byte   0b10000
    .byte   0b01110
    .byte   0b00000

# 'f' (102)
    .byte   0b00110
    .byte   0b01001
    .byte   0b01000
    .byte   0b11100
    .byte   0b01000
    .byte   0b01000
    .byte   0b01000
    .byte   0b00000

# 'g' (103)
    .byte   0b00000
    .byte   0b00000
    .byte   0b01111
    .byte   0b10001
    .byte   0b10001
    .byte   0b01111
    .byte   0b00001
    .byte   0b01110

# 'h' (104)
    .byte   0b10000
    .byte   0b10000
    .byte   0b10110
    .byte   0b11001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b00000

# 'i' (105)
    .byte   0b00100
    .byte   0b00000
    .byte   0b01100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b01110
    .byte   0b00000

# 'j' (106)
    .byte   0b00010
    .byte   0b00000
    .byte   0b00110
    .byte   0b00010
    .byte   0b00010
    .byte   0b00010
    .byte   0b10010
    .byte   0b01100

# 'k' (107)
    .byte   0b10000
    .byte   0b10000
    .byte   0b10010
    .byte   0b10100
    .byte   0b11000
    .byte   0b10100
    .byte   0b10010
    .byte   0b00000

# 'l' (108)
    .byte   0b01100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b01110
    .byte   0b00000

# 'm' (109)
    .byte   0b00000
    .byte   0b00000
    .byte   0b11010
    .byte   0b10101
    .byte   0b10101
    .byte   0b10001
    .byte   0b10001
    .byte   0b00000

# 'n' (110)
    .byte   0b00000
    .byte   0b00000
    .byte   0b10110
    .byte   0b11001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b00000

# 'o' (111)
    .byte   0b00000
    .byte   0b00000
    .byte   0b01110
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b01110
    .byte   0b00000

# 'p' (112)
    .byte   0b00000
    .byte   0b00000
    .byte   0b11110
    .byte   0b10001
    .byte   0b10001
    .byte   0b11110
    .byte   0b10000
    .byte   0b10000

# 'q' (113)
    .byte   0b00000
    .byte   0b00000
    .byte   0b01111
    .byte   0b10001
    .byte   0b10001
    .byte   0b01111
    .byte   0b00001
    .byte   0b00001

# 'r' (114)
    .byte   0b00000
    .byte   0b00000
    .byte   0b10110
    .byte   0b11001
    .byte   0b10000
    .byte   0b10000
    .byte   0b10000
    .byte   0b00000

# 's' (115)
    .byte   0b00000
    .byte   0b00000
    .byte   0b01111
    .byte   0b10000
    .byte   0b01110
    .byte   0b00001
    .byte   0b11110
    .byte   0b00000

# 't' (116)
    .byte   0b01000
    .byte   0b01000
    .byte   0b11100
    .byte   0b01000
    .byte   0b01000
    .byte   0b01001
    .byte   0b00110
    .byte   0b00000

# 'u' (117)
    .byte   0b00000
    .byte   0b00000
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b10011
    .byte   0b01101
    .byte   0b00000

# 'v' (118)
    .byte   0b00000
    .byte   0b00000
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b01010
    .byte   0b00100
    .byte   0b00000

# 'w' (119)
    .byte   0b00000
    .byte   0b00000
    .byte   0b10001
    .byte   0b10001
    .byte   0b10101
    .byte   0b10101
    .byte   0b01010
    .byte   0b00000

# 'x' (120)
    .byte   0b00000
    .byte   0b00000
    .byte   0b10001
    .byte   0b01010
    .byte   0b00100
    .byte   0b01010
    .byte   0b10001
    .byte   0b00000

# 'y' (121)
    .byte   0b00000
    .byte   0b00000
    .byte   0b10001
    .byte   0b10001
    .byte   0b10001
    .byte   0b01111
    .byte   0b00001
    .byte   0b01110

# 'z' (122)
    .byte   0b00000
    .byte   0b00000
    .byte   0b11111
    .byte   0b00010
    .byte   0b00100
    .byte   0b01000
    .byte   0b11111
    .byte   0b00000

# '{' (123)
    .byte   0b00011
    .byte   0b00100
    .byte   0b00100
    .byte   0b01000
    .byte   0b00100
    .byte   0b00100
    .byte   0b00011
    .byte   0b00000

# '|' (124)
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00100
    .byte   0b00000

# '}' (125)
    .byte   0b11000
    .byte   0b00100
    .byte   0b00100
    .byte   0b00010
    .byte   0b00100
    .byte   0b00100
    .byte   0b11000
    .byte   0b00000

# '~' (126)
    .byte   0b00000
    .byte   0b00000
    .byte   0b01000
    .byte   0b10101
    .byte   0b00010
    .byte   0b00000
    .byte   0b00000
    .byte   0b00000
