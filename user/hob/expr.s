# =============================================================================
# expr.s - compiling expressions: parsing them, and emitting their code
# =============================================================================
#
# compile_expr reads an expression, like  (1 + 2) * 3 - 10 / 4 , and emits
# the instructions that compute it. When they run, the result is in a0.
#
# PARSING: one function per precedence level, from the loosest to the
# tightest. Each one first calls the next (tighter) level for its operands:
#
#   compile_expr     a || b
#   compile_and      a && b
#   compile_cmp      a == b   a != b   a < b   a <= b   a > b   a >= b
#   compile_add      a + b    a - b    a | b   a ^ b
#   compile_mul      a * b    a / b    a % b   a << b   a >> b   a & b
#   compile_unary    -a   !a   ~a
#   compile_primary  42   'x'   true   false   ( expression )
#
# So in  1 + 2 * 3 , compile_add asks compile_mul for its left operand: 1
# (compile_mul sees no * after it). Then it sees +, and asks compile_mul
# for the right operand. compile_mul reads 2, sees *, reads 3: it returns
# with 2 * 3 done. The multiplication was done first, inside the addition.
# That's "recursive descent": the precedence table becomes the call chain.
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
# The stack works whatever the expression's depth. The code isn't the
# fastest (memory traffic for every operator), but it's always right, and
# simple. Better register use can come later.
#
# For now, every value is an i64. Types (u8, bool...) come in step 13.
# =============================================================================

.include "tokens.inc"
.include "emit.inc"

.equ STACK_LIMIT, 0x7fffc000 + 2048 # The stack's bottom (see the kernel),
                                    # with some margin.

.section .text
.global compile_expr, expect

# -----------------------------------------------------------------------------
# compile_expr: a || b || ...
#
# || stops early: if the left side is true, the right side isn't computed
# at all. So the code branches over it:
#
#   <left>                       a0 = left
#   sltu a0, zero, a0            a0 = (a0 != 0): 0 or 1
#   bne  a0, zero, end           true: done, the result is 1
#   <right>
#   sltu a0, zero, a0
# end:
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
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    call    check_stack
    jalr    s2                  # The left side.
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    bne     t0, s0, 2f
    call    lex_next
    call    emit_to_bool
    la      t0, code_pos        # The branch, to be patched...
    ld      s3, 0(t0)
    mv      a0, s1
    li      a1, A0
    li      a2, ZERO
    li      a3, 0
    call    emit_b
    jalr    s2                  # The right side.
    call    emit_to_bool
    la      t0, code_pos        # ...to here.
    ld      a1, 0(t0)
    mv      a0, s3
    call    patch_b
    j       1b
2:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# emit_to_bool: emit "sltu a0, zero, a0": a0 becomes 1 if it wasn't 0.
# (0 < a0, compared unsigned, is true for anything but 0.)
emit_to_bool:
    li      a0, SLTU
    li      a1, A0
    li      a2, ZERO
    li      a3, A0
    j       emit_r

# -----------------------------------------------------------------------------
# compile_cmp: a == b, a < b...
#
# RISC-V has one comparison instruction that produces a value: slt ("set if
# less than"): slt a0, t0, a0 makes a0 = 1 if t0 < a0, else 0. The others
# are built from it:
#
#   a <  b    slt  a0, t0, a0
#   a >  b    slt  a0, a0, t0              (b < a)
#   a >= b    slt  a0, t0, a0; xori a0, a0, 1   (not a < b)
#   a <= b    slt  a0, a0, t0; xori a0, a0, 1   (not b < a)
#   a == b    sub  a0, t0, a0; sltiu a0, a0, 1  (a - b < 1 unsigned: is 0)
#   a != b    sub  a0, t0, a0; sltu a0, zero, a0
#
# Comparisons don't chain: a < b < c is an error, not (a < b) < c.
# -----------------------------------------------------------------------------
compile_cmp:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    call    compile_add
    la      t0, tok_kind
    ld      s0, 0(t0)
    addi    s0, s0, -T_EQ       # s0 = 0 (==) .. 5 (>=), if it's one
    li      t0, T_GE - T_EQ + 1
    bgeu    s0, t0, 9f          # Not a comparison: done.
    call    lex_next
    call    emit_push
    call    compile_add
    call    emit_pop
    slli    t0, s0, 3           # Jump to the case for this operator.
    la      t1, cmp_cases
    add     t1, t1, t0
    ld      t0, 0(t1)
    jr      t0

