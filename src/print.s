# =============================================================================
# print.s - print numbers on the console
# =============================================================================

.section .text
.global print_hex
.global print_hex_byte
.global print_dec
.global print_signed

# -----------------------------------------------------------------------------
# print_hex_byte: print the low 8 bits of a0 as two hex digits, like 3f.
#   a0 = the value
# -----------------------------------------------------------------------------
print_hex_byte:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)

    mv      s0, a0
    srli    t0, s0, 4           # High digit: bits 4-7
    andi    t0, t0, 0xf
    la      t1, hex_digits
    add     t1, t1, t0
    lbu     a0, 0(t1)
    call    uart_putc
    andi    t0, s0, 0xf         # Low digit: bits 0-3
    la      t1, hex_digits
    add     t1, t1, t0
    lbu     a0, 0(t1)
    call    uart_putc

    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# print_hex: print a 64-bit value in hexadecimal, like 0x0000000080200000.
#   a0 = the value
# -----------------------------------------------------------------------------
print_hex:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)

    mv      s0, a0              # s0 = the value; we'll shift it left as we go
    li      a0, '0'
    call    uart_putc
    li      a0, 'x'
    call    uart_putc

    li      s1, 16              # 16 hex digits in 64 bits
1:  srli    t0, s0, 60          # t0 = the top 4 bits (one hex digit, 0-15)
    la      t1, hex_digits
    add     t1, t1, t0
    lbu     a0, 0(t1)           # a0 = hex_digits[t0]
    call    uart_putc
    slli    s0, s0, 4           # Bring the next 4 bits to the top.
    addi    s1, s1, -1
    bnez    s1, 1b

    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# print_dec: print an unsigned 64-bit value in decimal.
#   a0 = the value
#
# We get digits by repeatedly dividing by 10: the remainder is the last digit.
# That gives the digits backwards, so we write them into a buffer on the stack
# from its end towards its start, then print the buffer.
# -----------------------------------------------------------------------------
print_dec:
    addi    sp, sp, -48         # sp+0 .. sp+23: buffer (20 digits max + zero)
    sd      ra, 40(sp)

    addi    t2, sp, 23          # t2 = where the next digit goes (moving left)
    sb      zero, 0(t2)         # The string's terminating zero.
    li      t1, 10
1:  remu    t0, a0, t1          # t0 = a0 % 10  (the last digit)
    divu    a0, a0, t1          # a0 = a0 / 10
    addi    t0, t0, '0'         # Turn 0-9 into the characters '0'-'9'.
    addi    t2, t2, -1
    sb      t0, 0(t2)
    bnez    a0, 1b              # Continue until nothing is left.

    mv      a0, t2
    call    uart_puts

    ld      ra, 40(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# print_signed: print a signed 64-bit value in decimal ("-5", "42").
#   a0 = the value
# -----------------------------------------------------------------------------
print_signed:
    bgez    a0, print_dec       # Not negative: same as unsigned.
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      a0, 0(sp)
    li      a0, '-'
    call    uart_putc
    ld      a0, 0(sp)
    neg     a0, a0              # (-(-2^63) is -2^63 again, but as an
    call    print_dec           # unsigned number that's 2^63: correct.)
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

.section .rodata
hex_digits:
    .ascii  "0123456789abcdef"
