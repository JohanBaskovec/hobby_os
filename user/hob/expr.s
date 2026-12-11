# =============================================================================
# expr.s - compiling expressions: parsing them, checking their types, and
# emitting their code
# =============================================================================
#
# compile_expr reads an expression, like  (x + 2) * 3 , and emits the
# instructions that compute it. When they run, the result is in a0.
#
# PARSING: one function per precedence level, from the loosest to the
# tightest. Each one first calls the next (tighter) level for its operands:
#
#   compile_expr     a || b
#   compile_and      a && b
#   compile_cmp      a == b   a != b   a < b   a <= b   a > b   a >= b
#   compile_add      a + b    a - b    a | b   a ^ b
#   compile_mul      a * b    a / b    a % b   a << b   a >> b   a & b
#   compile_as       a as T
#   compile_unary    -a   !a   ~a   *p   &x
#   compile_postfix  a[i]   a[i..j]   s.len   s.ptr
#   compile_primary  42   'x'   true   false   null   "text"   ( expression )
#                    a name: a variable, a constant, or a call f(a, b)
#
# CODE: a value is computed into a0. For  left OP right :
#
#   <code for left>       result in a0
#   addi sp, sp, -8       push it: the right side will need a0
#   sd   a0, 0(sp)
#   <code for right>      result in a0
#   ld   t0, 0(sp)        pop the left side into t0
#   addi sp, sp, 8
#   OP   a0, t0, a0       a0 = left OP right
#
# WHAT EACH LEVEL RETURNS, while compiling (step 13):
#
#   a0 = the expression's type (types.inc)
#   a1 = 1 if it's a CONSTANT: its value is known now, and no code was
#        emitted for it. Otherwise 0: the code is emitted, and puts the
#        value in a0 when it runs.
#   a2 = a constant's value
#
# Keeping constants unemitted lets the compiler compute  60 * 60 * 24
# itself ("constant folding"), use a constant directly where it's needed
# (li t0, 5 rather than a push and a pop), and check a number against the
# type it meets: in  b: u8 = 300; , 300 doesn't fit. A literal like 300 has
# the type "a number" until then.
# =============================================================================

.include "tokens.inc"
.include "emit.inc"
.include "symbols.inc"
.include "types.inc"

.equ MAX_CALLS, 16384           # calls to patch at the end

# An operator, in the tables add_ops and mul_ops:
.equ OP_TOKEN,      0
.equ OP_SIGNED,     8           # its instruction for signed integers
.equ OP_UNSIGNED,   16          # ...and for unsigned ones
.equ OP_FOLD,       24          # the routine that computes it now
.equ OP_FLAGS,      32
.equ OP_SIZE,       40
# Its flags:
.equ F_CUT,         1           # the result can go out of range: cut it
.equ F_DIVISION,    2           # / or %: check the divisor isn't 0
.equ F_SHIFT,       4           # << or >>: the right side is any integer
.equ F_POINTER,     8           # + or -: also pointer + integer


.section .text
.global compile_expr, compile_expr_to, compile_unary, expect, check_stack
.global calls_init
.global emit_push, emit_pop, emit_pop_to, emit_check, materialize
.global compile_call, emit_load_var, emit_store_var, resolve_calls
.global compile_op_assign, compile_unary_any, to_value, to_address
.global emit_push_value, emit_load_at, emit_store_at, access_at, var_access

# -----------------------------------------------------------------------------
# compile_expr_to: a0 = the type expected. Compile an expression that must
# be of that type (or become it: a number, null), with its value in a0
# when the code runs. A type error is reported where the expression starts.
# -----------------------------------------------------------------------------
compile_expr_to:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s0, a0
    la      t0, tok_line
    ld      s1, 0(t0)
    la      t0, tok_col
    ld      s2, 0(t0)
    call    compile_expr
    mv      s3, a1
    mv      s4, a2
    mv      a1, s4
    mv      a2, s0
    mv      a3, s1
    mv      a4, s2
    call    check_implicit
    mv      a0, s3
    mv      a1, s4
    call    materialize
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# materialize: a0 = 1 if constant, a1 = its value. A constant's code is
# emitted now: li a0, value. (Otherwise it's already emitted.)
materialize:
    beqz    a0, 1f
    li      a0, A0
    j       emit_li
1:  ret

# -----------------------------------------------------------------------------
# compile_expr: a || b || ...
#
# || stops early: if the left side is true, the right side isn't computed
# at all. So the code branches over it:
#
#   <left>                       a0 = left: 0 or 1
#   bne  a0, zero, end           true: done, the result is 1
#   <right>
# end:
#
# Both sides must be bools. A bool is always kept as 0 or 1, so the result
# is already right.
# -----------------------------------------------------------------------------
compile_expr:
    li      a0, T_OROR
    li      a1, BNE
    la      a2, compile_and
    j       logical_chain

# compile_and: a && b && ...: the same, but stopping when the left is false.
compile_and:
    li      a0, T_ANDAND
    li      a1, BEQ
    la      a2, compile_cmp