.Lcmp_eq:
    call    emit_sub_t0_a0
    li      a0, SLTIU
    li      a1, A0
    li      a2, A0
    li      a3, 1
    call    emit_i
    j       8f
.Lcmp_ne:
    call    emit_sub_t0_a0
    call    emit_to_bool
    j       8f
.Lcmp_lt:
    li      a2, T0              # slt a0, t0, a0
    li      a3, A0
    j       1f
.Lcmp_gt:
    li      a2, A0              # slt a0, a0, t0
    li      a3, T0
1:  li      a0, SLT
    li      a1, A0
    call    emit_r
    j       8f
.Lcmp_ge:
    li      a2, T0
    li      a3, A0
    j       2f
.Lcmp_le:
    li      a2, A0
    li      a3, T0
2:  li      a0, SLT
    li      a1, A0
    call    emit_r
    li      a0, XORI            # Then the opposite: xori a0, a0, 1.
    li      a1, A0
    li      a2, A0
    li      a3, 1
    call    emit_i

8:  la      t0, tok_kind        # Another comparison right after?
    ld      t0, 0(t0)
    addi    t0, t0, -T_EQ
    li      t1, T_GE - T_EQ + 1
    bgeu    t0, t1, 9f
    la      a0, err_chained
    call    tok_error
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    addi    sp, sp, 32
    ret

# emit_sub_t0_a0: emit "sub a0, t0, a0"
emit_sub_t0_a0:
    li      a0, SUB
    li      a1, A0
    li      a2, T0
    li      a3, A0
    j       emit_r

# -----------------------------------------------------------------------------
# compile_add, compile_mul: the two arithmetic levels. They work the same
# way, so they share binary_chain, each with its table of operators and
# instructions.
# -----------------------------------------------------------------------------
compile_add:
    la      a0, add_ops
    la      a1, compile_mul
    j       binary_chain

compile_mul:
    la      a0, mul_ops
    la      a1, compile_unary

# binary_chain: a0 = the table of operators, a1 = the next level's function
#
# Left to right: a - b - c is (a - b) - c. Each time round the loop, the
# result so far (in a0) is the left side of the next operator.
binary_chain:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0              # s0 = table
    mv      s1, a1              # s1 = next level
    jalr    s1                  # The first operand.
.Lchain:
    la      t0, tok_kind        # Is the next token one of our operators?
    ld      t0, 0(t0)
    mv      t1, s0
1:  ld      t2, 0(t1)
    beqz    t2, 9f              # End of the table: no, done.
    beq     t2, t0, 2f
    addi    t1, t1, 16
    j       1b
2:  ld      s2, 8(t1)           # s2 = its instruction
    la      t0, tok_line        # s3 = its line, for a division panic
    ld      s3, 0(t0)
    call    lex_next
    call    emit_push
    jalr    s1                  # The next operand.
    call    emit_pop
    li      t0, DIV
    beq     s2, t0, 3f
    li      t0, REM
    bne     s2, t0, 4f
3:  mv      a0, s3
    call    emit_zero_check
4:  mv      a0, s2              # OP a0, t0, a0
    li      a1, A0
    li      a2, T0
    li      a3, A0
    call    emit_r
    j       .Lchain
9:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# emit_zero_check: a0 = a line number. Emit the check before a division:
#
#       bne  a0, zero, ok         the divisor isn't 0: go on
#       li   a0, <line>
#       jal  ra, rt_div_zero      "panic: division by zero, line N"
#   ok:
#
# The processor itself doesn't stop on a division by zero: it returns -1
# (for div) or the dividend (for rem). The language promises a clear stop
# instead, so the compiler adds the check.
# -----------------------------------------------------------------------------
emit_zero_check:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s1, a0
    la      t0, code_pos
    ld      s0, 0(t0)           # s0 = the branch's position
    li      a0, BNE
    li      a1, A0
    li      a2, ZERO
    li      a3, 0
    call    emit_b
    li      a0, A0
    mv      a1, s1
    call    emit_li
    la      t0, rt_div_zero_offset  # The runtime is at the start of the
    ld      t0, 0(t0)               # code, so its offset in the runtime
    la      t1, code_pos            # is also its position in the code.
    ld      t1, 0(t1)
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
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# compile_unary: -a, !a, ~a, or a primary
#
#   -a    sub   a0, zero, a0      (0 - a)
#   !a    sltiu a0, a0, 1         (1 if a is 0, else 0)
#   ~a    xori  a0, a0, -1        (every bit flipped)
# -----------------------------------------------------------------------------
compile_unary:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    call    check_stack
    la      t0, tok_kind
    ld      s0, 0(t0)
    li      t0, T_MINUS
    beq     s0, t0, 1f
    li      t0, T_BANG
    beq     s0, t0, 1f
    li      t0, T_TILDE
    beq     s0, t0, 1f
    call    compile_primary
    j       9f
1:  call    lex_next
    call    compile_unary       # -(-x): the operand can be unary too.
    li      t0, T_MINUS
    bne     s0, t0, 2f
    li      a0, SUB
    li      a1, A0
    li      a2, ZERO
    li      a3, A0
    call    emit_r
    j       9f
2:  li      t0, T_BANG
    bne     s0, t0, 3f
    li      a0, SLTIU
    li      a3, 1
    j       4f
3:  li      a0, XORI
    li      a3, -1
4:  li      a1, A0
    li      a2, A0
    call    emit_i
9:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# compile_primary: a number, a character, true, false, or ( expression )
# -----------------------------------------------------------------------------
compile_primary:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NUMBER
    beq     t0, t1, 1f
    li      t1, T_CHAR
    beq     t0, t1, 1f
    li      t1, T_TRUE
    li      a1, 1
    beq     t0, t1, 2f
    li      t1, T_FALSE
    li      a1, 0
    beq     t0, t1, 2f
    li      t1, T_LPAREN
    beq     t0, t1, 3f
    la      a0, err_expected_expr
    call    tok_error

1:  la      t0, tok_value       # A number or character: its value.
    ld      a1, 0(t0)
2:  li      a0, A0
    call    emit_li
    call    lex_next
    j       9f

3:  call    lex_next            # ( expression )
    call    compile_expr
    li      a0, T_RPAREN
    la      a1, err_expected_rparen
    call    expect

9:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# emit_push: emit "addi sp, sp, -8; sd a0, 0(sp)"
# emit_pop:  emit "ld t0, 0(sp); addi sp, sp, 8"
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
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      a0, LD
    li      a1, T0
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
    li      t0, STACK_LIMIT
    bltu    sp, t0, 1f
    ret
1:  la      a0, err_too_deep
    j       tok_error

.section .rodata
.balign 8
# Operator tables: token kind, instruction. 0 ends the table.
add_ops:
    .dword  T_PLUS, ADD
    .dword  T_MINUS, SUB
    .dword  T_PIPE, OR
    .dword  T_CARET, XOR
    .dword  0, 0
mul_ops:
    .dword  T_STAR, MUL
    .dword  T_SLASH, DIV
    .dword  T_PERCENT, REM
    .dword  T_SHL, SLL
    .dword  T_SHR, SRA          # (Signed: i64. Unsigned types will use srl.)
    .dword  T_AMP, AND
    .dword  0, 0

# The comparison cases, in token order (T_EQ to T_GE): a "jump table", like
# the kernel's table of system calls.
cmp_cases:
    .dword  .Lcmp_eq, .Lcmp_ne, .Lcmp_lt, .Lcmp_le, .Lcmp_gt, .Lcmp_ge

err_expected_expr:      .asciz "expected an expression: a number, a character, true, false or ( ... )"
err_expected_rparen:    .asciz "expected ) to close the ("
err_chained:            .asciz "comparisons don't chain: write a < b && b < c"
err_too_deep:           .asciz "this expression is nested too deeply"
