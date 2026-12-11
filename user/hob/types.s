# =============================================================================
# types.s - types: the table of made types, sizes, and the code that keeps
# every value the right size
# =============================================================================
#
#   types_init()                  an empty type table
#   parse_type()                  read a type in the source -> its number
#   pointer_to(t)                 the type *t
#   is_pointer(t), pointee(t)     is t a pointer? the type it points to
#   is_int(t), is_signed(t)       an integer type? signed?
#   type_size(t)                  its size in bytes
#
#   cut_value(v, t)               v cut to t's size, while compiling
#   emit_cut(t, reg)              the instructions that cut reg to t's size
#   emit_load(t, rd, base, off)   rd = the t at base + off
#   emit_store(t, rs, base, off)  the t at base + off = rs
#
#   check_implicit(from, v, to, line, col)   can a value of type "from" go
#                                 where a "to" is expected? If not, report
#                                 the error there.
#   type_error(...)               "expected u8, found i64" and the like
#
# HOW VALUES ARE KEPT. The processor computes on 64 bits. A u8 in a
# register is always kept as a number from 0 to 255: its upper 56 bits are
# 0 ("zero-extended"). An i8 is kept from -128 to 127: its upper bits are
# copies of its sign bit ("sign-extended"). Then comparing, dividing or
# shifting the 64-bit registers gives the right answer for the small type.
#
# After an operation that can go out of range (200 + 100 in a u8 makes 300),
# the compiler cuts the result back: emit_cut. That's the wrap-around the
# language promises: 300 becomes 44.
# =============================================================================

.include "types.inc"
.include "emit.inc"
.include "tokens.inc"

.equ MAX_TYPES, 256

.section .text
.global types_init, parse_type, pointer_to, is_pointer, pointee
.global is_int, is_signed, type_size, cut_value, emit_cut
.global emit_load, emit_store, check_implicit, type_error

types_init:
    la      t0, types_count
    sd      zero, 0(t0)
    ret

# -----------------------------------------------------------------------------
# parse_type: read a type: i8 ... u64, bool, or *T
#   returns a0 = its number
# -----------------------------------------------------------------------------
parse_type:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    call    check_stack         # (*****...: each * is a call.)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_STAR
    bne     t0, t1, 1f
    call    lex_next            # *T: a pointer.
    call    parse_type
    call    pointer_to
    j       9f
1:  li      t1, T_NAME
    bne     t0, t1, .Lbad_type
    li      s0, TY_I8           # Compare with each basic type's name.
2:  li      t0, TY_BOOL
    bgt     s0, t0, .Lbad_type
    slli    t0, s0, 3
    la      t1, type_names
    add     t1, t1, t0
    ld      s1, 0(t1)           # s1 = its name (zero-terminated)
    mv      a2, s1
3:  lbu     t0, 0(a2)           # (its length)
    beqz    t0, 4f
    addi    a2, a2, 1
    j       3b
4:  sub     a3, a2, s1
    mv      a2, s1
    la      t0, tok_start
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    call    same_name
    bnez    a0, 5f
    addi    s0, s0, 1
    j       2b
5:  call    lex_next
    mv      a0, s0
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret
.Lbad_type:
    la      a0, err_type
    call    tok_error

# -----------------------------------------------------------------------------
# pointer_to: a0 = a type -> a0 = the type "pointer to it"
# The type table is searched first: *i64 is made once, and always has the
# same number.
# -----------------------------------------------------------------------------
pointer_to:
    la      t0, types
    la      t1, types_count
    ld      t1, 0(t1)
    li      t2, 0               # t2 = index
1:  beq     t2, t1, 2f
    ld      t3, TE_KIND(t0)
    li      t4, TK_POINTER
    bne     t3, t4, 3f
    ld      t3, TE_ELEM(t0)
    beq     t3, a0, 4f          # Found.
3:  addi    t0, t0, TE_SIZE
    addi    t2, t2, 1
    j       1b
2:  li      t3, MAX_TYPES       # Not found: make it.
    bgeu    t1, t3, .Ltoo_many_types
    addi    t3, t1, 1
    la      t4, types_count
    sd      t3, 0(t4)
    li      t3, TK_POINTER
    sd      t3, TE_KIND(t0)
    sd      a0, TE_ELEM(t0)
4:  addi    a0, t2, TY_FIRST_MADE
    ret
.Ltoo_many_types:
    la      a0, err_too_many_types
    j       tok_error

# type_entry: a0 = a made type -> t0 = its entry
type_entry:
    addi    t0, a0, -TY_FIRST_MADE
    slli    t0, t0, 4           # * TE_SIZE
    la      t1, types
    add     t0, t0, t1
    ret

# is_pointer: a0 = a type -> a0 = 1 if it's a pointer, else 0
is_pointer:
    li      t0, TY_FIRST_MADE
    blt     a0, t0, 1f
    mv      t2, ra
    call    type_entry
    mv      ra, t2
    ld      t0, TE_KIND(t0)
    addi    a0, t0, -TK_POINTER
    seqz    a0, a0
    ret
1:  li      a0, 0
    ret