# logical_chain: a0 = the operator's token, a1 = the branch that stops
# early (bne for ||, beq for &&), a2 = the next level's function
logical_chain:
    addi    sp, sp, -96
    sd      ra, 88(sp)
    sd      s0, 80(sp)
    sd      s1, 72(sp)
    sd      s2, 64(sp)
    sd      s3, 56(sp)
    sd      s4, 48(sp)
    sd      s5, 40(sp)
    sd      s6, 32(sp)
    sd      s7, 24(sp)
    sd      s8, 16(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    call    check_stack
    la      t0, code_pos
    ld      s3, 0(t0)           # s3 = where this expression's code starts
    jalr    s2                  # The left side.
    la      t0, tok_kind
    ld      t0, 0(t0)
    bne     t0, s0, 9f          # No operator: it's just the left side.
    mv      s4, a1              # s4 = 1 while every side is a constant
    mv      s5, a2              # s5 = the result, if they all are
1:  la      t0, tok_line        # (s7, s8 = the operator's position)
    ld      s7, 0(t0)
    la      t0, tok_col
    ld      s8, 0(t0)
    sd      a1, 8(sp)
    sd      a2, 0(sp)
    call    need_bool
    ld      a0, 8(sp)
    ld      a1, 0(sp)
    call    materialize
    call    lex_next
    la      t0, code_pos        # The branch, to be patched...
    ld      s6, 0(t0)
    mv      a0, s1
    li      a1, A0
    li      a2, ZERO
    li      a3, 0
    call    emit_b
    jalr    s2                  # The right side.
    sd      a1, 8(sp)
    sd      a2, 0(sp)
    call    need_bool
    ld      a0, 8(sp)
    ld      a1, 0(sp)
    and     s4, s4, a0          # Still all constants?
    li      t0, T_OROR
    beq     s0, t0, 2f
    and     s5, s5, a1          # (&&)
    j       3f
2:  or      s5, s5, a1          # (||)
3:  call    materialize
    la      t0, code_pos        # ...to here.
    ld      a1, 0(t0)
    mv      a0, s6
    call    patch_b
    li      a0, TY_BOOL         # The result so far: a bool, in a0.
    li      a1, 0
    li      a2, 0
    la      t0, tok_kind
    ld      t0, 0(t0)
    beq     t0, s0, 1b
    beqz    s4, 9f              # All constants: forget the code, the
    la      t0, code_pos        # result is a constant.
    sd      s3, 0(t0)
    li      a0, TY_BOOL
    li      a1, 1
    mv      a2, s5
9:  ld      ra, 88(sp)
    ld      s0, 80(sp)
    ld      s1, 72(sp)
    ld      s2, 64(sp)
    ld      s3, 56(sp)
    ld      s4, 48(sp)
    ld      s5, 40(sp)
    ld      s6, 32(sp)
    ld      s7, 24(sp)
    ld      s8, 16(sp)
    addi    sp, sp, 96
    ret

# need_bool: a0 = a type, a2 = its value, s7, s8 = a position (in
# logical_chain). It must be bool: && and || only work on bools.
need_bool:
    mv      a1, a2
    li      a2, TY_BOOL
    mv      a3, s7
    mv      a4, s8
    j       check_implicit

# -----------------------------------------------------------------------------
# compile_cmp: a == b, a < b...
#
# RISC-V has one comparison instruction that produces a value: slt ("set if
# less than"), and sltu for unsigned numbers. With the left side in L and
# the right in R:
#
#   a <  b    slt  a0, L, R
#   a >  b    slt  a0, R, L                 (b < a)
#   a >= b    slt  a0, L, R; xori a0, a0, 1 (not a < b)
#   a <= b    slt  a0, R, L; xori a0, a0, 1 (not b < a)
#   a == b    sub  a0, L, R; sltiu a0, a0, 1 (a - b < 1 unsigned: is 0)
#   a != b    sub  a0, L, R; sltu a0, zero, a0
#
# Both sides must have the same type. == and != work on integers, bools
# and pointers; <, <=, >, >= on integers. Comparisons don't chain:
# a < b < c is an error, not (a < b) < c.
# -----------------------------------------------------------------------------
compile_cmp:
    addi    sp, sp, -96
    sd      ra, 88(sp)
    sd      s0, 80(sp)
    sd      s1, 72(sp)
    sd      s2, 64(sp)
    sd      s3, 56(sp)
    sd      s4, 48(sp)
    sd      s5, 40(sp)
    sd      s6, 32(sp)
    sd      s7, 24(sp)
    sd      s8, 16(sp)
    call    compile_add
    la      t0, tok_kind
    ld      s0, 0(t0)
    addi    s0, s0, -T_EQ       # s0 = 0 (==) .. 5 (>=), if it's one
    li      t0, T_GE - T_EQ + 1
    bgeu    s0, t0, 9f          # Not a comparison: the left side is all.
    mv      s1, a0              # s1, s2, s3 = the left side
    mv      s2, a1
    mv      s3, a2
    la      t0, tok_line        # s5, s6 = the operator's position
    ld      s5, 0(t0)
    la      t0, tok_col
    ld      s6, 0(t0)
    call    lex_next
    la      t0, code_pos        # s4 = where the left side's push is
    ld      s4, 0(t0)
    bnez    s2, 1f              # (A constant isn't in a0: no push.)
    call    emit_push
1:  call    compile_add         # The right side: s7, s8 (and its type in
    mv      s7, a1              # a0).
    mv      s8, a2
    mv      a2, a0              # The common type -> 0(sp)
    mv      a0, s1
    mv      a1, s3
    mv      a3, s8
    mv      a4, s5
    mv      a5, s6
    call    unify
    sd      a0, 0(sp)

    li      t0, 2               # Can these values be compared that way?
    bltu    s0, t0, 2f
    call    is_int              # <, <=, >, >=: integers.
    bnez    a0, 3f
    ld      t0, 0(sp)
    li      t1, TY_NUMBER
    beq     t0, t1, 3f
    j       .Lcant_compare
2:  ld      t0, 0(sp)           # ==, !=: integers, bools, pointers. (Not
    li      t1, TY_NULL + 1     # slices or structures, later.)
    bltu    t0, t1, 3f
    mv      a0, t0
    call    is_pointer
    beqz    a0, .Lcant_compare

3:  ld      a0, 0(sp)           # Unsigned comparisons for u8...u64, bool
    call    is_signed           # and pointers; signed for i8...i64 and
    seqz    t0, a0              # numbers.
    ld      t1, 0(sp)
    li      t2, TY_NUMBER
    bne     t1, t2, 4f
    li      t0, 0
4:  sd      t0, 8(sp)

    and     t0, s2, s7          # Both constants: compare them now.
    beqz    t0, 5f
    mv      a0, s0
    mv      a1, s3
    mv      a2, s8
    ld      a3, 8(sp)
    call    fold_compare
    mv      a2, a0
    li      a0, TY_BOOL
    li      a1, 1
    j       8f

5:  mv      a0, s2              # Otherwise: left in L, right in R...
    mv      a1, s3
    mv      a2, s7
    mv      a3, s8
    mv      a4, s4
    call    place_operands      # -> a0 = L, a1 = R
    mv      s1, a0
    mv      s2, a1
    li      s3, SLT             # ...and the instructions.
    ld      t0, 8(sp)
    beqz    t0, 6f
    li      s3, SLTU
6:  slli    t0, s0, 3
    la      t1, cmp_cases
    add     t1, t1, t0
    ld      t0, 0(t1)
    jr      t0

.Lcmp_eq:
    call    emit_sub_l_r
    li      a0, SLTIU
    li      a1, A0
    li      a2, A0
    li      a3, 1
    call    emit_i
    j       7f
.Lcmp_ne:
    call    emit_sub_l_r
    li      a0, SLTU
    li      a1, A0
    li      a2, ZERO
    li      a3, A0
    call    emit_r
    j       7f
.Lcmp_lt:
    mv      a2, s1              # slt a0, L, R
    mv      a3, s2
    j       1f
.Lcmp_gt:
    mv      a2, s2              # slt a0, R, L
    mv      a3, s1
1:  mv      a0, s3
    li      a1, A0
    call    emit_r
    j       7f
.Lcmp_ge:
    mv      a2, s1
    mv      a3, s2
    j       2f
.Lcmp_le:
    mv      a2, s2
    mv      a3, s1
2:  mv      a0, s3
    li      a1, A0
    call    emit_r
    li      a0, XORI            # Then the opposite: xori a0, a0, 1.
    li      a1, A0
    li      a2, A0
    li      a3, 1
    call    emit_i
7:  li      a0, TY_BOOL
    li      a1, 0
    li      a2, 0

8:  la      t0, tok_kind        # Another comparison right after?
    ld      t0, 0(t0)
    addi    t0, t0, -T_EQ
    li      t1, T_GE - T_EQ + 1
    bgeu    t0, t1, 9f
    la      a0, err_chained
    call    tok_error
9:  ld      ra, 88(sp)
    ld      s0, 80(sp)
    ld      s1, 72(sp)
    ld      s2, 64(sp)
    ld      s3, 56(sp)
    ld      s4, 48(sp)
    ld      s5, 40(sp)
    ld      s6, 32(sp)
    ld      s7, 24(sp)
    ld      s8, 16(sp)
    addi    sp, sp, 96
    ret
.Lcant_compare:
    la      a0, err_cant_compare
    ld      a1, 0(sp)
    li      a2, 0
    li      a3, 0
    mv      a4, s5
    mv      a5, s6
    call    type_error

# emit_sub_l_r: emit "sub a0, L, R" (L, R in s1, s2)
emit_sub_l_r:
    li      a0, SUB
    li      a1, A0
    mv      a2, s1
    mv      a3, s2
    j       emit_r

# fold_compare: a0 = 0..5 (== != < <= > >=), a1, a2 = two values,
# a3 = 1 if unsigned -> a0 = 1 or 0
fold_compare:
    li      t0, 2
    bgeu    a0, t0, 1f
    sub     t1, a1, a2          # == and !=
    seqz    t1, t1
    xor     a0, t1, a0          # (!= is the opposite of ==)
    ret
1:  li      t0, 3               # <= and > swap the sides: b < a.
    beq     a0, t0, 2f
    li      t0, 4
    beq     a0, t0, 2f
    j       3f
2:  mv      t1, a1
    mv      a1, a2
    mv      a2, t1
3:  slt     t1, a1, a2
    beqz    a3, 4f
    sltu    t1, a1, a2
4:  li      t0, 3               # <= and >= are the opposites.
    beq     a0, t0, 5f
    li      t0, 5
    beq     a0, t0, 5f
    mv      a0, t1
    ret
5:  xori    a0, t1, 1
    ret

# -----------------------------------------------------------------------------
# unify: the type of an operation on two values.
#   a0 = left type, a1 = left value (if constant), a2 = right type,
#   a3 = right value, a4, a5 = the operator's position, for an error
#   returns a0 = the common type
#
# The same type: that's it. A number meeting an integer type becomes that
# type (if it fits). null meeting a pointer type becomes that type.
# Anything else is an error: Hob doesn't convert on its own.
# -----------------------------------------------------------------------------
unify:
    beq     a0, a2, 9f
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    sd      s5, 8(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    mv      s4, a4
    mv      s5, a5
    li      t0, TY_NUMBER       # The left is a number?
    bne     s0, t0, 1f
    mv      a0, s2
    call    is_int
    beqz    a0, .Lmismatched
    mv      a0, s0              # (Check it fits.)
    mv      a1, s1
    mv      a2, s2
    j       4f
1:  bne     s2, t0, 2f          # The right is a number?
    mv      a0, s0
    call    is_int
    beqz    a0, .Lmismatched
    mv      a0, s2
    mv      a1, s3
    mv      a2, s0
    j       4f
2:  li      t0, TY_NULL         # null and a pointer?
    bne     s0, t0, 3f
    mv      a0, s2
    call    is_pointer
    beqz    a0, .Lmismatched
    mv      a0, s2
    j       8f
3:  bne     s2, t0, .Lmismatched
    mv      a0, s0
    call    is_pointer
    beqz    a0, .Lmismatched
    mv      a0, s0
    j       8f
4:  mv      a3, s4              # a0 = number, a1 = its value, a2 = the
    mv      a4, s5              # type it becomes.
    sd      a2, 0(sp)
    call    check_implicit
    ld      a0, 0(sp)
8:  ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    ld      s5, 8(sp)
    addi    sp, sp, 64
9:  ret
.Lmismatched:                   # "mismatched types: i64 and u8"
    la      a0, err_mismatched
    mv      a1, s0
    la      a2, msg_and
    mv      a3, s2
    mv      a4, s4
    mv      a5, s5
    call    type_error

# -----------------------------------------------------------------------------
# place_operands: emit what puts a binary operation's sides in registers,
# when at least one isn't a constant.
#   a0 = 1 if the left is a constant, a1 = its value,
#   a2 = 1 if the right is a constant, a3 = its value,
#   a4 = where the left side was pushed (if it was)
#   returns a0 = the register with the left side, a1 = the right side's
#
#   left constant:   li t0, left           (the right is in a0) -> t0, a0
#   right constant:  (no push after all)   (the left is in a0)
#                    li t0, right                               -> a0, t0
#   neither:         pop t0                                     -> t0, a0
#
# "No push after all": the left side was pushed before the right side was
# compiled. The right side turned out to be a constant, with no code: so
# the push is the last thing emitted, and it can simply be taken back.
# -----------------------------------------------------------------------------
place_operands:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    beqz    a0, 1f
    li      a0, T0              # Left constant: li t0, left.
    call    emit_li
    li      a0, T0
    li      a1, A0
    j       9f
1:  beqz    a2, 2f
    la      t0, code_pos        # Right constant: take the push back.
    sd      a4, 0(t0)
    li      a0, T0
    mv      a1, a3
    call    emit_li
    li      a0, A0
    li      a1, T0
    j       9f
2:  call    emit_pop            # Neither.
    li      a0, T0
    li      a1, A0
9:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# compile_add, compile_mul: the two arithmetic levels. They work the same
# way, so they share binary_chain, each with its table of operators.
# -----------------------------------------------------------------------------
compile_add:
    la      a0, add_ops
    la      a1, compile_mul
    j       binary_chain

compile_mul:
    la      a0, mul_ops
    la      a1, compile_as

# binary_chain: a0 = the table of operators, a1 = the next level's function
#
# Left to right: a - b - c is (a - b) - c. Each time round the loop, the
# result so far is the left side of the next operator.
binary_chain:
    addi    sp, sp, -96
    sd      ra, 88(sp)
    sd      s0, 80(sp)
    sd      s1, 72(sp)
    sd      s2, 64(sp)
    sd      s3, 56(sp)
    sd      s4, 48(sp)
    sd      s5, 40(sp)
    sd      s6, 32(sp)
    sd      s7, 24(sp)
    sd      s8, 16(sp)
    mv      s0, a0              # s0 = table
    mv      s1, a1              # s1 = next level
    jalr    s1                  # The first operand: s2, s3, s4.
.Lchain:
    mv      s2, a0
    mv      s3, a1
    mv      s4, a2
    la      t0, tok_kind        # Is the next token one of our operators?
    ld      t0, 0(t0)
    mv      s5, s0
1:  ld      t2, OP_TOKEN(s5)
    beqz    t2, 9f              # End of the table: no, done.
    beq     t2, t0, 2f
    addi    s5, s5, OP_SIZE
    j       1b
2:  la      t0, tok_line        # s5 = the operator, s6, s7 = its position
    ld      s6, 0(t0)
    la      t0, tok_col
    ld      s7, 0(t0)
    call    lex_next
    la      t0, code_pos
    ld      s8, 0(t0)           # s8 = where the left side's push is
    bnez    s3, 3f
    call    emit_push
3:  jalr    s1                  # The next operand.
    la      t0, bo_left
    sd      s2, 0(t0)           # type, constant?, value
    sd      s3, 8(t0)
    sd      s4, 16(t0)
    sd      a0, 24(t0)          # (bo_right)
    sd      a1, 32(t0)
    sd      a2, 40(t0)
    mv      a0, s5
    mv      a1, s8
    mv      a2, s6
    mv      a3, s7
    call    finish_binop
    j       .Lchain
9:  mv      a0, s2
    mv      a1, s3
    mv      a2, s4
    ld      ra, 88(sp)
    ld      s0, 80(sp)
    ld      s1, 72(sp)
    ld      s2, 64(sp)
    ld      s3, 56(sp)
    ld      s4, 48(sp)
    ld      s5, 40(sp)
    ld      s6, 32(sp)
    ld      s7, 24(sp)
    ld      s8, 16(sp)
    addi    sp, sp, 96
    ret

# -----------------------------------------------------------------------------
# finish_binop: both sides of a binary operation are compiled: check their
# types, and compute it (now, if both are constants) or emit its code.
#   a0 = the operator (an entry of add_ops or mul_ops),
#   a1 = where the left side was pushed, a2, a3 = the operator's position
#   bo_left, bo_right: each side's type, "constant?", value
#   returns a0, a1, a2: the result's type, "constant?", value
# -----------------------------------------------------------------------------
finish_binop:
    addi    sp, sp, -112
    sd      ra, 104(sp)
    sd      s0, 96(sp)
    sd      s1, 88(sp)
    sd      s2, 80(sp)
    sd      s3, 72(sp)
    sd      s4, 64(sp)
    sd      s5, 56(sp)
    sd      s6, 48(sp)
    sd      s7, 40(sp)
    sd      s8, 32(sp)
    sd      s9, 24(sp)
    sd      s10, 16(sp)
    mv      s0, a0              # s0 = operator
    mv      s1, a1              # s1 = push position
    mv      s9, a2              # s9, s10 = position
    mv      s10, a3
    la      t0, bo_left
    ld      s2, 0(t0)           # s2, s3, s4 = left
    ld      s3, 8(t0)
    ld      s4, 16(t0)
    ld      s5, 24(t0)          # s5, s6, s7 = right
    ld      s6, 32(t0)
    ld      s7, 40(t0)

    ld      t0, OP_FLAGS(s0)    # pointer + integer, pointer - integer?
    andi    t0, t0, F_POINTER
    beqz    t0, 1f
    mv      a0, s2
    call    is_pointer
    bnez    a0, .Lpointer_arith

1:  ld      t0, OP_FLAGS(s0)    # A shift: each side is any integer, the
    andi    t0, t0, F_SHIFT     # result has the left side's type.
    beqz    t0, 2f
    mv      a0, s2
    call    need_integer
    mv      a0, s5
    call    need_integer
    mv      s8, s2              # s8 = the result's type
    j       3f
2:  mv      a0, s2              # The others: the same integer type.
    mv      a1, s4
    mv      a2, s5
    mv      a3, s7
    mv      a4, s9
    mv      a5, s10
    call    unify
    mv      s8, a0
    call    need_integer

3:  ld      t0, OP_FLAGS(s0)    # A division by a constant 0: an error now.
    andi    t0, t0, F_DIVISION
    beqz    t0, 4f
    beqz    s6, 4f
    bnez    s7, 4f
    la      a0, err_div_zero
    mv      a1, s9
    mv      a2, s10
    call    report_error

4:  and     t0, s3, s6          # Both constants: compute it now.
    beqz    t0, 5f
    mv      a0, s8
    call    is_unsigned_int
    mv      a2, a0
    mv      a0, s4
    mv      a1, s7
    ld      t0, OP_FOLD(s0)
    jalr    t0
    mv      a1, s8              # Cut to the type (a number stays as is:
    call    cut_value           # cut_value leaves it).
    mv      a2, a0
    mv      a0, s8
    li      a1, 1
    j       .Lbinop_done

5:  li      t0, TY_NUMBER       # A number shifted by a variable: an i64.
    bne     s8, t0, 6f
    li      s8, TY_I64
6:  mv      a0, s3              # The sides, in registers.
    mv      a1, s4
    mv      a2, s6
    mv      a3, s7
    mv      a4, s1
    call    place_operands
    mv      s2, a0              # s2 = L, s3 = R
    mv      s3, a1
    ld      t0, OP_FLAGS(s0)    # Dividing by a variable: check it at run
    andi    t0, t0, F_DIVISION  # time.
    beqz    t0, 7f
    bnez    s6, 7f
    mv      a0, s3
    mv      a1, s9
    la      a2, rt_div_zero_offset
    call    emit_check
7:  mv      a0, s8              # The instruction: OP a0, L, R
    call    is_unsigned_int
    ld      t0, OP_SIGNED(s0)
    beqz    a0, 8f
    ld      t0, OP_UNSIGNED(s0)
8:  mv      a0, t0
    li      a1, A0
    mv      a2, s2
    mv      a3, s3
    call    emit_r
    ld      t0, OP_FLAGS(s0)    # Then cut the result, if it can be out of
    andi    t0, t0, F_CUT       # range.
    beqz    t0, 9f
    mv      a0, s8
    li      a1, A0
    call    emit_cut
9:  mv      a0, s8
    li      a1, 0
    li      a2, 0
.Lbinop_done:
    ld      ra, 104(sp)
    ld      s0, 96(sp)
    ld      s1, 88(sp)
    ld      s2, 80(sp)
    ld      s3, 72(sp)
    ld      s4, 64(sp)
    ld      s5, 56(sp)
    ld      s6, 48(sp)
    ld      s7, 40(sp)
    ld      s8, 32(sp)
    ld      s9, 24(sp)
    ld      s10, 16(sp)
    addi    sp, sp, 112
    ret

# --- Pointer arithmetic: p + n, p - n ---
#
# p + 1 is the NEXT element: for a *i64, 8 bytes further. So n is
# multiplied by the size of what p points to (a shift: the sizes are 1, 2,
# 4 or 8).
.Lpointer_arith:
    mv      a0, s5              # n: an integer.
    call    need_integer
    mv      a0, s2
    call    pointee
    call    type_size
    li      s8, 0               # s8 = log2(size)
1:  li      t0, 1
    sll     t0, t0, s8
    beq     t0, a0, 2f
    addi    s8, s8, 1
    j       1b
2:  sll     s7, s7, s8          # (A constant n: scaled now.)
    and     t0, s3, s6          # Both constants: now.
    beqz    t0, 3f
    ld      t0, OP_TOKEN(s0)
    add     a2, s4, s7
    li      t1, T_PLUS
    beq     t0, t1, 4f
    sub     a2, s4, s7
4:  mv      a0, s2
    li      a1, 1
    j       .Lbinop_done
3:  bnez    s6, 5f              # n is in a0: scale it.
    beqz    s8, 5f
    li      a0, SLLI
    li      a1, A0
    li      a2, A0
    mv      a3, s8
    call    emit_i
5:  mv      a0, s3
    mv      a1, s4
    mv      a2, s6
    mv      a3, s7
    mv      a4, s1
    call    place_operands
    mv      a2, a0
    mv      a3, a1
    ld      a0, OP_SIGNED(s0)   # add or sub a0, L, R
    li      a1, A0
    call    emit_r
    mv      a0, s2
    li      a1, 0
    li      a2, 0
    j       .Lbinop_done

# need_integer: a0 = a type; s9, s10 = a position. It must be an integer
# type (or a number).
need_integer:
    li      t0, TY_NUMBER
    beq     a0, t0, 1f
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      a0, 0(sp)
    call    is_int
    ld      a1, 0(sp)
    ld      ra, 8(sp)
    addi    sp, sp, 16
    beqz    a0, 2f
1:  ret
2:  la      a0, err_need_integer
    li      a2, 0
    li      a3, 0
    mv      a4, s9
    mv      a5, s10
    j       type_error

# is_unsigned_int: a0 = a type -> a0 = 1 if it's u8 ... u64
is_unsigned_int:
    addi    a0, a0, -TY_U8
    sltiu   a0, a0, TY_U64 - TY_U8 + 1
    ret

# The routines that compute an operation now, for constants:
# a0, a1 = the values, a2 = 1 if unsigned -> a0 = the result.
# They use the very instructions the program would: the result is the same.
fold_add:   add     a0, a0, a1
            ret
fold_sub:   sub     a0, a0, a1
            ret
fold_mul:   mul     a0, a0, a1
            ret
fold_or:    or      a0, a0, a1
            ret
fold_xor:   xor     a0, a0, a1
            ret
fold_and:   and     a0, a0, a1
            ret
fold_sll:   sll     a0, a0, a1
            ret
fold_div:   bnez    a2, 1f
            div     a0, a0, a1
            ret
1:          divu    a0, a0, a1
            ret
fold_rem:   bnez    a2, 1f
            rem     a0, a0, a1
            ret
1:          remu    a0, a0, a1
            ret
fold_shr:   bnez    a2, 1f
            sra     a0, a0, a1
            ret
1:          srl     a0, a0, a1
            ret

# -----------------------------------------------------------------------------
# compile_op_assign: x += e, and the other op=. The current token is the
# op=; x's value (of type a1) is in a0, emitted. a2, a3 = the position.
#   Leaves x OP e in a0, of x's type (anything else is an error).
# -----------------------------------------------------------------------------
compile_op_assign:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    mv      s1, a1              # s1 = x's type
    mv      s2, a2
    mv      s3, a3
    la      t0, tok_kind        # The operator: += is +, ...
    ld      t0, 0(t0)
    addi    t0, t0, -T_PLUS_ASSIGN
    slli    t0, t0, 3
    la      t1, op_assign_tokens
    add     t1, t1, t0
    ld      t0, 0(t1)
    la      s0, add_ops         # ...in the tables.
1:  ld      t1, OP_TOKEN(s0)
    beq     t1, t0, 3f
    bnez    t1, 2f
    la      s0, mul_ops         # (The end of add_ops: on to mul_ops.)
    j       1b
2:  addi    s0, s0, OP_SIZE
    j       1b
3:  la      t0, code_pos
    ld      s4, 0(t0)
    call    emit_push           # Like  x OP e , with x already computed.
    call    lex_next
    call    compile_expr
    la      t0, bo_left
    sd      s1, 0(t0)
    sd      zero, 8(t0)
    sd      zero, 16(t0)
    sd      a0, 24(t0)
    sd      a1, 32(t0)
    sd      a2, 40(t0)
    mv      a0, s0
    mv      a1, s4
    mv      a2, s2
    mv      a3, s3
    call    finish_binop        # (x isn't a constant: neither is this.)
    ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    addi    sp, sp, 64
    ret

# -----------------------------------------------------------------------------
# emit_check: a0 = a register, a1 = a line number, a2 = the address of a
# runtime routine's offset (rt_div_zero_offset, rt_null_offset). Emit:
#
#       bne  reg, zero, ok        not 0: go on
#       li   a0, <line>
#       jal  ra, <routine>        "panic: division by zero, line N"
#   ok:
#
# The processor itself doesn't stop on a division by zero (it returns -1)
# or on a null pointer (address 0 is just unmapped: a page fault, with no
# clear message). The language promises a clear stop, so the compiler adds
# the check.
# -----------------------------------------------------------------------------
emit_check:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      t0, a0
    mv      s1, a1
    mv      s2, a2
    la      t1, code_pos
    ld      s0, 0(t1)           # s0 = the branch's position
    li      a0, BNE
    mv      a1, t0
    li      a2, ZERO
    li      a3, 0
    call    emit_b
    li      a0, A0
    mv      a1, s1
    call    emit_li
    ld      t0, 0(s2)           # The runtime is at the start of the code,
    la      t1, code_pos        # so a routine's offset in the runtime is
    ld      t1, 0(t1)           # also its position in the code.
    li      a0, JAL
    li      a1, RA
    sub     a2, t0, t1
    call    emit_j
    la      t0, code_pos
    ld      a1, 0(t0)
    mv      a0, s0
    call    patch_b
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# compile_as: a as T, a conversion you can see
#
#   integer, number or bool -> integer    cut to the new type's size
#   pointer -> pointer, null -> pointer   nothing to do: the same address
#   pointer <-> i64 or u64                nothing to do: an address is a
#                                         64-bit number
#
# Cutting does the right thing every way: 300 as u8 is 44; an i8 -1 as u8
# is 255; a u8 255 as i8 is -1; an i8 -1 as u64 is the largest u64 (the
# sign is extended first, as in C).
# -----------------------------------------------------------------------------
compile_as:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    sd      s5, 8(sp)
    call    compile_unary
1:  mv      s0, a0              # s0, s1, s2 = the value so far
    mv      s1, a1
    mv      s2, a2
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_AS
    bne     t0, t1, 9f
    la      t0, tok_line
    ld      s4, 0(t0)
    la      t0, tok_col
    ld      s5, 0(t0)
    call    lex_next
    call    parse_type
    mv      s3, a0              # s3 = the new type
    beq     s0, s3, 8f          # The same: nothing to do.
    call    is_int
    beqz    a0, 3f
    li      t0, TY_NUMBER       # To an integer: from an integer, a number
    beq     s0, t0, 2f          # or a bool...
    li      t0, TY_BOOL
    beq     s0, t0, 2f
    mv      a0, s0
    call    is_int
    bnez    a0, 2f
    mv      a0, s0              # ...or a pointer, to an i64 or a u64.
    call    is_pointer
    beqz    a0, .Lcant_convert
    li      t0, TY_I64
    beq     s3, t0, 8f
    li      t0, TY_U64
    beq     s3, t0, 8f
    j       .Lcant_convert
2:  beqz    s1, 21f             # Cut it: a constant now...
    mv      a0, s2
    mv      a1, s3
    call    cut_value
    mv      s2, a0
    j       8f
21: mv      a0, s3              # ...or with instructions.
    li      a1, A0
    call    emit_cut
    j       8f
3:  mv      a0, s3              # To a pointer: from a pointer, null, an
    call    is_pointer          # i64, a u64 or a number.
    beqz    a0, .Lcant_convert
    li      t0, TY_NULL
    beq     s0, t0, 8f
    li      t0, TY_I64
    beq     s0, t0, 8f
    li      t0, TY_U64
    beq     s0, t0, 8f
    li      t0, TY_NUMBER
    beq     s0, t0, 8f
    mv      a0, s0
    call    is_pointer
    beqz    a0, .Lcant_convert
8:  mv      a0, s3              # Now it has the new type.
    mv      a1, s1
    mv      a2, s2
    j       1b
9:  mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    ld      s5, 8(sp)
    addi    sp, sp, 64
    ret
.Lcant_convert:                 # "can't convert bool to *u8"
    la      a0, err_convert
    mv      a1, s0
    la      a2, msg_to
    mv      a3, s3
    mv      a4, s4
    mv      a5, s5
    call    type_error

# -----------------------------------------------------------------------------
# PLACES (step 14). Some expressions are more than a value: they're a PLACE
# in memory, which can be assigned (a[i] = 5;), and whose address can be
# taken (&a[i]). The levels below can return one, with a3 = its kind:
#
#   K_VALUE  just a value (a0, a1, a2 as above)
#   K_VAR    a variable: a4 = SYM_LOCAL or SYM_GLOBAL, a5 = its entry.
#            Nothing emitted yet: its value can be loaded in one instruction
#            (ld a0, -16(s0)), its address computed in one (addi a0, s0,
#            -16), or a value stored into it.
#   K_ADDR   a place whose address the emitted code puts in a0: *p, a[i]
#   K_CONST_ADDR   the same, but read only: an element of a []const
#
# to_value turns any of them into a value. An ARRAY's value is its address:
# arrays are never copied around whole, so the address is all the code
# needs. A SLICE's value takes two registers: a0 = the pointer, a1 = the
# length.
# -----------------------------------------------------------------------------

# compile_unary: like compile_unary_any, then the value
compile_unary:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    compile_unary_any
    call    to_value
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# compile_unary_any: -a, !a, ~a, *p, &x, or a postfix expression
#
#   -a    sub   a0, zero, a0      (0 - a), then cut
#   !a    xori  a0, a0, 1         (a bool is 0 or 1: flip it)
#   ~a    xori  a0, a0, -1        (every bit flipped), then cut
#   *p    the null check: a place, at the address p
#   &x    the address of a place: x, a[i], *p
# -----------------------------------------------------------------------------
compile_unary_any:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s9, 16(sp)
    sd      s10, 8(sp)
    call    check_stack
    la      t0, tok_kind
    ld      s0, 0(t0)           # s0 = the operator
    la      t0, tok_line        # s9, s10 = its position
    ld      s9, 0(t0)
    la      t0, tok_col
    ld      s10, 0(t0)
    li      t0, T_MINUS
    beq     s0, t0, 1f
    li      t0, T_BANG
    beq     s0, t0, 1f
    li      t0, T_TILDE
    beq     s0, t0, 1f
    li      t0, T_STAR
    beq     s0, t0, .Lderef
    li      t0, T_AMP
    beq     s0, t0, .Laddress
    call    compile_postfix
    j       99f

1:  call    lex_next
    call    compile_unary       # -(-x): the operand can be unary too.
    mv      s1, a0              # s1, s2, s3 = the operand
    mv      s2, a1
    mv      s3, a2
    li      t0, T_BANG
    bne     s0, t0, 2f
    mv      a1, s3              # !: a bool.
    li      a2, TY_BOOL
    mv      a3, s9
    mv      a4, s10
    call    check_implicit
    xori    s3, s3, 1           # (If it's a constant: flipped now.)
    bnez    s2, 8f
    li      a0, XORI
    li      a1, A0
    li      a2, A0
    li      a3, 1
    call    emit_i
    j       8f
2:  mv      a0, s1              # - and ~: an integer.
    call    need_integer
    li      t0, T_MINUS
    bne     s0, t0, 3f
    neg     s3, s3
    bnez    s2, 4f
    li      a0, SUB
    li      a1, A0
    li      a2, ZERO
    li      a3, A0
    call    emit_r
    j       5f
3:  not     s3, s3
    bnez    s2, 4f
    li      a0, XORI
    li      a1, A0
    li      a2, A0
    li      a3, -1
    call    emit_i
    j       5f
4:  mv      a0, s3              # A constant: cut now.
    mv      a1, s1
    call    cut_value
    mv      s3, a0
    j       8f
5:  mv      a0, s1              # Otherwise, with instructions.
    li      a1, A0
    call    emit_cut
8:  mv      a0, s1
    mv      a1, s2
    mv      a2, s3
    li      a3, K_VALUE
    j       99f

.Lderef:                        # *p: a place, at the address p.
    call    lex_next
    call    compile_unary
    mv      s1, a0
    mv      s2, a1
    mv      s3, a2
    call    is_pointer
    beqz    a0, .Lnot_pointer
    mv      a0, s2
    mv      a1, s3
    call    materialize
    li      a0, A0              # Not null.
    mv      a1, s9
    la      a2, rt_null_offset
    call    emit_check
    mv      a0, s1
    call    pointee
    li      a1, 0
    li      a2, 0
    li      a3, K_ADDR
    j       99f

.Laddress:                      # &place
    call    lex_next
    la      t0, tok_line        # (s9, s10 = the place's position)
    ld      s9, 0(t0)
    la      t0, tok_col
    ld      s10, 0(t0)
    call    compile_unary_any
    li      t0, K_VALUE
    beq     a3, t0, .Lnot_place
    li      t0, K_CONST_ADDR
    beq     a3, t0, .Lconst_address
    mv      s1, a0
    call    to_address
    mv      a0, s1
    call    pointer_to
    li      a1, 0
    li      a2, 0
    li      a3, K_VALUE

99: ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s9, 16(sp)
    ld      s10, 8(sp)
    addi    sp, sp, 64
    ret
.Lnot_pointer:
    la      a0, err_not_pointer
    mv      a1, s1
    li      a2, 0
    li      a3, 0
    mv      a4, s9
    mv      a5, s10
    call    type_error
.Lnot_place:
    la      a0, err_address
    j       1f
.Lconst_address:
    la      a0, err_const_address
1:  mv      a1, s9
    mv      a2, s10
    call    report_error

# -----------------------------------------------------------------------------
# to_value: a0...a5 = an expression, as compile_unary_any returns it.
# Emit what turns it into a value -> a0, a1, a2 (type, constant?, value).
#
#   K_VAR    load the variable (an array: its address; a slice: 2 loads)
#   K_ADDR   load from the address in a0:
#              a scalar   ld a0, 0(a0)   (or lb, lhu...)
#              a slice    ld a1, 8(a0); ld a0, 0(a0)    (a0 last!)
#              an array   nothing: the address is the value
# -----------------------------------------------------------------------------
to_value:
    li      t0, K_VAR
    beq     a3, t0, 1f
    bnez    a3, 2f              # K_ADDR, K_CONST_ADDR: from the address.
    ret                         # K_VALUE: it's a value already.
1:  addi    sp, sp, -16
    sd      ra, 8(sp)
    mv      a0, a4
    mv      a1, a5
    li      a2, MODE_LOAD
    call    var_access          # -> a0 = the type
    j       9f
2:  addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      a0, 0(sp)
    li      a1, A0
    li      a2, A0
    call    emit_load_at        # (type, rd, base)
    ld      a0, 0(sp)
9:  li      a1, 0
    li      a2, 0
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# to_address: a0...a5 = a place (K_VAR or K_ADDR). Emit what puts its
# address in a0.
to_address:
    li      t0, K_VAR
    beq     a3, t0, 1f
    ret                         # K_ADDR: the address is in a0 already.
1:  addi    sp, sp, -16
    sd      ra, 8(sp)
    mv      a0, a4
    mv      a1, a5
    li      a2, MODE_ADDRESS
    call    var_access
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# emit_load_at:  a0 = a type, a1 = rd, a2 = base: rd = the value at 0(base)
# emit_store_at: a0 = a type, a1 = rs, a2 = base: the value at 0(base) = rs
# Any type: a scalar (by its size), a slice (two words: rs and the next
# register), an array (load: the address itself; store: never asked).
# -----------------------------------------------------------------------------
emit_load_at:
    li      a3, 0
    li      a4, MODE_LOAD
    j       access_at
emit_store_at:
    li      a3, 0
    li      a4, MODE_STORE

# access_at: a0 = type, a1 = register, a2 = base, a3 = offset (it and
# offset + 8 fit in 12 bits), a4 = MODE_LOAD, MODE_STORE or MODE_ADDRESS
access_at:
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
    li      t0, MODE_ADDRESS
    beq     s4, t0, 5f
    call    type_kind
    li      t0, TK_ARRAY
    beq     a0, t0, 4f
    li      t0, TK_STRUCT
    beq     a0, t0, 4f
    li      t0, TK_SLICE
    beq     a0, t0, 2f
    li      t0, TK_CONST_SLICE
    beq     a0, t0, 2f
    mv      a0, s0              # A scalar: one load or store, by its size.
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    li      t0, MODE_LOAD
    bne     s4, t0, 1f
    call    emit_load
    j       9f
1:  call    emit_store
    j       9f
2:  li      t0, MODE_LOAD       # A slice: two words. Loading, the length
    bne     s4, t0, 3f          # first: rd may be the base.
    li      a0, LD
    addi    a1, s1, 1
    mv      a2, s2
    addi    a3, s3, 8
    call    emit_i
    li      a0, LD
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    call    emit_i
    j       9f
3:  li      a0, SD
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    call    emit_s
    li      a0, SD
    addi    a1, s1, 1
    mv      a2, s2
    addi    a3, s3, 8
    call    emit_s
    j       9f
4:  li      t0, MODE_LOAD       # An array's or a structure's value: its
    bne     s4, t0, 9f          # address.
5:  bne     s1, s2, 6f          # (Already there: addi a0, a0, 0 is
    beqz    s3, 9f              # useless.)
6:  li      a0, ADDI            # addi rd, base, offset
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    call    emit_i
9:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# compile_postfix: a primary, then any number of
#   a[i]      an element: a place
#   a[i..j]   a slice of a (a[i..], a[..j], a[..] too)
#   s.len     a slice's or an array's length
#   s.ptr     the pointer to its first element
# -----------------------------------------------------------------------------
compile_postfix:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    compile_primary
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_LBRACKET
    beq     t0, t1, 2f
    li      t1, T_DOT
    beq     t0, t1, 3f
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
2:  call    compile_index
    j       1b
3:  call    compile_field
    j       1b

# -----------------------------------------------------------------------------
# compile_index: a[i] or a[i..j]. a0...a5 = a (any kind); the current token
# is the [.
#
# a[i], with a an array of N elements or a slice, is the element at
# a's address + i * the element's size, if i is in bounds:
#
#   <a>; push                   the array's address (a slice: ptr, len)
#   <i>                         a0 = i
#   li t1, N                    (a slice: ld t1, 0(sp): its length)
#   bltu a0, t1, ok             i < N, compared UNSIGNED: a negative i is
#   mv a1, a0; mv a2, t1        a huge unsigned number, so one comparison
#   li a0, <line>               catches both ends
#   jal ra, rt_index            "panic: index 12 out of bounds (length 10)"
# ok:
#   pop t0                      the address
#   slli a0, a0, 3              i * 8 (for i64s; a mul if not a power of 2)
#   add a0, t0, a0              the element's address: a K_ADDR place
#
# With a constant i, the push is taken back: an array's bound is checked
# now (an error while compiling), and the address is a0 + i * size.
# -----------------------------------------------------------------------------
compile_index:
    addi    sp, sp, -112
    sd      ra, 104(sp)
    sd      s0, 96(sp)
    sd      s1, 88(sp)
    sd      s2, 80(sp)
    sd      s3, 72(sp)
    sd      s4, 64(sp)
    sd      s5, 56(sp)
    sd      s6, 48(sp)
    sd      s7, 40(sp)
    sd      s8, 32(sp)
    sd      s9, 24(sp)
    sd      s10, 16(sp)
    sd      s11, 8(sp)
    mv      s0, a0              # s0 = a's type
    la      t0, tok_line        # s9, s10 = the ['s position
    ld      s9, 0(t0)
    la      t0, tok_col
    ld      s10, 0(t0)
    addi    t0, a3, -K_CONST_ADDR   # 0(sp) = 1 if a is read only
    seqz    t0, t0
    sd      t0, 0(sp)
    call    to_value            # a's value
    mv      a0, s0
    call    type_kind
    mv      s1, a0              # s1 = a's kind: array, slice or pointer
    li      t0, TK_POINTER
    beq     s1, t0, 1f
    li      t0, TK_ARRAY
    beq     s1, t0, 1f
    li      t0, TK_SLICE
    beq     s1, t0, 1f
    li      t0, TK_CONST_SLICE
    bne     s1, t0, .Lcant_index
1:  li      t0, TK_CONST_SLICE  # Read only: the elements of a []const,
    bne     s1, t0, 11f         # and of an array that's read only itself.
    li      t0, 1
    sd      t0, 0(sp)
11: li      t0, TK_ARRAY
    beq     s1, t0, 12f
    li      t0, TK_CONST_SLICE
    beq     s1, t0, 12f
    sd      zero, 0(sp)
12: mv      a0, s0
    call    elem_type
    mv      s2, a0              # s2 = the element's type
    call    type_size
    mv      s3, a0              # s3 = its size
    li      s4, 0               # s4 = N, for an array
    li      t0, TK_ARRAY
    bne     s1, t0, 2f
    mv      a0, s0
    call    array_len
    mv      s4, a0
2:  la      t0, code_pos        # s5 = where a's push is
    ld      s5, 0(t0)
    mv      a0, s0
    call    emit_push_value
    li      s11, 8              # s11 = the bytes pushed
    mv      a0, s1
    call    kind_is_slice
    beqz    a0, 3f
    li      s11, 16
3:  call    lex_next            # ([)
    li      s6, 1               # s6, s7 = i: constant? value (a[..j]: 0)
    li      s7, 0
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_DOTDOT
    beq     t0, t1, .Lslice
    call    compile_index_value
    mv      s6, a1
    mv      s7, a2
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_DOTDOT
    beq     t0, t1, .Lslice
    li      a0, T_RBRACKET
    la      a1, err_rbracket
    call    expect
    li      t0, TK_POINTER
    beq     s1, t0, .Lindex_pointer

    beqz    s6, 6f              # --- a[i] ---
    la      t0, code_pos        # A constant i: no push after all.
    sd      s5, 0(t0)
    li      t0, TK_ARRAY
    bne     s1, t0, 4f
    bgeu    s7, s4, .Lout_of_bounds # An array: checked now.
    j       5f
4:  li      a0, T0              # A slice: li t0, i; checked at run time.
    mv      a1, s7
    call    emit_li
    li      a0, T0
    li      a1, A1
    li      a2, A1
    li      a3, T0
    call    emit_index_check    # (index, length, a register for length)
5:  mul     a1, s7, s3          # a0 += i * size
    li      a0, A0
    call    emit_add_imm
    j       8f
6:  li      t0, TK_ARRAY        # A variable i: the length in t1...
    bne     s1, t0, 7f
    li      a0, T1
    mv      a1, s4
    call    emit_li
    j       71f
7:  li      a0, LD
    li      a1, T1
    li      a2, SP
    li      a3, 0
    call    emit_i
71: li      a0, A0              # ...checked...
    li      a1, T1
    li      a2, T1
    call    emit_index_check
    li      a0, LD              # ...the address back...
    li      a1, T0
    li      a2, SP
    addi    a3, s11, -8
    call    emit_i
    li      a0, ADDI
    li      a1, SP
    li      a2, SP
    mv      a3, s11
    call    emit_i
    li      a0, A0              # ...plus i * size.
    mv      a1, s3
    li      a2, T1
    call    emit_scale
    li      a0, ADD
    li      a1, A0
    li      a2, T0
    li      a3, A0
    call    emit_r
8:  mv      a0, s2              # The element: a place.
    li      a1, 0
    li      a2, 0
    li      a3, K_ADDR
    ld      t0, 0(sp)
    beqz    t0, .Lindex_done
    li      a3, K_CONST_ADDR
    j       .Lindex_done

# --- a[i..j] ---
#   <a>; push; <i>; push; <j>       a0 = j
#   ld t0, 0(sp)                    t0 = i
#   (t2 = the length: li t2, N, or ld t2, 8(sp) for a slice)
#   bltu t2, a0, bad                j > length?
#   bgeu a0, t0, ok                 i <= j?
# bad: jal ra, rt_slice             "panic: slice 3..12 out of bounds..."
# ok:
#   sub a1, a0, t0                  the new length: j - i
#   ld t1, <the pointer>(sp)
#   slli t0, t0, 3                  the new pointer: pointer + i * size
#   add a0, t1, t0
# From a pointer, nothing can be checked: it has no length.
.Lslice:
    mv      a0, s6              # i, pushed.
    mv      a1, s7
    call    materialize
    call    emit_push
    addi    s11, s11, 8
    call    lex_next            # (..)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_RBRACKET
    bne     t0, t1, 3f
    li      t0, TK_POINTER      # a[i..]: j is the length.
    beq     s1, t0, .Lpointer_end
    li      t0, TK_ARRAY
    bne     s1, t0, 2f
    li      a0, A0
    mv      a1, s4
    call    emit_li
    j       4f
2:  li      a0, LD
    li      a1, A0
    li      a2, SP
    li      a3, 8
    call    emit_i
    j       4f
3:  call    compile_index_value # a[i..j]
    mv      a0, a1
    mv      a1, a2
    call    materialize
4:  li      a0, T_RBRACKET
    la      a1, err_rbracket
    call    expect
    li      a0, LD              # ld t0, 0(sp): i
    li      a1, T0
    li      a2, SP
    li      a3, 0
    call    emit_i
    li      t0, TK_POINTER
    beq     s1, t0, 7f
    li      t0, TK_ARRAY        # t2 = the length
    bne     s1, t0, 5f
    li      a0, T2
    mv      a1, s4
    call    emit_li
    j       6f
5:  li      a0, LD
    li      a1, T2
    li      a2, SP
    li      a3, 8
    call    emit_i
6:  la      t0, code_pos        # bltu t2, a0, bad
    ld      s6, 0(t0)
    li      a0, BLTU
    li      a1, T2
    li      a2, A0
    li      a3, 0
    call    emit_b
    la      t0, code_pos        # bgeu a0, t0, ok
    ld      s7, 0(t0)
    li      a0, BGEU
    li      a1, A0
    li      a2, T0
    li      a3, 0
    call    emit_b
    mv      a0, s6              # bad:
    la      t0, code_pos
    ld      a1, 0(t0)
    call    patch_b
    li      s8, 0               # mv a1, t0; mv a2, a0; mv a3, t2
61: li      a0, ADDI
    addi    a1, s8, A1
    la      t0, slice_panic_regs
    add     t0, t0, s8
    lbu     a2, 0(t0)
    li      a3, 0
    call    emit_i
    addi    s8, s8, 1
    li      t0, 3
    blt     s8, t0, 61b
    mv      a0, s9
    la      a1, rt_slice_offset
    call    emit_panic_call
    mv      a0, s7              # ok:
    la      t0, code_pos
    ld      a1, 0(t0)
    call    patch_b
7:  li      a0, SUB             # sub a1, a0, t0
    li      a1, A1
    li      a2, A0
    li      a3, T0
    call    emit_r
    li      a0, LD              # ld t1, <pointer>(sp)
    li      a1, T1
    li      a2, SP
    addi    a3, s11, -8
    call    emit_i
    li      a0, ADDI
    li      a1, SP
    li      a2, SP
    mv      a3, s11
    call    emit_i
    li      a0, T0              # t0 * size
    mv      a1, s3
    li      a2, T2
    call    emit_scale
    li      a0, ADD
    li      a1, A0
    li      a2, T1
    li      a3, T0
    call    emit_r
    li      a0, TK_SLICE        # The type: []T, or []const T from
    ld      t0, 0(sp)           # something read only.
    beqz    t0, 8f
    li      a0, TK_CONST_SLICE
8:  mv      a1, s2
    li      a2, 0
    call    make_type
    li      a1, 0
    li      a2, 0
    li      a3, K_VALUE

.Lindex_done:
    ld      ra, 104(sp)
    ld      s0, 96(sp)
    ld      s1, 88(sp)
    ld      s2, 80(sp)
    ld      s3, 72(sp)
    ld      s4, 64(sp)
    ld      s5, 56(sp)
    ld      s6, 48(sp)
    ld      s7, 40(sp)
    ld      s8, 32(sp)
    ld      s9, 24(sp)
    ld      s10, 16(sp)
    ld      s11, 8(sp)
    addi    sp, sp, 112
    ret
.Lcant_index:                   # "[] works on arrays, slices and pointers..."
    la      a0, err_cant_index
    mv      a1, s0
    li      a2, 0
    li      a3, 0
    mv      a4, s9
    mv      a5, s10
    call    type_error
.Lindex_pointer:
    la      a0, err_index_pointer
    mv      a1, s9
    mv      a2, s10
    call    report_error
.Lpointer_end:
    la      a0, err_pointer_end
    call    tok_error
.Lout_of_bounds:
    la      a0, err_out_of_bounds
    mv      a1, s9
    mv      a2, s10
    call    report_error

# compile_index_value: an index: an expression of an integer type.
#   returns a0, a1, a2 like compile_expr
compile_index_value:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s9, 32(sp)
    sd      s10, 24(sp)
    la      t0, tok_line
    ld      s9, 0(t0)
    la      t0, tok_col
    ld      s10, 0(t0)
    call    compile_expr
    sd      a0, 16(sp)
    sd      a1, 8(sp)
    sd      a2, 0(sp)
    li      t0, TY_NUMBER
    beq     a0, t0, 1f
    call    is_int
    bnez    a0, 1f
    la      a0, err_index_type
    ld      a1, 16(sp)
    li      a2, 0
    li      a3, 0
    mv      a4, s9
    mv      a5, s10
    call    type_error
1:  ld      a0, 16(sp)
    ld      a1, 8(sp)
    ld      a2, 0(sp)
    ld      ra, 40(sp)
    ld      s9, 32(sp)
    ld      s10, 24(sp)
    addi    sp, sp, 48
    ret

# kind_is_slice: a0 = a TK_ kind -> a0 = 1 for TK_SLICE and TK_CONST_SLICE
kind_is_slice:
    addi    a0, a0, -TK_SLICE
    sltiu   a0, a0, 2
    ret

# emit_index_check: a0 = the register with the index, a1 = the one with
# the length, a2 = a register the length can be moved through (a1 itself,
# or t1). s9 = the line, for the panic. Emit:
#   bltu index, length, ok
#   mv a2, length; mv a1, index; li a0, line; jal ra, rt_index
# ok:
emit_index_check:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0
    mv      s1, a1
    la      t0, code_pos
    ld      s3, 0(t0)
    li      a0, BLTU
    mv      a1, s0
    mv      a2, s1
    li      a3, 0
    call    emit_b
    li      a0, ADDI            # mv a2, length (first: it may be a1)
    li      a1, A2
    mv      a2, s1
    li      a3, 0
    call    emit_i
    li      a0, ADDI            # mv a1, index
    li      a1, A1
    mv      a2, s0
    li      a3, 0
    call    emit_i
    mv      a0, s9
    la      a1, rt_index_offset
    call    emit_panic_call
    mv      a0, s3
    la      t0, code_pos
    ld      a1, 0(t0)
    call    patch_b
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# emit_panic_call: a0 = a line, a1 = the address of a runtime routine's
# offset. Emit: li a0, line; jal ra, routine
emit_panic_call:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      a1, 0(sp)
    mv      a1, a0
    li      a0, A0
    call    emit_li
    ld      t0, 0(sp)
    ld      t0, 0(t0)           # The runtime is at the start of the code:
    la      t1, code_pos        # a routine's offset in it is its position.
    ld      t1, 0(t1)
    li      a0, JAL
    li      a1, RA
    sub     a2, t0, t1
    call    emit_j
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# emit_scale: a0 = a register, a1 = a size, a2 = a register it can use.
# Emit: register *= size (a shift for 1, 2, 4, 8...; a mul otherwise).
emit_scale:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    li      t0, 1
    beq     s1, t0, 9f          # times 1: nothing.
    addi    t0, s1, -1          # A power of 2? (size & (size - 1)) == 0
    and     t0, t0, s1
    bnez    t0, 2f
    li      a3, 0               # a3 = log2(size)
1:  srl     t0, s1, a3
    li      t1, 1
    beq     t0, t1, 3f
    addi    a3, a3, 1
    j       1b
3:  li      a0, SLLI
    mv      a1, s0
    mv      a2, s0
    call    emit_i
    j       9f
2:  mv      a0, s2              # li tmp, size; mul reg, reg, tmp
    mv      a1, s1
    call    emit_li
    li      a0, MUL
    mv      a1, s0
    mv      a2, s0
    mv      a3, s2
    call    emit_r
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# emit_add_imm: a0 = a register, a1 = a number. Emit: register += number
# (addi if it fits in 12 bits, else li t1 and add).
emit_add_imm:
    beqz    a1, 9f
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      a0, 0(sp)
    li      t0, 2048
    add     t0, a1, t0
    li      t1, 4096
    bgeu    t0, t1, 1f
    mv      a3, a1
    mv      a1, a0
    mv      a2, a0
    li      a0, ADDI
    call    emit_i
    j       2f
1:  li      a0, T1
    call    emit_li
    li      a0, ADD
    ld      a1, 0(sp)
    mv      a2, a1
    li      a3, T1
    call    emit_r
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
9:  ret

# -----------------------------------------------------------------------------
# compile_field: s.len, s.ptr (the current token is the .), a0...a5 = s
#
#   a slice     .len is in a1 (mv a0, a1); .ptr is in a0
#   an array    .len is N, a constant; .ptr is its address
# Structures, with their own fields, come in step 15.
# -----------------------------------------------------------------------------
compile_field:
    addi    sp, sp, -80
    sd      ra, 72(sp)
    sd      s0, 64(sp)
    sd      s1, 56(sp)
    sd      s2, 48(sp)
    sd      s3, 40(sp)
    mv      s0, a0              # s0 = the type
    mv      s3, a3              # s3, 32(sp), 24(sp) = its kind of place
    sd      a4, 32(sp)
    sd      a5, 24(sp)
    call    lex_next            # (.)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    bne     t0, t1, .Lbad_field
    mv      a0, s0              # A structure's field?
    call    is_struct
    bnez    a0, .Lstruct_field
    mv      a0, s0              # Or through a pointer to a structure?
    call    is_pointer
    beqz    a0, 0f
    mv      a0, s0
    call    pointee
    call    is_struct
    bnez    a0, .Lpointer_field
0:  mv      a0, s0              # Otherwise: .len or .ptr, of a slice or
    call    type_kind           # an array.
    mv      s2, a0
    call    kind_is_slice
    bnez    a0, 0f
    li      t0, TK_ARRAY
    bne     s2, t0, .Lno_fields
0:  la      t0, tok_start       # s1 = 1 for len, 0 for ptr
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    la      a2, name_len
    li      a3, 3
    call    same_name
    mv      s1, a0
    bnez    s1, 1f
    la      t0, tok_start
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    la      a2, name_ptr
    li      a3, 3
    call    same_name
    beqz    a0, .Llen_ptr
1:  mv      a0, s2
    call    kind_is_slice
    bnez    a0, 3f
    beqz    s1, 4f              # An array's .len: N...
    mv      a0, s0
    call    array_len
    mv      a2, a0
    li      a0, TY_I64
    li      a1, 1
    li      t0, K_VAR           # ...a constant, if nothing was emitted
    beq     s3, t0, 8f          # for the array. Else: li a0, N.
    mv      a1, a2
    li      a0, A0
    call    emit_li
    li      a0, TY_I64
    li      a1, 0
    li      a2, 0
    j       8f
3:  call    field_base_value    # A slice: its value...
    beqz    s1, 5f
    li      a0, ADDI            # ...len: mv a0, a1.
    li      a1, A0
    li      a2, A1
    li      a3, 0
    call    emit_i
    li      a0, TY_I64
    li      a1, 0
    li      a2, 0
    j       8f
4:  call    field_base_value    # An array's .ptr: its address.
5:  mv      a0, s0              # .ptr: a pointer to the first element.
    call    elem_type
    call    pointer_to
    li      a1, 0
    li      a2, 0
8:  sd      a0, 16(sp)
    sd      a1, 8(sp)
    sd      a2, 0(sp)
    call    lex_next            # (len, ptr)
    ld      a0, 16(sp)
    ld      a1, 8(sp)
    ld      a2, 0(sp)
    li      a3, K_VALUE
    ld      ra, 72(sp)
    ld      s0, 64(sp)
    ld      s1, 56(sp)
    ld      s2, 48(sp)
    ld      s3, 40(sp)
    addi    sp, sp, 80
    ret
.Lbad_field:
    la      a0, err_field
    call    tok_error
.Llen_ptr:
    la      a0, err_len_ptr
    call    tok_error
.Lno_fields:                    # "i64 has no fields"
    mv      a1, s0
    la      a0, err_no_fields_before
    la      a2, err_no_fields
    j       1f
.Lno_field:                     # "Point has no field with this name"
    mv      a1, s0
    li      a0, 0
    la      a2, err_no_field
1:  li      a3, 0
    la      t0, tok_line
    ld      a4, 0(t0)
    la      t0, tok_col
    ld      a5, 0(t0)
    call    type_error

# p.x, with p a pointer to a structure: the structure it points to (not
# null), then like s.x below.
.Lpointer_field:
    call    field_base_value    # a0 = the pointer
    li      a0, A0
    la      t0, tok_line
    ld      a1, 0(t0)
    la      a2, rt_null_offset
    call    emit_check
    mv      a0, s0
    call    pointee
    mv      s0, a0
    li      s3, K_ADDR
    j       .Lfield_of

# s.x: the field is a place, at the structure's address + the field's
# offset. (A structure's value is its address, like an array's.)
.Lstruct_field:
    li      t0, K_VAR
    bne     s3, t0, 1f
    mv      a0, s0              # A variable: its address first.
    li      a1, 0
    li      a2, 0
    mv      a3, s3
    ld      a4, 32(sp)
    ld      a5, 24(sp)
    call    to_address
    li      s3, K_ADDR
1:  li      t0, K_CONST_ADDR    # In a []const: read only. Anything else
    beq     s3, t0, .Lfield_of  # is at the address in a0.
    li      s3, K_ADDR
.Lfield_of:
    mv      a0, s0
    call    struct_entry
    la      t0, tok_start
    ld      a1, 0(t0)
    la      t0, tok_len
    ld      a2, 0(t0)
    call    find_field
    beqz    a0, .Lno_field
    mv      s1, a0              # s1 = the field
    li      a0, A0              # addi a0, a0, offset
    ld      a1, FD_OFFSET(s1)
    call    emit_add_imm
    call    lex_next            # (the field's name)
    ld      a0, FD_TYPE(s1)
    li      a1, 0
    li      a2, 0
    mv      a3, s3
    ld      ra, 72(sp)
    ld      s0, 64(sp)
    ld      s1, 56(sp)
    ld      s2, 48(sp)
    ld      s3, 40(sp)
    addi    sp, sp, 80
    ret

# field_base_value: (in compile_field) emit the base's value
field_base_value:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    mv      a0, s0
    li      a1, 0
    li      a2, 0
    mv      a3, s3
    ld      a4, 16+32(sp)       # (compile_field's 32(sp) and 24(sp))
    ld      a5, 16+24(sp)
    call    to_value
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# compile_primary: a number, a character, true, false, null, a string,
# ( expression ), or a name. Returns a0...a5 like compile_unary_any.
# -----------------------------------------------------------------------------
compile_primary:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    beq     t0, t1, 4f
    li      t1, T_NUMBER
    beq     t0, t1, 1f
    li      t1, T_CHAR
    beq     t0, t1, 1f
    li      t1, T_STRING
    beq     t0, t1, 5f
    li      a0, TY_BOOL
    li      t1, T_TRUE
    li      a2, 1
    beq     t0, t1, 2f
    li      t1, T_FALSE
    li      a2, 0
    beq     t0, t1, 2f
    li      a0, TY_NULL
    li      t1, T_NULL
    beq     t0, t1, 2f
    li      t1, T_LPAREN
    beq     t0, t1, 3f
    la      a0, err_expected_expr
    call    tok_error

1:  li      a0, TY_NUMBER       # A number or character: a constant.
    la      t0, tok_value
    ld      a2, 0(t0)
2:  sd      a0, 16(sp)
    sd      a2, 8(sp)
    call    lex_next
    ld      a0, 16(sp)
    li      a1, 1
    ld      a2, 8(sp)
    j       8f

3:  call    lex_next            # ( expression )
    call    compile_expr
    sd      a0, 16(sp)
    sd      a1, 8(sp)
    sd      a2, 0(sp)
    li      a0, T_RPAREN
    la      a1, err_expected_rparen
    call    expect
    ld      a0, 16(sp)
    ld      a1, 8(sp)
    ld      a2, 0(sp)
    j       8f

5:  la      t0, tok_value       # "text": a []const u8, its bytes in the
    ld      a0, 0(t0)           # pool of strings.
    la      t0, tok_value_len
    ld      a1, 0(t0)
    call    emit_string
    call    lex_next
    li      a0, TK_CONST_SLICE
    li      a1, TY_U8
    li      a2, 0
    call    make_type
    li      a1, 0
    li      a2, 0
    j       8f

4:  call    compile_name
    j       9f
8:  li      a3, K_VALUE
9:  ld      ra, 24(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# compile_name: a name in an expression
#
#   a variable           a place: K_VAR (nothing emitted yet)
#   a constant           nothing emitted: it's a constant
#   size_of(T)           a constant too: the type's size
#   a function           a call, which must give exactly one value
# -----------------------------------------------------------------------------
compile_name:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    la      t0, tok_start
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    call    find_name           # -> a0 = entry, a1 = what it is
    mv      s0, a0
    mv      s2, a1
    li      t0, SYM_NONE
    beq     a1, t0, .Lunknown
    li      t0, SYM_CONST
    beq     a1, t0, 2f
    li      t0, SYM_FUNC
    beq     a1, t0, 3f
    li      t0, SYM_BUILTIN
    beq     a1, t0, 3f
    li      t0, SYM_STRUCT
    beq     a1, t0, .Lstruct_value
    call    lex_next            # A variable: a place.
    ld      a0, G_TYPE(s0)
    li      t0, SYM_LOCAL
    bne     s2, t0, 1f
    ld      a0, L_TYPE(s0)
1:  li      a1, 0
    li      a2, 0
    li      a3, K_VAR
    mv      a4, s2
    mv      a5, s0
    j       9f
2:  call    lex_next            # A constant.
    ld      a0, G_TYPE(s0)
    li      a1, 1
    ld      a2, G_VALUE(s0)
    j       8f
3:  ld      t0, G_VALUE(s0)     # size_of(T)
    li      t1, BUILTIN_SIZE_OF
    bne     t0, t1, 4f
    call    lex_next
    li      a0, T_LPAREN
    la      a1, err_call_lparen
    call    expect
    call    parse_type
    call    type_size
    mv      s1, a0
    li      a0, T_RPAREN
    la      a1, err_size_of
    call    expect
    li      a0, TY_NUMBER
    li      a1, 1
    mv      a2, s1
    j       8f
4:  ld      t0, G_RESULTS(s0)   # A call, in an expression: it must give one
    li      t1, 1               # value.
    beq     t0, t1, 6f
    la      a0, err_no_value
    bnez    t0, 5f
    call    tok_error
5:  la      a0, err_values
    call    tok_error
6:  call    lex_next
    mv      a0, s0
    call    compile_call
    ld      a0, G_RTYPES(s0)
    li      a1, 0
    li      a2, 0
8:  li      a3, K_VALUE
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret
.Lunknown:
    la      a0, err_unknown
    call    tok_error
.Lstruct_value:
    la      a0, err_struct_value
    call    tok_error

# -----------------------------------------------------------------------------
# compile_call: a0 = the function's entry. The current token is the ( after
# its name.
#   returns a0 = how many results it gives
#
# The arguments are computed one by one and pushed, then loaded into
# a0, a1... just before the call. (They can't go straight into a0, a1...:
# computing the second argument uses a0, and could call other functions.)
#
#   <argument 1>; push            f(x, y + 1):
#   <argument 2>; push
#   ld   a0, 8(sp)                a0 = x
#   ld   a1, 0(sp)                a1 = y + 1
#   addi sp, sp, 16
#   jal  ra, f
#
# A slice takes two registers: its pointer, then its length. So
# f(s: []u8, n: i64) gets s in a0 and a1, n in a2. Eight registers at most.
#
# Each argument must have its parameter's type.
#
# f's position may not be known yet (it can be further down the file, still
# not compiled): the jal is written with offset 0 and remembered, and
# resolve_calls fills them all in at the end.
#
# syscall(n, a, b, c, d) isn't a call: it's the ecall instruction itself,
# with a7 = n and a0..a3 = a, b, c, d.
# -----------------------------------------------------------------------------
compile_call:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0              # s0 = the entry
    li      a0, T_LPAREN
    la      a1, err_call_lparen
    call    expect
    li      s1, 0               # s1 = number of arguments
    li      s3, 0               # s3 = the registers they take
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_RPAREN
    beq     t0, t1, 2f
1:  ld      t0, G_PARAMS(s0)    # One more than it takes: report it here.
    bge     s1, t0, .Lwrong_args
    slli    t0, s1, 3           # The argument, of its parameter's type.
    add     t0, t0, s0
    ld      s2, G_PTYPES(t0)
    mv      a0, s2
    call    compile_expr_to
    mv      a0, s2
    call    emit_push_value
    mv      a0, s2
    call    type_words
    add     s3, s3, a0
    addi    s1, s1, 1
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 2f
    call    lex_next
    j       1b
2:  ld      t0, G_PARAMS(s0)    # Too few: report it at the ).
    bne     s1, t0, .Lwrong_args
    li      a0, T_RPAREN
    la      a1, err_call_rparen
    call    expect

    li      s2, 0               # ld a<i>, (words-1-i)*8(sp)
3:  bge     s2, s3, 4f
    li      a0, LD
    addi    a1, s2, A0
    li      a2, SP
    sub     a3, s3, s2
    addi    a3, a3, -1
    slli    a3, a3, 3
    call    emit_i
    addi    s2, s2, 1
    j       3b
4:  beqz    s3, 5f              # addi sp, sp, 8*words
    li      a0, ADDI
    li      a1, SP
    li      a2, SP
    slli    a3, s3, 3
    call    emit_i

5:  ld      t0, G_KIND(s0)
    li      t1, SYM_BUILTIN
    beq     t0, t1, 7f
    la      t0, calls_count     # Remember this jal, to patch it later.
    ld      t1, 0(t0)
    li      t2, MAX_CALLS
    bgeu    t1, t2, .Ltoo_many_calls
    addi    t2, t1, 1
    sd      t2, 0(t0)
    slli    t1, t1, 4
    la      t0, calls
    ld      t0, 0(t0)
    add     t0, t0, t1
    la      t1, code_pos
    ld      t1, 0(t1)
    sd      t1, 0(t0)           # the jal's position
    sd      s0, 8(t0)           # the function
    li      a0, JAL
    li      a1, RA
    li      a2, 0
    call    emit_j
    j       9f

7:  li      s2, 0               # syscall: a7 = a0, a0 = a1, a1 = a2,
6:  li      a0, ADDI            # a2 = a3, a3 = a4 (addi rd, rs, 0 is "mv").
    li      a1, A7
    beqz    s2, 8f
    addi    a1, s2, A0 - 1
8:  addi    a2, s2, A0
    li      a3, 0
    call    emit_i
    addi    s2, s2, 1
    li      t0, 5
    blt     s2, t0, 6b
    li      a0, ECALL
    call    emit_word

9:  ld      a0, G_RESULTS(s0)
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret
.Lwrong_args:
    la      a0, err_wrong_args
    call    tok_error
.Ltoo_many_calls:
    la      a0, err_too_many_calls
    call    tok_error

# calls_init: get memory for the calls to patch -> a0 = 0, or -1 if there's
# not enough. (256 KiB: in the .bss, it would make hobc's file that much
# bigger.)
calls_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      a0, MAX_CALLS * 16
    call    sbrk
    li      t0, -1
    beq     a0, t0, 1f
    la      t0, calls
    sd      a0, 0(t0)
    li      a0, 0
1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# resolve_calls: every function's position is known now: patch every jal.
resolve_calls:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      s0, calls
    ld      s0, 0(s0)
    la      t0, calls_count
    ld      s1, 0(t0)
1:  beqz    s1, 2f
    ld      a0, 0(s0)
    ld      t0, 8(s0)
    ld      a1, G_VALUE(t0)
    call    patch_j
    addi    s0, s0, 16
    addi    s1, s1, -1
    j       1b
2:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# Variables
#   emit_load_var:  a0 = SYM_LOCAL or SYM_GLOBAL, a1 = the entry
#                   emit: a0 = the variable (a slice: a0 and a1; an array:
#                   its address)
#   emit_store_var: a0, a1 = the same, a2 = a register
#                   emit: the variable = that register (a slice: that
#                   register and the next)
#   var_access:     a0, a1 = the same, a2 = MODE_LOAD, MODE_STORE (a3 = the
#                   register) or MODE_ADDRESS (a0 = the variable's address)
#   All return a0 = the variable's type.
#
# There are three kinds of variables, each found from a register:
#
#   a local          s0 + its offset:       ld a0, -16(s0)
#   a global in      gp + its offset:       ld a0, 24(gp)
#   the bss          (gp is set by the runtime, at the start)
#   a global with    in the program itself, at a known distance from the
#   a value          instruction that uses it. auipc ("add upper immediate
#                    to pc") gives t1 = this instruction's address +
#                    (hi << 12), and the ld adds lo:
#
#                      auipc t1, hi
#                      ld    a0, lo(t1)     address = pc + (hi << 12) + lo
#
#                    lo is signed (-2048..2047), so hi is rounded:
#                    hi = (distance + 0x800) >> 12.
#
# An offset must fit in 12 bits (and offset + 8 too, for a slice's second
# word). A big frame or a big bss can go further: then the address is
# computed first, in t1:  li t1, offset; add t1, s0, t1.
#
# The load or store fits the type: lb for an i8, lbu for a u8, sw for a
# u32... (access_at).
# -----------------------------------------------------------------------------
emit_load_var:
    li      a2, MODE_LOAD
    j       var_access
emit_store_var:
    mv      a3, a2
    li      a2, MODE_STORE
var_access:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    sd      s4, 0(sp)
    mv      s0, a2              # s0 = the mode
    mv      s1, a3              # s1 = the register (to store)
    li      t0, SYM_LOCAL
    bne     a0, t0, 1f
    ld      s4, L_TYPE(a1)      # A local: base s0. (s4 = the type)
    ld      s3, L_OFFSET(a1)    # (s3 = the offset)
    li      s2, S0              # (s2 = the base register)
    j       3f
1:  ld      s4, G_TYPE(a1)
    ld      t0, G_BSS(a1)
    beqz    t0, 2f
    ld      s3, G_VALUE(a1)     # In the bss: base gp.
    li      s2, GP
    j       3f
2:  ld      t0, G_VALUE(a1)     # In the data: base t1, after an auipc.
    la      t1, code_pos
    ld      t1, 0(t1)
    sub     s3, t0, t1          # s3 = the distance
    li      t0, 0x800
    add     a2, s3, t0
    srai    a2, a2, 12          # hi
    slli    t0, a2, 12
    sub     s3, s3, t0          # s3 = lo
    li      a0, AUIPC
    li      a1, T1
    call    emit_u
    li      s2, T1
    li      t0, 2039            # lo + 8 must fit too: if it doesn't,
    ble     s3, t0, 4f          # addi t1, t1, lo first.
    li      a0, ADDI
    li      a1, T1
    li      a2, T1
    mv      a3, s3
    call    emit_i
    li      s3, 0
    j       4f
3:  li      t0, -2048           # An offset too big for 12 bits:
    blt     s3, t0, 31f         # li t1, offset; add t1, base, t1.
    li      t0, 2039
    ble     s3, t0, 4f
31: li      a0, T1
    mv      a1, s3
    call    emit_li
    li      a0, ADD
    li      a1, T1
    mv      a2, s2
    li      a3, T1
    call    emit_r
    li      s2, T1
    li      s3, 0
4:  mv      a0, s4              # The load, store or address itself.
    mv      a1, s1
    li      t0, MODE_STORE
    beq     s0, t0, 5f
    li      a1, A0
5:  mv      a2, s2
    mv      a3, s3
    mv      a4, s0
    call    access_at
    mv      a0, s4
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# emit_push:        emit "addi sp, sp, -8; sd a0, 0(sp)"
# emit_push_value:  a0 = a type. A slice: "addi sp, sp, -16; sd a0, 8(sp);
#                   sd a1, 0(sp)" (its pointer, then its length, like two
#                   values pushed one after the other). Else emit_push.
# emit_pop:         emit "ld t0, 0(sp); addi sp, sp, 8"
# emit_pop_to:      the same, into register a0
# -----------------------------------------------------------------------------
emit_push_value:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    is_slice
    bnez    a0, 1f
    call    emit_push
    j       9f
1:  li      a0, ADDI
    li      a1, SP
    li      a2, SP
    li      a3, -16
    call    emit_i
    li      a0, SD
    li      a1, A0
    li      a2, SP
    li      a3, 8
    call    emit_s
    li      a0, SD
    li      a1, A1
    li      a2, SP
    li      a3, 0
    call    emit_s
9:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

emit_push:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      a0, ADDI
    li      a1, SP
    li      a2, SP
    li      a3, -8
    call    emit_i
    li      a0, SD
    li      a1, A0
    li      a2, SP
    li      a3, 0
    call    emit_s
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

emit_pop:
    li      a0, T0
emit_pop_to:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    mv      a1, a0
    li      a0, LD
    li      a2, SP
    li      a3, 0
    call    emit_i
    li      a0, ADDI
    li      a1, SP
    li      a2, SP
    li      a3, 8
    call    emit_i
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# expect: a0 = a token kind, a1 = an error message.
# The current token must be of that kind: skip it. If it isn't, it's an
# error: report it there.
# -----------------------------------------------------------------------------
expect:
    la      t0, tok_kind
    ld      t0, 0(t0)
    bne     t0, a0, 1f
    j       lex_next
1:  mv      a0, a1
    j       tok_error

# check_stack: stop with an error before the compiler's own stack runs out.
# Every level of parentheses costs a few calls, each with its frame on the
# stack; "((((((((...))))))))" a few hundred deep would overflow it, and
# the program would crash. Better a clear message.
check_stack:
    la      t0, stack_limit     # (Set by hobc's main.)
    ld      t0, 0(t0)
    bltu    sp, t0, 1f
    ret
1:  la      a0, err_too_deep
    j       tok_error

.section .rodata
.balign 8
# The operators: token, signed and unsigned instructions, the routine that
# computes it now, flags. 0 ends the table.
add_ops:
    .dword  T_PLUS, ADD, ADD, fold_add, F_CUT | F_POINTER
    .dword  T_MINUS, SUB, SUB, fold_sub, F_CUT | F_POINTER
    .dword  T_PIPE, OR, OR, fold_or, 0
    .dword  T_CARET, XOR, XOR, fold_xor, 0
    .dword  0, 0, 0, 0, 0
mul_ops:
    .dword  T_STAR, MUL, MUL, fold_mul, F_CUT
    .dword  T_SLASH, DIV, DIVU, fold_div, F_CUT | F_DIVISION
    .dword  T_PERCENT, REM, REMU, fold_rem, F_DIVISION
    .dword  T_SHL, SLL, SLL, fold_sll, F_CUT | F_SHIFT
    .dword  T_SHR, SRA, SRL, fold_shr, F_SHIFT
    .dword  T_AMP, AND, AND, fold_and, 0
    .dword  0, 0, 0, 0, 0

# The operator of each op= (in token order, from += to >>=).
op_assign_tokens:
    .dword  T_PLUS, T_MINUS, T_STAR, T_SLASH, T_PERCENT
    .dword  T_AMP, T_PIPE, T_CARET, T_SHL, T_SHR

# The comparison cases, in token order (T_EQ to T_GE): a "jump table", like
# the kernel's table of system calls.
cmp_cases:
    .dword  .Lcmp_eq, .Lcmp_ne, .Lcmp_lt, .Lcmp_le, .Lcmp_gt, .Lcmp_ge

err_expected_expr:      .asciz "expected an expression: a number, a character, true, false, null, a name or ( ... )"
err_expected_rparen:    .asciz "expected ) to close the ("
err_chained:            .asciz "comparisons don't chain: write a < b && b < c"
err_too_deep:           .asciz "this is nested too deeply"
err_unknown:            .asciz "unknown name"
err_struct_value:       .asciz "this is a structure's name, a type: it has no value (size_of(T) gives its size)"
err_no_value:           .asciz "this function returns nothing: it can't be used as a value"
err_values:             .asciz "this function returns several values: assign them (a, b = f(...);)"
err_call_lparen:        .asciz "a function can only be called: expected ( after its name"
err_call_rparen:        .asciz "expected ) after the arguments"
err_size_of:            .asciz "expected ) after the type"
err_wrong_args:         .asciz "wrong number of arguments"
err_too_many_calls:     .asciz "too many calls in this program (16384 at most)"
err_div_zero:           .asciz "division by zero"
err_mismatched:         .asciz "mismatched types: "
msg_and:                .asciz " and "
err_cant_compare:       .asciz "this comparison doesn't work on "
err_need_integer:       .asciz "expected an integer, found "
err_convert:            .asciz "can't convert "
msg_to:                 .asciz " to "
err_not_pointer:        .asciz "* needs a pointer, found "
err_address:            .asciz "& needs a place: a variable, a[i] or *p"
err_const_address:      .asciz "this is in a []const: it can't be changed, so it has no pointer"
err_rbracket:           .asciz "expected ] after the index"
err_cant_index:         .asciz "[ ] works on arrays, slices and pointers, not on "
err_index_pointer:      .asciz "a pointer has no length to check: slice it first (p[0..n]), then index the slice"
err_pointer_end:        .asciz "a pointer has no length: give the slice's end (p[i..j])"
err_out_of_bounds:      .asciz "this index is out of the array's bounds"
err_index_type:         .asciz "an index must be an integer, found "
err_field:              .asciz "expected a field's name after the ."
err_len_ptr:            .asciz "a slice or an array has two fields: .len and .ptr"
err_no_fields_before:   .asciz ""
err_no_fields:          .asciz " has no fields"
err_no_field:           .asciz " has no field with this name"
name_len:               .ascii "len"
name_ptr:               .ascii "ptr"
slice_panic_regs:       .byte T0, A0, T2

.section .bss
.balign 8
bo_left:        .space 24       # a binary operation's sides: type,
bo_right:       .space 24       # constant?, value (see finish_binop)
calls:          .dword 0        # MAX_CALLS * (position of the jal, function)
calls_count:    .dword 0
