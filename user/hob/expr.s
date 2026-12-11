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
#   compile_primary  42   'x'   true   false   null   ( expression )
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

.equ MAX_CALLS, 4096            # calls to patch at the end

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

# What var_access does with a variable
.equ MODE_LOAD,     0
.equ MODE_STORE,    1
.equ MODE_ADDRESS,  2

.section .text
.global compile_expr, compile_expr_to, compile_unary, expect, check_stack
.global emit_push, emit_pop, emit_pop_to, emit_check, materialize
.global compile_call, emit_load_var, emit_store_var, resolve_calls
.global compile_op_assign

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
# compile_unary: -a, !a, ~a, *p, &x, or a primary
#
#   -a    sub   a0, zero, a0      (0 - a), then cut
#   !a    xori  a0, a0, 1         (a bool is 0 or 1: flip it)
#   ~a    xori  a0, a0, -1        (every bit flipped), then cut
#   *p    the null check, then a load: ld a0, 0(a0) (or lb, lw...)
#   &x    the variable's address: addi a0, s0, offset (a local)
# -----------------------------------------------------------------------------
compile_unary:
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
    call    compile_primary
    j       9f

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
    j       9f

.Lderef:                        # *p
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
    li      a0, A0              # Not null...
    mv      a1, s9
    la      a2, rt_null_offset
    call    emit_check
    mv      a0, s1              # ...then load what it points to.
    call    pointee
    mv      s1, a0
    li      a1, A0
    li      a2, A0
    li      a3, 0
    call    emit_load
    mv      a0, s1
    li      a1, 0
    li      a2, 0
    j       9f

.Laddress:                      # &x
    call    lex_next
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    bne     t0, t1, .Lnot_variable
    la      t0, tok_start
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    call    find_name
    li      t0, SYM_LOCAL
    beq     a1, t0, 1f
    li      t0, SYM_GLOBAL
    bne     a1, t0, .Lnot_variable
1:  mv      a2, a0              # var_access(kind, entry, MODE_ADDRESS)
    mv      a0, a1
    mv      a1, a2
    li      a2, MODE_ADDRESS
    call    var_access          # -> a0 = the variable's type
    call    pointer_to
    mv      s1, a0
    call    lex_next
    mv      a0, s1
    li      a1, 0
    li      a2, 0

9:  ld      ra, 56(sp)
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
.Lnot_variable:
    la      a0, err_address
    call    tok_error

# -----------------------------------------------------------------------------
# compile_primary: a number, a character, true, false, null,
# ( expression ), or a name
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
    j       9f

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
    j       9f