# pointee: a0 = a pointer type -> a0 = the type it points to
pointee:
    mv      t2, ra
    call    type_entry
    mv      ra, t2
    ld      a0, TE_ELEM(t0)
    ret

# is_int: a0 = a type -> a0 = 1 if it's i8 ... u64
is_int:
    addi    a0, a0, -TY_I8
    sltiu   a0, a0, TY_U64 - TY_I8 + 1
    ret

# is_signed: a0 = a type -> a0 = 1 if it's i8 ... i64
is_signed:
    addi    a0, a0, -TY_I8
    sltiu   a0, a0, TY_I64 - TY_I8 + 1
    ret

# type_size: a0 = a type -> a0 = its size in bytes
type_size:
    li      t0, TY_FIRST_MADE
    bge     a0, t0, 1f
    la      t0, basic_sizes
    add     t0, t0, a0
    lbu     a0, 0(t0)
    ret
1:  li      a0, 8               # (A pointer: 8 bytes.)
    ret

# -----------------------------------------------------------------------------
# cut_value: a0 = a value, a1 = a type -> a0 = the value cut to that type
# (as emit_cut's instructions would, but now, while compiling: for
# constants). Not an integer type, or 64 bits: unchanged.
#
# The trick, for a u8: shift left by 56, so the 8 bits are at the top, then
# shift right by 56, bringing in zeros (srl). For an i8, the right shift
# copies the sign bit instead (sra).
# -----------------------------------------------------------------------------
cut_value:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1
    mv      a0, s1
    call    is_int
    beqz    a0, 9f
    mv      a0, s1
    call    type_size
    slli    t0, a0, 3           # t0 = 64 - 8 * size
    li      t1, 64
    sub     t0, t1, t0
    sll     s0, s0, t0
    mv      a0, s1
    call    is_signed
    beqz    a0, 1f
    sra     s0, s0, t0
    j       9f
1:  srl     s0, s0, t0
9:  mv      a0, s0
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# emit_cut: a0 = a type, a1 = a register. Emit what cuts the register's
# value to the type:
#
#   u8    andi  r, r, 255
#   u16   slli  r, r, 48;  srli r, r, 48
#   u32   slli  r, r, 32;  srli r, r, 32
#   i8    slli  r, r, 56;  srai r, r, 56
#   i16   slli  r, r, 48;  srai r, r, 48
#   i32   addiw r, r, 0     (the "w" instructions compute on 32 bits, and
#                            sign-extend the result)
#   i64, u64, and the others: nothing
# -----------------------------------------------------------------------------
emit_cut:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0
    mv      s1, a1
    call    is_int
    beqz    a0, 9f
    mv      a0, s0
    call    type_size
    li      t0, 8
    beq     a0, t0, 9f
    li      t0, TY_U8
    bne     s0, t0, 1f
    li      a0, ANDI
    mv      a1, s1
    mv      a2, s1
    li      a3, 255
    call    emit_i
    j       9f
1:  li      t0, TY_I32
    bne     s0, t0, 2f
    li      a0, ADDIW
    mv      a1, s1
    mv      a2, s1
    li      a3, 0
    call    emit_i
    j       9f
2:  slli    t0, a0, 3           # s2 = 64 - 8 * size
    li      s2, 64
    sub     s2, s2, t0
    li      a0, SLLI
    mv      a1, s1
    mv      a2, s1
    mv      a3, s2
    call    emit_i
    mv      a0, s0
    call    is_signed
    li      t0, SRLI
    beqz    a0, 3f
    li      t0, SRAI
3:  mv      a0, t0
    mv      a1, s1
    mv      a2, s1
    mv      a3, s2
    call    emit_i
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# emit_load:  a0 = a type, a1 = rd, a2 = base register, a3 = offset
# emit_store: a0 = a type, a1 = the register to store, a2 = base, a3 = offset
#
# The instruction depends on the size: lb/lh/lw/ld, sb/sh/sw/sd. Loads of
# signed types sign-extend (lb), the others zero-extend (lbu): the value
# arrives in the register already kept the right way.
# -----------------------------------------------------------------------------
emit_load:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    call    type_size
    srli    t0, a0, 1           # size 1, 2, 4, 8 -> 0, 1, 2, 4...
    li      t1, 4
    bne     t0, t1, 2f
    li      t0, 3               # ...-> 0, 1, 2, 3: the index in the table
2:  sd      t0, 0(sp)
    mv      a0, s0
    call    is_signed
    ld      t0, 0(sp)
    slli    t0, t0, 3
    la      t1, loads_unsigned
    beqz    a0, 3f
    la      t1, loads_signed
3:  add     t1, t1, t0
    ld      a0, 0(t1)
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    call    emit_i
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

emit_store:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    call    type_size
    srli    t0, a0, 1           # 1, 2, 4, 8 -> 0, 1, 2, 4
    li      t1, 4
    bne     t0, t1, 1f
    li      t0, 3
