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
#                    a name: a variable, a constant, or a call f(a, b)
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
# For now, every value is an i64 (a bool is 0 or 1). Checking types comes
# in step 13.
# =============================================================================

.include "tokens.inc"
.include "emit.inc"
.include "symbols.inc"

.equ MAX_CALLS, 4096            # calls to patch at the end

.equ STACK_LIMIT, 0x7fffc000 + 2048 # The stack's bottom (see the kernel),
                                    # with some margin.

.section .text
.global compile_expr, expect, check_stack, emit_push, emit_pop
.global emit_zero_check, compile_call, emit_load_var, emit_store_var
.global resolve_calls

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
# compile_primary: a number, a character, true, false, ( expression ), or
# a name
# -----------------------------------------------------------------------------
compile_primary:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    beq     t0, t1, 4f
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
    j       9f

4:  call    compile_name

9:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# compile_name: a name in an expression
#
#   a local variable     ld   a0, offset(s0)
#   a global variable    auipc t1, ...; ld a0, ...(t1)   (see emit_load_var)
#   a constant           li   a0, value: it's just a number
#   a function           a call, which must give exactly one value
# -----------------------------------------------------------------------------
compile_name:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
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
    call    emit_load_var
    call    lex_next
    j       9f
2:  li      a0, A0              # A constant.
    ld      a1, G_VALUE(s0)
    call    emit_li
    call    lex_next
    j       9f
3:  ld      t0, G_RESULTS(s0)   # A call, in an expression: it must give one
    li      t1, 1               # value.
    beq     t0, t1, 4f
    la      a0, err_no_value
    bnez    t0, 5f
    call    tok_error
5:  la      a0, err_values
    call    tok_error
4:  call    lex_next
    mv      a0, s0
    call    compile_call
9:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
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
    call    compile_expr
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
# emit_load_var:  a0 = SYM_LOCAL or SYM_GLOBAL, a1 = the entry -> a0 = value
# emit_store_var: a0 = SYM_LOCAL or SYM_GLOBAL, a1 = the entry,
#                 a2 = the register to store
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
# -----------------------------------------------------------------------------
emit_load_var:
    li      a2, A0
    li      t2, LD
    j       1f
emit_store_var:
    li      t2, SD
1:  addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, t2              # s0 = LD or SD
    mv      s1, a2              # s1 = the register
    li      t0, SYM_LOCAL
    bne     a0, t0, 2f
    ld      a3, L_OFFSET(a1)    # A local: base s0.
    li      a2, S0
    j       3f
2:  ld      t0, G_VALUE(a1)     # A global: base t1, after an auipc.
    la      t1, code_pos
    ld      t1, 0(t1)
    sub     s2, t0, t1          # s2 = the distance
    li      t0, 0x800
    add     a2, s2, t0
    srai    a2, a2, 12          # hi
    slli    t0, a2, 12
    sub     s2, s2, t0          # s2 = lo
    li      a0, AUIPC
    li      a1, T1
    call    emit_u
    mv      a3, s2
    li      a2, T1
3:  mv      a0, s0
    mv      a1, s1
    li      t0, LD
    bne     s0, t0, 4f
    call    emit_i              # ld reg, imm(base)
    j       5f
4:  call    emit_s              # sd reg, imm(base)
5:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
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

err_expected_expr:      .asciz "expected an expression: a number, a character, true, false, a name or ( ... )"
err_expected_rparen:    .asciz "expected ) to close the ("
err_chained:            .asciz "comparisons don't chain: write a < b && b < c"
err_too_deep:           .asciz "this is nested too deeply"
err_unknown:            .asciz "unknown name"
err_no_value:           .asciz "this function returns nothing: it can't be used as a value"
err_values:             .asciz "this function returns several values: assign them (a, b = f(...);)"
err_call_lparen:        .asciz "a function can only be called: expected ( after its name"
err_call_rparen:        .asciz "expected ) after the arguments"
err_wrong_args:         .asciz "wrong number of arguments"
err_too_many_calls:     .asciz "too many calls in this program (4096 at most)"

.section .bss
.balign 8
calls:          .space MAX_CALLS * 16   # (position of the jal, function)
calls_count:    .dword 0