4:  call    compile_name
9:  ld      ra, 24(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# compile_name: a name in an expression
#
#   a local variable     ld   a0, offset(s0)    (lb, lw...: by its type)
#   a global variable    auipc t1, ...; ld a0, ...(t1)   (see var_access)
#   a constant           nothing emitted: it's a constant
#   size_of(T)           a constant too: the type's size
#   a function           a call, which must give exactly one value
# -----------------------------------------------------------------------------
compile_name:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      t0, tok_start
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    call    find_name           # -> a0 = entry, a1 = what it is
    mv      s0, a0
    li      t0, SYM_NONE
    beq     a1, t0, .Lunknown
    li      t0, SYM_CONST
    beq     a1, t0, 2f
    li      t0, SYM_FUNC
    beq     a1, t0, 3f
    li      t0, SYM_BUILTIN
    beq     a1, t0, 3f
    mv      a0, a1              # A variable.
    mv      a1, s0
    li      a2, MODE_LOAD
    call    var_access
    mv      s1, a0
    call    lex_next
    mv      a0, s1
    li      a1, 0
    li      a2, 0
    j       9f
2:  call    lex_next            # A constant.
    ld      a0, G_TYPE(s0)
    li      a1, 1
    ld      a2, G_VALUE(s0)
    j       9f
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
    j       9f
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
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret
.Lunknown:
    la      a0, err_unknown
    call    tok_error

# -----------------------------------------------------------------------------
# compile_call: a0 = the function's entry. The current token is the ( after
# its name.
#   returns a0 = how many results it gives (in a0, a1...)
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
# Each argument must have its parameter's type.
#
# f's position may not be known yet (it can be further down the file, still
# not compiled): the jal is written with offset 0 and remembered, and
# resolve_calls fills them all in at the end.
#
# syscall(n, a, b, c) isn't a call: it's the ecall instruction itself, with
# a7 = n and a0..a2 = a, b, c.
# -----------------------------------------------------------------------------
compile_call:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0              # s0 = the entry
    li      a0, T_LPAREN
    la      a1, err_call_lparen
    call    expect
    li      s1, 0               # s1 = number of arguments
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_RPAREN
    beq     t0, t1, 2f
1:  ld      t0, G_PARAMS(s0)    # One more than it takes: report it here.
    bge     s1, t0, .Lwrong_args
    slli    t0, s1, 3           # The argument, of its parameter's type.
    add     t0, t0, s0
    ld      a0, G_PTYPES(t0)
    call    compile_expr_to
    call    emit_push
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

    li      s2, 0               # ld a<i>, (n-1-i)*8(sp)
3:  bge     s2, s1, 4f
    li      a0, LD
    addi    a1, s2, A0
    li      a2, SP
    sub     a3, s1, s2
    addi    a3, a3, -1
    slli    a3, a3, 3
    call    emit_i
    addi    s2, s2, 1
    j       3b
4:  beqz    s1, 5f              # addi sp, sp, 8*n
    li      a0, ADDI
    li      a1, SP
    li      a2, SP
    slli    a3, s1, 3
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
6:  li      a0, ADDI            # a2 = a3 (addi rd, rs, 0 is "mv").
    li      a1, A7
    beqz    s2, 8f
    addi    a1, s2, A0 - 1
8:  addi    a2, s2, A0
    li      a3, 0
    call    emit_i
    addi    s2, s2, 1
    li      t0, 4
    blt     s2, t0, 6b
    li      a0, ECALL
    call    emit_word

9:  ld      a0, G_RESULTS(s0)
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret
.Lwrong_args:
    la      a0, err_wrong_args
    call    tok_error
.Ltoo_many_calls:
    la      a0, err_too_many_calls
    call    tok_error

# resolve_calls: every function's position is known now: patch every jal.
resolve_calls:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      s0, calls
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
#                   emit: a0 = the variable
#   emit_store_var: a0, a1 = the same, a2 = a register
#                   emit: the variable = that register
#   var_access:     a0, a1 = the same, a2 = MODE_LOAD, MODE_STORE (a3 = the
#                   register) or MODE_ADDRESS (a0 = the variable's address)
#   All return a0 = the variable's type.
#
# A local is at a fixed offset from s0:   ld a0, -16(s0)
#
# A global is somewhere in the program, at a known distance from the
# instruction that uses it. auipc ("add upper immediate to pc") gives
# t1 = this instruction's address + (hi << 12), and the ld adds lo:
#
#   auipc t1, hi
#   ld    a0, lo(t1)          address = pc + (hi << 12) + lo
#
# lo is signed (-2048..2047), so hi is rounded: hi = (distance + 0x800) >> 12.
# Like everything else, it works wherever the program is loaded.
#
# The load or store fits the type: lb for an i8, lbu for a u8, sw for a
# u32... (emit_load, emit_store).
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
    bne     a0, t0, 2f
    ld      s4, L_TYPE(a1)      # A local: base s0. (s4 = the type)
    ld      s3, L_OFFSET(a1)    # (s3 = the offset)
    li      s2, S0              # (s2 = the base register)
    j       3f
2:  ld      s4, G_TYPE(a1)      # A global: base t1, after an auipc.
    ld      t0, G_VALUE(a1)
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
3:  li      t0, MODE_LOAD
    bne     s0, t0, 4f
    mv      a0, s4              # lb/lh/lw/ld a0, offset(base)
    li      a1, A0
    mv      a2, s2
    mv      a3, s3
    call    emit_load
    j       9f
4:  li      t0, MODE_STORE
    bne     s0, t0, 5f
    mv      a0, s4              # sb/sh/sw/sd reg, offset(base)
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    call    emit_store
    j       9f
5:  li      a0, ADDI            # addi a0, base, offset
    li      a1, A0
    mv      a2, s2
    mv      a3, s3
    call    emit_i
9:  mv      a0, s4
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    ld      s4, 0(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# emit_push:    emit "addi sp, sp, -8; sd a0, 0(sp)"
# emit_pop:     emit "ld t0, 0(sp); addi sp, sp, 8"
# emit_pop_to:  the same, into register a0
# -----------------------------------------------------------------------------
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
err_no_value:           .asciz "this function returns nothing: it can't be used as a value"
err_values:             .asciz "this function returns several values: assign them (a, b = f(...);)"
err_call_lparen:        .asciz "a function can only be called: expected ( after its name"
err_call_rparen:        .asciz "expected ) after the arguments"
err_size_of:            .asciz "expected ) after the type"
err_wrong_args:         .asciz "wrong number of arguments"
err_too_many_calls:     .asciz "too many calls in this program (4096 at most)"
err_div_zero:           .asciz "division by zero"
err_mismatched:         .asciz "mismatched types: "
msg_and:                .asciz " and "
err_cant_compare:       .asciz "this comparison doesn't work on "
err_need_integer:       .asciz "expected an integer, found "
err_convert:            .asciz "can't convert "
msg_to:                 .asciz " to "
err_not_pointer:        .asciz "* needs a pointer, found "
err_address:            .asciz "& needs a variable's name"

.section .bss
.balign 8
bo_left:        .space 24       # a binary operation's sides: type,
bo_right:       .space 24       # constant?, value (see finish_binop)
calls:          .space MAX_CALLS * 16   # (position of the jal, function)
calls_count:    .dword 0