1:  slli    t0, t0, 3
    la      t1, stores
    add     t1, t1, t0
    ld      a0, 0(t1)
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    call    emit_s
    ld      ra, 40(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# check_implicit: a0 = the type of a value, a1 = its value if it's a
# constant, a2 = the type expected, a3, a4 = line and column for an error.
#
# Hob converts on its own only in these cases:
#   - a number (a literal) to an integer type, if it fits: 200 in a u8 yes,
#     300 no. For the 64-bit types, any 64-bit number fits:
#     0xffff_ffff_ffff_ffff is -1 in an i64, the largest u64 in a u64.
#   - null to any pointer type
# Everything else needs an "as". Returns only if it's fine.
# -----------------------------------------------------------------------------
check_implicit:
    beq     a0, a2, 9f          # The same type: fine.
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    mv      s4, a4
    li      t0, TY_NUMBER
    bne     s0, t0, 2f
    mv      a0, s2              # A number, to an integer type?
    call    is_int
    beqz    a0, .Lmismatch
    mv      a0, s1              # Does it fit? (Cutting it changes nothing.)
    mv      a1, s2
    call    cut_value
    bne     a0, s1, .Lnot_fit
    j       8f
2:  li      t0, TY_NULL         # null, to a pointer type?
    bne     s0, t0, .Lmismatch
    mv      a0, s2
    call    is_pointer
    beqz    a0, .Lmismatch
8:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
9:  ret
.Lmismatch:                     # "expected u8, found i64"
    la      a0, msg_expected
    mv      a1, s2
    la      a2, msg_found
    mv      a3, s0
    mv      a4, s3
    mv      a5, s4
    call    type_error
.Lnot_fit:                      # "this number doesn't fit in a u8"
    la      a0, msg_not_fit
    mv      a1, s2
    li      a2, 0
    li      a3, 0
    mv      a4, s3
    mv      a5, s4
    call    type_error

# -----------------------------------------------------------------------------
# type_error: report an error made of up to four parts:
#   a0 = text, a1 = a type, a2 = text, a3 = a type (each 0 if absent),
#   a4, a5 = line and column
# For example ("expected ", u8, ", found ", i64): "expected u8, found i64".
# -----------------------------------------------------------------------------
type_error:
    addi    sp, sp, -48
    sd      a1, 32(sp)
    sd      a2, 24(sp)
    sd      a3, 16(sp)
    sd      a4, 8(sp)
    sd      a5, 0(sp)
    la      a1, msg_buf         # a1 = where to write, all along
    call    append_text
    ld      a0, 32(sp)
    call    append_type
    ld      a0, 24(sp)
    call    append_text
    ld      a0, 16(sp)
    call    append_type
    sb      zero, 0(a1)
    la      a0, msg_buf
    ld      a1, 8(sp)
    ld      a2, 0(sp)
    call    report_error        # (doesn't return)

# append_text: a0 = a zero-terminated text (or 0), a1 = where -> a1 = after
append_text:
    beqz    a0, 2f
1:  lbu     t0, 0(a0)
    beqz    t0, 2f
    la      t1, msg_buf_end     # (Never past the buffer.)
    bgeu    a1, t1, 2f
    sb      t0, 0(a1)
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       1b
2:  ret

# append_type: a0 = a type (or 0), a1 = where -> a1 = after its name
# A pointer is "*" and the name of what it points to.
append_type:
    beqz    a0, 9f
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
1:  li      t0, TY_FIRST_MADE   # As many * as there are pointers...
    blt     s0, t0, 2f
    la      a0, msg_star
    call    append_text
    mv      a0, s0
    call    pointee
    mv      s0, a0
    j       1b
2:  slli    t0, s0, 3           # ...then the basic type's name.
    la      t1, type_names
    add     t1, t1, t0
    ld      a0, 0(t1)
    call    append_text
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
9:  ret

.section .rodata
.balign 8
type_names:
    .dword  0, name_i8, name_i16, name_i32, name_i64
    .dword  name_u8, name_u16, name_u32, name_u64, name_bool
    .dword  name_number, name_null
loads_signed:   .dword LB, LH, LW, LD
loads_unsigned: .dword LBU, LHU, LWU, LD
stores:         .dword SB, SH, SW, SD
#                   -  i8 i16 i32 i64 u8 u16 u32 u64 bool number null
basic_sizes:    .byte 0, 1, 2,  4,  8,  1, 2,  4,  8,  1,   8,     8

name_i8:        .asciz "i8"
name_i16:       .asciz "i16"
name_i32:       .asciz "i32"
name_i64:       .asciz "i64"
name_u8:        .asciz "u8"
name_u16:       .asciz "u16"
name_u32:       .asciz "u32"
name_u64:       .asciz "u64"
name_bool:      .asciz "bool"
name_number:    .asciz "a number"
name_null:      .asciz "null"
msg_star:       .asciz "*"
msg_expected:   .asciz "expected "
msg_found:      .asciz ", found "
msg_not_fit:    .asciz "this number doesn't fit in "
err_type:       .asciz "expected a type: i8, i16, i32, i64, u8, u16, u32, u64, bool, or *type"
err_too_many_types: .asciz "too many different types (256 at most)"

.section .bss
.balign 8
types:          .space MAX_TYPES * TE_SIZE
types_count:    .dword 0
msg_buf:        .space 127
msg_buf_end:    .space 1
