# =============================================================================
# stmt.s - the second pass: compiling functions and statements
# =============================================================================
#
# The first pass (decl.s) has recorded every declaration. This pass reads
# the file again from the start, and compiles each function's body:
#
#   compile_program     every fn; constants and globals are skipped (done)
#   compile_function    one function: its frame, its parameters, its body
#   compile_block       { statements }: a scope for variables
#   compile_statement   one statement:
#
#     { ... }                       a block
#     if c { } else if c { } else { }
#     while c { }
#     for i: i64 in a..b { }
#     break;  continue;  return;  return x;  return x, y;
#     x: i64 = 5;    x: i64;        a declaration (no value: 0)
#     q: i64, r: i64 = f();         several, from a function's results
#     x = e;  x += e;  ...          an assignment
#     q, r = f();                   several
#     _ = f();                      a call whose results are dropped
#     f(x);                         a call to a function that returns nothing
#     a[i] = e;  *p = e;  *p += e;  assigning a place in memory
#     (*p)[i] = e;
#
# Conditions jump over code when they're false. A branch (beq/bne) only
# reaches 4 KiB away, and a function's body can be longer than that, so
# the compiler always uses a branch over a jal, which reaches 1 MiB:
#
#   <condition>              a0 = 0 or 1
#   bne  a0, zero, +8        true: go on, skipping the jump
#   jal  zero, <after>       false: jump over the code (patched later)
#   <the code>
# after:
# =============================================================================

.include "tokens.inc"
.include "emit.inc"
.include "symbols.inc"
.include "types.inc"

.equ MAX_JUMPS, 256             # pending break/continue jumps
.equ JUMP_BREAK, 0
.equ JUMP_CONTINUE, 1

.section .text
.global compile_program

# -----------------------------------------------------------------------------
# compile_program: compile every function of every file (the main file and
# the ones it imports)
# -----------------------------------------------------------------------------
compile_program:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      s0, 0               # s0 = the file
1:  la      t0, files_count
    ld      t0, 0(t0)
    bgeu    s0, t0, 9f
    mv      a0, s0
    call    lex_select
    call    lex_next
2:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 8f
    li      t1, T_FN
    bne     t0, t1, 4f
    call    compile_function
    j       2b
4:  li      t1, T_STRUCT
    bne     t0, t1, 3f
    call    skip_struct         # A structure: the first pass did it.
    j       2b
3:  call    lex_next            # An import, a constant or a global: the
    la      t0, tok_kind        # first pass did it all. Skip to after its ;.
    ld      t0, 0(t0)
    li      t1, T_SEMICOLON
    bne     t0, t1, 3b
    call    lex_next
    j       2b
8:  addi    s0, s0, 1
    j       1b
9:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# compile_function: fn name(a: i64, b: i64) -> i64 { ... }
#
# Every function starts with the PROLOGUE, which builds its stack frame:
#
#   addi sp, sp, -16
#   sd   ra, 8(sp)            save the return address (calls overwrite ra)
#   sd   s0, 0(sp)            save the caller's frame pointer
#   addi s0, sp, 0            s0 = this frame
#   addi sp, sp, -SIZE        room for the locals (SIZE: patched at the end,
#   addi zero, zero, 0        once every local is known)
#   sd   a0, -8(s0)           the parameters, stored as the first locals
#   sd   a1, -16(s0)
#
# The frame gets two instructions: an addi reaches 2 KiB at most. A bigger
# frame (a local array of 1000 i64s...) needs
#
#   lui  t0, SIZE >> 12       t0 = SIZE (a multiple of 4096)
#   sub  sp, sp, t0
#
# and a small one leaves the second as a "nop", an instruction that does
# nothing: addi zero, zero, 0 (writing to zero changes nothing).
#
# Each return runs the EPILOGUE, which undoes it:
#
#   addi sp, s0, 0            drop the locals (and anything pushed)
#   ld   ra, 8(sp)
#   ld   s0, 0(sp)            the caller's frame pointer, back
#   addi sp, sp, 16
#   jalr zero, 0(ra)          return
# -----------------------------------------------------------------------------
compile_function:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    call    lex_next            # (fn)
    la      t0, tok_start       # Its entry, from the first pass.
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    call    find_global
    mv      s0, a0              # s0 = the entry
    la      t0, code_pos        # The function starts here.
    ld      t0, 0(t0)
    sd      t0, G_VALUE(s0)
    la      t1, cur_func
    sd      s0, 0(t1)
    call    lex_next            # (name)
    call    lex_next            # (()
    call    locals_reset

    li      s1, 0               # The parameters become the first locals.
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_RPAREN
    beq     t0, t1, 2f
    call    declare_param       # (name: type)
    slli    t0, s1, 3
    la      t1, param_entries
    add     t1, t1, t0
    sd      a0, 0(t1)
    addi    s1, s1, 1
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 1b
    call    lex_next
    j       1b
2:  call    lex_next            # ())
    addi    a0, s0, G_RTYPES    # (The first pass has read them already.)
    call    skip_results

    li      a0, ADDI            # The prologue.
    li      a1, SP
    li      a2, SP
    li      a3, -16
    call    emit_i
    li      a0, SD
    li      a1, RA
    li      a2, SP
    li      a3, 8
    call    emit_s
    li      a0, SD
    li      a1, S0
    li      a2, SP
    li      a3, 0
    call    emit_s
    li      a0, ADDI
    li      a1, S0
    li      a2, SP
    li      a3, 0
    call    emit_i
    la      t0, code_pos
    ld      s2, 0(t0)           # s2 = the position of the frame's two
    call    emit_nop            # instructions
    call    emit_nop
    li      s1, 0               # Store each parameter: its registers, in
    li      s3, 0               # order (s3 = the next one: a slice takes 2).
3:  ld      t0, G_PARAMS(s0)
    bge     s1, t0, 4f
    slli    t0, s1, 3
    la      t1, param_entries
    add     t1, t1, t0
    ld      a1, 0(t1)
    li      a0, SYM_LOCAL
    addi    a2, s3, A0
    call    emit_store_var      # (-> a0 = its type)
    call    type_words
    add     s3, s3, a0
    addi    s1, s1, 1
    j       3b

4:  li      a0, T_LBRACE        # The body.
    la      a1, err_lbrace
    call    expect
    call    compile_statements
    la      t0, tok_line        # (The line of the closing }.)
    ld      s1, 0(t0)
    li      a0, T_RBRACE
    la      a1, err_rbrace
    call    expect

    ld      t0, G_RESULTS(s0)   # The end of the body.
    beqz    t0, 5f
    li      a0, A0              # A function that returns values mustn't
    mv      a1, s1              # get here: it's a panic, "the function
    call    emit_li             # ended without a return".
    la      t0, rt_no_return_offset
    ld      a2, 0(t0)
    la      t0, code_pos
    ld      t0, 0(t0)
    sub     a2, a2, t0
    li      a0, JAL
    li      a1, RA
    call    emit_j
    j       6f
5:  call    emit_epilogue       # One that returns nothing just returns.

6:  la      t0, code_pos        # Now the frame's size is known: write its
    ld      s1, 0(t0)           # instructions, going back to their place
    sd      s2, 0(t0)           # for a moment (s1 = where the code is).
    la      t0, frame_max
    ld      s3, 0(t0)
    li      t0, 2048 - 15
    bgeu    s3, t0, 7f
    li      a0, ADDI            # Small: addi sp, sp, -SIZE, rounded up to
    li      a1, SP              # 16 (sp must stay a multiple of 16).
    li      a2, SP
    addi    a3, s3, 15
    andi    a3, a3, -16
    neg     a3, a3
    call    emit_i
    j       8f
7:  li      t0, 4095            # Big: rounded up to 4096.
    add     a2, s3, t0
    srli    a2, a2, 12
    li      a0, LUI
    li      a1, T0
    call    emit_u
    li      a0, SUB
    li      a1, SP
    li      a2, SP
    li      a3, T0
    call    emit_r
8:  la      t0, code_pos
    sd      s1, 0(t0)
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# emit_nop: addi zero, zero, 0
emit_nop:
    li      a0, ADDI
    li      a1, ZERO
    li      a2, ZERO
    li      a3, 0
    j       emit_i

# emit_epilogue: the code of a return (see compile_function)
emit_epilogue:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      a0, ADDI
    li      a1, SP
    li      a2, S0
    li      a3, 0
    call    emit_i
    li      a0, LD
    li      a1, RA
    li      a2, SP
    li      a3, 8
    call    emit_i
    li      a0, LD
    li      a1, S0
    li      a2, SP
    li      a3, 0
    call    emit_i
    li      a0, ADDI
    li      a1, SP
    li      a2, SP
    li      a3, 16
    call    emit_i
    li      a0, JALR
    li      a1, ZERO
    li      a2, RA
    li      a3, 0
    call    emit_i
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# compile_block: { statements }
#
# Its variables exist only inside it: at the }, scope_leave forgets them.
# -----------------------------------------------------------------------------
compile_block:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    li      a0, T_LBRACE
    la      a1, err_lbrace
    call    expect
    call    scope_enter
    mv      s0, a0
    mv      s1, a1
    call    compile_statements
    li      a0, T_RBRACE
    la      a1, err_rbrace
    call    expect
    mv      a0, s0
    mv      a1, s1
    call    scope_leave
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# compile_statements: statements until a } (not skipped)
compile_statements:
    addi    sp, sp, -16
    sd      ra, 8(sp)
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_RBRACE
    beq     t0, t1, 2f
    beqz    t0, .Lfile_ends
    call    compile_statement
    j       1b
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
.Lfile_ends:
    la      a0, err_rbrace
    call    tok_error

# -----------------------------------------------------------------------------
# compile_statement: one statement (see the list at the top)
# -----------------------------------------------------------------------------
compile_statement:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    check_stack         # (Blocks in blocks in blocks...)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    beq     t0, t1, .Lst_name
    li      t1, T_IF
    beq     t0, t1, .Lst_if
    li      t1, T_WHILE
    beq     t0, t1, .Lst_while
    li      t1, T_FOR
    beq     t0, t1, .Lst_for
    li      t1, T_RETURN
    beq     t0, t1, .Lst_return
    li      t1, T_BREAK
    beq     t0, t1, .Lst_break
    li      t1, T_CONTINUE
    beq     t0, t1, .Lst_continue
    li      t1, T_LBRACE
    beq     t0, t1, .Lst_block
    li      t1, T_STAR
    beq     t0, t1, .Lst_deref
    li      t1, T_LPAREN        # ( ... )[i] = e;
    beq     t0, t1, .Lst_deref
    la      a0, err_statement
    call    tok_error
.Lst_name:
    call    compile_name_statement
    j       9f
.Lst_if:
    call    compile_if
    j       9f
.Lst_while:
    call    compile_while
    j       9f
.Lst_for:
    call    compile_for
    j       9f
.Lst_return:
    call    compile_return
    j       9f
.Lst_break:
    li      a0, JUMP_BREAK
    call    compile_break
    j       9f
.Lst_continue:
    li      a0, JUMP_CONTINUE
    call    compile_break
    j       9f
.Lst_deref:
    call    compile_assign
    j       9f
.Lst_block:
    call    compile_block
9:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# compile_if: if c { ... } else if c { ... } else { ... }
#
#   <c>
#   bne a0, zero, +8; jal zero, else    (emit_jump_if_false)
#   <the first block>
#   jal zero, end                       (only if there's an else)
# else:
#   <the else part: a block, or another if>
# end:
# -----------------------------------------------------------------------------
compile_if:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    call    lex_next            # (if)
    li      a0, TY_BOOL         # The condition: a bool.
    call    compile_expr_to
    call    emit_jump_if_false
    mv      s0, a0              # s0 = the jump to the else part
    call    compile_block
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_ELSE
    beq     t0, t1, 1f
    mv      a0, s0              # No else: false jumps to here.
    call    patch_to_here
    j       9f
1:  call    emit_jump           # The end of the first block jumps over the
    mv      s1, a0              # else part.
    mv      a0, s0
    call    patch_to_here
    call    lex_next            # (else)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_IF
    bne     t0, t1, 2f
    call    compile_if          # else if: an if inside the else.
    j       3f
2:  call    compile_block
3:  mv      a0, s1
    call    patch_to_here
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# compile_while: while c { ... }
#
# start:
#   <c>
#   bne a0, zero, +8; jal zero, end
#   <the block>                 continue: jal zero, start
#   jal zero, start             break:    jal zero, end
# end:
# -----------------------------------------------------------------------------
compile_while:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    call    lex_next            # (while)
    la      t0, code_pos
    ld      s0, 0(t0)           # s0 = start
    li      a0, TY_BOOL
    call    compile_expr_to
    call    emit_jump_if_false
    mv      s1, a0              # s1 = the exit jump
    call    loop_enter
    mv      s2, a0              # s2 = what loop_leave needs
    call    compile_block
    call    emit_jump           # Back to the start.
    mv      a1, s0
    call    patch_j
    mv      a0, s1
    call    patch_to_here
    mv      a0, s2
    mv      a1, s0              # continue: to the start
    la      t0, code_pos        # break: to here
    ld      a2, 0(t0)
    call    loop_leave
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# compile_for: for i: i64 in a..b { ... }
#
# i is a new variable, and the end b gets a hidden one, so it's computed
# only once:
#
#   <a>; sd a0, i
#   <b>; sd a0, end
# top:
#   ld a0, end; mv t0, a0; ld a0, i
#   slt a0, a0, t0                  i < end ?
#   bne a0, zero, +8; jal zero, exit
#   <the block>                     continue: jal zero, next
# next:
#   ld a0, i; addi a0, a0, 1; sd a0, i
#   jal zero, top                   break: jal zero, exit
# exit:
# -----------------------------------------------------------------------------
compile_for:
    addi    sp, sp, -80
    sd      ra, 72(sp)
    sd      s0, 64(sp)
    sd      s1, 56(sp)
    sd      s2, 48(sp)
    sd      s3, 40(sp)
    sd      s4, 32(sp)
    sd      s5, 24(sp)
    sd      s6, 16(sp)
    call    lex_next            # (for)
    call    scope_enter         # i and the end exist only in the loop.
    mv      s5, a0
    mv      s6, a1
    la      t0, decl_count      # i: a new name...
    sd      zero, 0(t0)
    call    check_new_name
    bnez    a0, .Lno_underscore
    la      t0, tok_start
    ld      s0, 0(t0)
    la      t0, tok_len
    ld      s1, 0(t0)
    call    lex_next
    li      a0, T_COLON
    la      a1, err_for
    call    expect
    call    parse_type
    sd      a0, 8(sp)           # 8(sp) = its type: an integer type
    call    is_int
    beqz    a0, .Lfor_type
    li      a0, T_IN
    la      a1, err_for
    call    expect
    ld      a0, 8(sp)
    call    compile_expr_to     # a
    mv      a0, s0              # ...that exists after a: its slot in s0.
    mv      a1, s1
    ld      a2, 8(sp)
    call    local_add
    mv      s0, a0
    li      a0, SYM_LOCAL
    mv      a1, s0
    li      a2, A0
    call    emit_store_var
    li      a0, T_DOTDOT
    la      a1, err_for_range
    call    expect
    ld      a0, 8(sp)
    call    compile_expr_to     # b
    li      a0, 8               # The hidden end variable: offset in s1.
    call    slot_alloc
    mv      s1, a0
    ld      a1, 8(sp)
    li      a2, MODE_STORE
    li      a3, A0
    call    frame_access

    la      t0, code_pos        # top:
    ld      s2, 0(t0)
    mv      a0, s1              # (end in t0)
    ld      a1, 8(sp)
    li      a2, MODE_LOAD
    call    frame_access
    li      a0, ADDI
    li      a1, T0
    li      a2, A0
    li      a3, 0
    call    emit_i
    li      a0, SYM_LOCAL
    mv      a1, s0
    call    emit_load_var
    ld      a0, 8(sp)           # (slt, or sltu for an unsigned type)
    call    is_signed
    li      t0, SLTU
    beqz    a0, 1f
    li      t0, SLT
1:  mv      a0, t0
    li      a1, A0
    li      a2, A0
    li      a3, T0
    call    emit_r
    call    emit_jump_if_false
    mv      s3, a0              # s3 = the exit jump
    call    loop_enter
    mv      s4, a0
    call    compile_block

    la      t0, code_pos        # next: i += 1
    ld      s1, 0(t0)           # (s1 isn't needed any more: now "next")
    li      a0, SYM_LOCAL
    mv      a1, s0
    call    emit_load_var
    li      a0, ADDI
    li      a1, A0
    li      a2, A0
    li      a3, 1
    call    emit_i
    li      a0, SYM_LOCAL
    mv      a1, s0
    li      a2, A0
    call    emit_store_var
    call    emit_jump           # Back to the top.
    mv      a1, s2
    call    patch_j
    mv      a0, s3
    call    patch_to_here
    mv      a0, s4
    mv      a1, s1              # continue: to next
    la      t0, code_pos        # break: to here
    ld      a2, 0(t0)
    call    loop_leave
    mv      a0, s5
    mv      a1, s6
    call    scope_leave
    ld      ra, 72(sp)
    ld      s0, 64(sp)
    ld      s1, 56(sp)
    ld      s2, 48(sp)
    ld      s3, 40(sp)
    ld      s4, 32(sp)
    ld      s5, 24(sp)
    ld      s6, 16(sp)
    addi    sp, sp, 80
    ret
.Lfor_type:
    la      a0, err_for_type
    call    tok_error

# -----------------------------------------------------------------------------
# break and continue
#
# When the compiler meets a break, the loop's end isn't known yet: the jal
# is written with offset 0, and remembered in a list of pending jumps. When
# the loop ends, loop_leave patches the loop's jumps: breaks to the end,
# continues to where the next turn starts.
#
# Loops inside loops: each loop only patches the jumps added since it
# started (loop_enter remembers where that was). An inner loop's jumps are
# patched before the outer loop's end.
# -----------------------------------------------------------------------------
# compile_break: a0 = JUMP_BREAK or JUMP_CONTINUE
compile_break:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    la      t0, loop_depth
    ld      t0, 0(t0)
    beqz    t0, .Lnot_in_loop
    la      t0, jumps_count
    ld      t1, 0(t0)
    li      t2, MAX_JUMPS
    bgeu    t1, t2, .Ltoo_many_jumps
    addi    t2, t1, 1
    sd      t2, 0(t0)
    slli    t1, t1, 4
    la      t0, jumps
    add     t0, t0, t1
    la      t1, code_pos
    ld      t1, 0(t1)
    sd      t1, 0(t0)           # (position, kind)
    sd      s0, 8(t0)
    call    emit_jump
    call    lex_next            # (break)
    li      a0, T_SEMICOLON
    la      a1, err_semicolon
    call    expect
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Lnot_in_loop:
    la      a0, err_not_in_loop
    call    tok_error
.Ltoo_many_jumps:
    la      a0, err_too_many_jumps
    call    tok_error

# loop_enter: -> a0 = what loop_leave needs (the pending jumps so far)
loop_enter:
    la      t0, loop_depth
    ld      t1, 0(t0)
    addi    t1, t1, 1
    sd      t1, 0(t0)
    la      t0, jumps_count
    ld      a0, 0(t0)
    ret

# loop_leave: a0 = what loop_enter returned, a1 = where continue goes,
# a2 = where break goes
loop_leave:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0              # s0 = the index of the jump to patch
    mv      s1, a1
    mv      s2, a2
    sd      a0, 0(sp)           # (Where this loop's jumps start.)
    la      t0, loop_depth
    ld      t1, 0(t0)
    addi    t1, t1, -1
    sd      t1, 0(t0)
1:  la      t0, jumps_count
    ld      t0, 0(t0)
    bge     s0, t0, 3f
    slli    t1, s0, 4
    la      t0, jumps
    add     s3, t0, t1
    ld      a0, 0(s3)
    mv      a1, s2              # A break...
    ld      t0, 8(s3)
    beqz    t0, 2f
    mv      a1, s1              # ...or a continue.
2:  call    patch_j
    addi    s0, s0, 1
    j       1b
3:  ld      t0, 0(sp)           # Done: forget them.
    la      t1, jumps_count
    sd      t0, 0(t1)
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# compile_return: return;  return x;  return x, y;
#
# One value goes in a0 (a slice: a0 and a1). Several are pushed one by one,
# then loaded into a0, a1... (like a call's arguments). Then the epilogue.
# -----------------------------------------------------------------------------
compile_return:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    call    lex_next            # (return)
    la      t0, cur_func
    ld      t0, 0(t0)
    ld      s0, G_RESULTS(t0)   # s0 = how many values it must give
    li      s1, 0               # s1 = how many so far
    li      s2, 0               # s2 = the registers they take
    beqz    s0, 5f
1:  la      t0, cur_func        # Each of its result's type.
    ld      t0, 0(t0)
    slli    t1, s1, 3
    add     t0, t0, t1
    ld      s3, G_RTYPES(t0)
    mv      a0, s3
    call    compile_expr_to
    addi    s1, s1, 1
    li      t0, 1
    beq     s0, t0, 5f          # Just one: it's in a0 (and a1).
    mv      a0, s3
    call    emit_push_value
    mv      a0, s3
    call    type_words
    add     s2, s2, a0
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 2f
    bge     s1, s0, .Ltoo_many_values
    call    lex_next
    j       1b
2:  bne     s1, s0, .Ltoo_few_values
    li      s1, 0               # ld a<i>, (words-1-i)*8(sp)
3:  bge     s1, s2, 5f
    li      a0, LD
    addi    a1, s1, A0
    li      a2, SP
    sub     a3, s2, s1
    addi    a3, a3, -1
    slli    a3, a3, 3
    call    emit_i
    addi    s1, s1, 1
    j       3b
5:  la      t0, tok_kind        # A ; now. (The epilogue sets sp back from
    ld      t0, 0(t0)           # s0: nothing to pop.)
    li      t1, T_SEMICOLON
    bne     t0, t1, .Lreturn_end
    call    lex_next
    call    emit_epilogue
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret
.Lreturn_end:
    la      a0, err_return_none
    beqz    s0, 6f
    la      a0, err_semicolon
    li      t1, T_COMMA
    bne     t0, t1, 6f
.Ltoo_many_values:
    la      a0, err_too_many_values
    j       6f
.Ltoo_few_values:
    la      a0, err_too_few_values
6:  call    tok_error

# -----------------------------------------------------------------------------
# compile_name_statement: a statement starting with a name. The token after
# it says which kind (lex_peek looks at it without moving):
#
#   x: ...      a declaration
#   x, ...      several assignments from a call: q, r = f();
#   x(...       a call
#   x = ...     an assignment, or x += ... and the others
# -----------------------------------------------------------------------------
compile_name_statement:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    lex_peek            # -> a0 = the next token's kind
    li      t0, T_COLON
    beq     a0, t0, 1f
    li      t0, T_COMMA
    beq     a0, t0, 2f
    li      t0, T_LPAREN
    beq     a0, t0, 3f
    call    compile_assign
    j       9f
1:  call    compile_declaration
    j       9f
2:  call    compile_multi_assign
    j       9f
3:  call    compile_call_statement
9:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# compile_declaration:
#   x: i64 = e;          a new variable, with a value
#   x: i64;              with 0 (a slice: empty; an array, a structure: zeros)
#   q: i64, r: i64 = f();    several, from a function's results
#   _: i64, r: i64 = f();    _ throws a value away
#
# The variable exists only after its declaration: in  x: i64 = x + 1;  the
# x on the right is an error, not a read of something undefined.
# -----------------------------------------------------------------------------
compile_declaration:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    li      s0, 0               # s0 = how many names
1:  li      t0, 8
    bge     s0, t0, .Ltoo_many_names
    la      t0, decl_count      # (The names before this one.)
    sd      s0, 0(t0)
    call    check_new_name      # -> a0 = 1 if it's _
    slli    t0, s0, 4           # Remember it: (name, length), or (0, 0)
    la      t1, decl_names      # for _.
    add     t1, t1, t0
    la      t0, tok_start
    ld      t2, 0(t0)
    la      t0, tok_len
    ld      t3, 0(t0)
    beqz    a0, 2f
    li      t2, 0
    li      t3, 0
2:  sd      t2, 0(t1)
    sd      t3, 8(t1)
    addi    s0, s0, 1
    call    lex_next            # (name)
    li      a0, T_COLON
    la      a1, err_colon
    call    expect
    call    parse_type
    slli    t0, s0, 3           # Its type, in decl_types.
    la      t1, decl_types
    add     t1, t1, t0
    sd      a0, -8(t1)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 3f
    call    lex_next
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    beq     t0, t1, 1b
    la      a0, err_name
    call    tok_error

3:  li      t0, 1
    bne     s0, t0, 6f
    la      t0, decl_types      # One variable. An array, a structure?
    ld      a0, 0(t0)
    call    is_aggregate
    bnez    a0, .Ldecl_array
    li      t1, T_ASSIGN        # = e, or nothing.
    la      t0, tok_kind
    ld      t0, 0(t0)
    bne     t0, t1, 4f
    call    lex_next
    la      t0, decl_types      # (Of the variable's type.)
    ld      a0, 0(t0)
    call    compile_expr_to
    j       5f
4:  li      a0, A0              # No value: 0...
    li      a1, 0
    call    emit_li
    la      t0, decl_types      # ...and for a slice, a length of 0 too.
    ld      a0, 0(t0)
    call    is_slice
    beqz    a0, 5f
    li      a0, A1
    li      a1, 0
    call    emit_li
5:  li      s1, 1
    j       7f

6:  li      a0, T_ASSIGN        # Several: = f(...), giving that many.
    la      a1, err_multi_value
    call    expect
    mv      a0, s0
    la      a1, decl_types
    call    compile_results_call
    mv      s1, s0

7:  li      s2, 0               # Now the variables exist: store a0, a1...
    li      s3, 0               # in them. (s3 = the next register: a slice
8:  bge     s2, s1, 9f          # takes two.)
    slli    t0, s2, 4
    la      t1, decl_names
    add     t1, t1, t0
    ld      a0, 0(t1)
    ld      a1, 8(t1)
    beqz    a0, 10f             # (_: nothing to store.)
    slli    t0, s2, 3
    la      t1, decl_types
    add     t1, t1, t0
    ld      a2, 0(t1)
    call    local_add
    mv      a1, a0
    li      a0, SYM_LOCAL
    addi    a2, s3, A0
    call    emit_store_var
10: slli    t0, s2, 3
    la      t1, decl_types
    add     t1, t1, t0
    ld      a0, 0(t1)
    call    type_words
    add     s3, s3, a0
    addi    s2, s2, 1
    j       8b
9:  li      a0, T_SEMICOLON
    la      a1, err_semicolon
    call    expect
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

.Ldecl_array:                   # x: [N]T;  p: Point;  zeroed. No = here.
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_ASSIGN
    beq     t0, t1, .Larray_value
    la      t0, decl_names
    ld      a0, 0(t0)
    ld      a1, 8(t0)
    beqz    a0, 9b
    la      t0, decl_types
    ld      a2, 0(t0)
    call    local_add
    call    emit_zero_local
    j       9b
.Ltoo_many_names:
    la      a0, err_too_many_names
    call    tok_error
.Larray_value:
    la      a0, err_array_value
    call    tok_error

# -----------------------------------------------------------------------------
# emit_zero_local: a0 = a local's entry. Emit the code that fills it with
# zeros (an array, a structure):
#
#   addi a0, s0, offset             its address
#   sd zero, 0(a0); sd zero, 8(a0)...      64 bytes at most: one by one
#
# or, bigger, a loop:
#
#   li t1, size / 8
# loop:
#   sd zero, 0(a0)
#   addi a0, a0, 8
#   addi t1, t1, -1
#   bne t1, zero, loop
# -----------------------------------------------------------------------------
emit_zero_local:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s1, a0              # s1 = the entry
    ld      a0, L_TYPE(s1)
    call    type_size
    addi    s0, a0, 7           # s0 = the size, rounded up to 8 (its slot)
    andi    s0, s0, -8
    li      a0, SYM_LOCAL       # a0 = its address
    mv      a1, s1
    li      a2, MODE_ADDRESS
    call    var_access
    li      t0, 64
    bgtu    s0, t0, 3f
    li      s1, 0               # Small: one sd per 8 bytes.
1:  bgeu    s1, s0, 9f
    li      a0, SD
    li      a1, ZERO
    li      a2, A0
    mv      a3, s1
    call    emit_s
    addi    s1, s1, 8
    j       1b
3:  li      a0, T1              # Big: a loop.
    srli    a1, s0, 3
    call    emit_li
    la      t0, code_pos
    ld      s1, 0(t0)           # s1 = loop
    li      a0, SD
    li      a1, ZERO
    li      a2, A0
    li      a3, 0
    call    emit_s
    li      a0, ADDI
    li      a1, A0
    li      a2, A0
    li      a3, 8
    call    emit_i
    li      a0, ADDI
    li      a1, T1
    li      a2, T1
    li      a3, -1
    call    emit_i
    la      t0, code_pos
    ld      t0, 0(t0)
    li      a0, BNE
    li      a1, T1
    li      a2, ZERO
    sub     a3, s1, t0
    call    emit_b
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# frame_access: a0 = an offset in the frame, a1 = a type, a2 = a mode, a3
# = a register: like var_access, for a slot that has no name (the end of a
# for loop).
frame_access:
    la      t0, tmp_local
    sd      a0, L_OFFSET(t0)
    sd      a1, L_TYPE(t0)
    li      a0, SYM_LOCAL
    mv      a1, t0
    j       var_access

# check_new_name: the current token must be a name that isn't used yet
# (nor earlier in the same declaration).
#   returns a0 = 1 if it's _, else 0
check_new_name:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    bne     t0, t1, .Lnot_a_name
    call    is_underscore
    bnez    a0, 9f
    la      t0, tok_start
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    call    name_taken
    bnez    a0, .Lname_used
    la      s0, decl_names      # Nor one of the same declaration's earlier
    la      t0, decl_count      # names.
    ld      s1, 0(t0)
1:  beqz    s1, 8f
    ld      a0, 0(s0)
    ld      a1, 8(s0)
    la      t0, tok_start
    ld      a2, 0(t0)
    la      t0, tok_len
    ld      a3, 0(t0)
    call    same_name
    bnez    a0, .Lname_used
    addi    s0, s0, 16
    addi    s1, s1, -1
    j       1b
8:  li      a0, 0
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret
.Lnot_a_name:
    la      a0, err_name
    call    tok_error
.Lname_used:
    la      a0, err_used
    call    tok_error

# is_underscore: -> a0 = 1 if the current token is the name _
is_underscore:
    li      a0, 0
    la      t0, tok_len
    ld      t0, 0(t0)
    li      t1, 1
    bne     t0, t1, 1f
    la      t0, tok_start
    ld      t0, 0(t0)
    lbu     t0, 0(t0)
    li      t1, '_'
    bne     t0, t1, 1f
    li      a0, 1
1:  ret

# declare_param: a parameter, name: type. The name must be new; it
# becomes a local.
#   returns a0 = its entry
declare_param:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      t0, decl_count      # (No other names to compare with.)
    sd      zero, 0(t0)
    call    check_new_name
    bnez    a0, .Lno_underscore
    la      t0, tok_start
    ld      s0, 0(t0)
    la      t0, tok_len
    ld      s1, 0(t0)
    call    lex_next            # (name)
    call    lex_next            # (:)  (the first pass checked it)
    call    parse_type
    mv      a2, a0
    mv      a0, s0
    mv      a1, s1
    call    local_add
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret
.Lno_underscore:
    la      a0, err_underscore
    call    tok_error

# -----------------------------------------------------------------------------
# compile_results_call: a0 = how many results the call must give, a1 = the
# types they must have (8 at most; 0 for "any").
# The current token must be the name of a function giving exactly that
# many: f(...). The code leaves them in a0, a1...
# -----------------------------------------------------------------------------
compile_results_call:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0
    mv      s2, a1
    call    find_function       # -> a0 = the entry (or an error)
    mv      s1, a0
    la      t0, cur_results
    sd      a0, 0(t0)
    ld      t0, G_RESULTS(s1)
    bne     t0, s0, .Lresults_count
    li      s3, 0               # Each result's type, as expected?
1:  bge     s3, s0, 2f
    slli    t0, s3, 3
    add     t1, s2, t0
    ld      a1, 0(t1)           # (expected)
    add     t1, s1, t0
    ld      a3, G_RTYPES(t1)    # (given)
    addi    s3, s3, 1
    beqz    a1, 1b
    beq     a1, a3, 1b
    la      a0, err_results_type
    la      a2, msg_found
    la      t0, tok_line
    ld      a4, 0(t0)
    la      t0, tok_col
    ld      a5, 0(t0)
    call    type_error
2:  call    lex_next            # (name)
    mv      a0, s1
    call    compile_call
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret
.Lresults_count:
    la      a0, err_results_count
    call    tok_error

# find_function: the current token must be a function's name
#   returns a0 = its entry
find_function:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    bne     t0, t1, .Lnot_function
    la      t0, tok_start
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    call    find_name
    li      t0, SYM_FUNC
    beq     a1, t0, 1f
    li      t0, SYM_BUILTIN
    bne     a1, t0, .Lnot_function
1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
.Lnot_function:
    la      a0, err_not_function
    call    tok_error

# -----------------------------------------------------------------------------
# compile_call_statement: f(x);  - f must return nothing. Dropping results
# must be said: _ = f(x);
# -----------------------------------------------------------------------------
compile_call_statement:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    call    find_function
    mv      s0, a0
    ld      t0, G_RESULTS(s0)
    bnez    t0, .Ldropped
    call    lex_next
    mv      a0, s0
    call    compile_call
    li      a0, T_SEMICOLON
    la      a1, err_semicolon
    call    expect
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Ldropped:
    la      a0, err_dropped
    call    tok_error

# -----------------------------------------------------------------------------
# compile_assign: x = e;  a[i] = e;  *p = e;  x += e; (and the other op=)
# _ = e;
#
# The left side is a place (see "PLACES" in expr.s):
#
#   a variable        <e>; store a0 into it
#   x += e            load x; push; <e>; pop t0; add a0, t0, a0; store
#   another place     <its address>         a0 = the address
#   (a[i], *p)        push                  keep it
#                     <e>                   a0 = the value (for +=: ld
#                                           t0, 0(sp); load; then like x)
#                     pop t1                t1 = the address
#                     sd a0, 0(t1)          (or sb, sh, sw: by the type)
# -----------------------------------------------------------------------------
compile_assign:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    call    is_underscore
    bnez    a0, .Ldiscard
    la      t0, tok_line        # 8(sp), 0(sp) = where the place starts
    ld      t0, 0(t0)
    sd      t0, 8(sp)
    la      t0, tok_col
    ld      t0, 0(t0)
    sd      t0, 0(sp)
    la      t0, tok_kind        # A name: a variable (not a constant, not
    ld      t0, 0(t0)           # a function: say so).
    li      t1, T_NAME
    bne     t0, t1, 1f
    call    find_variable
1:  call    compile_unary_any   # The place.
    mv      s0, a0              # s0 = its type
    mv      s1, a3              # s1 = its kind
    mv      s2, a4              # s2, s4 = a variable's kind, entry
    mv      s4, a5
    li      t0, K_VALUE
    beq     s1, t0, .Lnot_place
    li      t0, K_CONST_ADDR
    beq     s1, t0, .Lconst_place
    la      t0, tok_kind
    ld      s3, 0(t0)           # s3 = the operator
    li      t0, T_ASSIGN
    beq     s3, t0, 3f
    addi    t0, s3, -T_PLUS_ASSIGN
    li      t1, T_SHR_ASSIGN - T_PLUS_ASSIGN + 1
    bgeu    t0, t1, .Lexpected_assign
    mv      a0, s0              # op=: not on a slice or an array.
    call    type_words
    li      t0, 1
    bne     a0, t0, .Lop_assign_type
    mv      a0, s0
    call    is_aggregate
    bnez    a0, .Lop_assign_type
    li      t0, K_VAR           # x op= e: x's value...
    bne     s1, t0, 2f
    mv      a0, s2
    mv      a1, s4
    call    emit_load_var
    j       21f
2:  call    emit_push           # (another place: keep its address)
    li      a0, LD
    li      a1, T0
    li      a2, SP
    li      a3, 0
    call    emit_i
    mv      a0, s0
    li      a1, A0
    li      a2, T0
    call    emit_load_at
21: mv      a1, s0              # ...op e.
    la      t0, tok_line
    ld      a2, 0(t0)
    la      t0, tok_col
    ld      a3, 0(t0)
    call    compile_op_assign
    j       4f
3:  mv      a0, s0              # place = e. Not a whole array.
    call    is_aggregate
    bnez    a0, .Larray_assign
    call    lex_next            # (=)
    li      t0, K_VAR
    beq     s1, t0, 31f
    call    emit_push           # (keep the address)
31: mv      a0, s0
    call    compile_expr_to
4:  li      t0, K_VAR           # Store.
    bne     s1, t0, 5f
    mv      a0, s2
    mv      a1, s4
    li      a2, A0
    call    emit_store_var
    j       9f
5:  li      a0, T1              # The address, back.
    call    emit_pop_to
    mv      a0, s0
    li      a1, A0
    li      a2, T1
    call    emit_store_at
    j       9f

.Ldiscard:                      # _ = e;  or  _ = f(...); with any results
    call    lex_next
    li      a0, T_ASSIGN
    la      a1, err_discard
    call    expect
    la      t0, tok_kind        # A call to a function that doesn't give
    ld      t0, 0(t0)           # exactly one value: compile the call
    li      t1, T_NAME          # alone.
    bne     t0, t1, 6f
    call    lex_peek
    li      t0, T_LPAREN
    bne     a0, t0, 6f
    call    find_function
    mv      s0, a0
    ld      t0, G_RESULTS(s0)
    li      t1, 1
    beq     t0, t1, 6f
    beqz    t0, .Lnothing_to_drop
    call    lex_next
    mv      a0, s0
    call    compile_call
    j       9f
6:  call    compile_expr        # Anything else: compute it, drop it.

9:  li      a0, T_SEMICOLON
    la      a1, err_semicolon
    call    expect
    ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    addi    sp, sp, 64
    ret
.Lexpected_assign:
    la      a0, err_expected_assign
    call    tok_error
.Lnothing_to_drop:
    la      a0, err_nothing_to_drop
    call    tok_error
.Larray_assign:
    la      a0, err_array_assign
    call    tok_error
.Lnot_place:
    la      a0, err_not_place
    j       1f
.Lconst_place:
    la      a0, err_const_place
1:  ld      a1, 8(sp)
    ld      a2, 0(sp)
    call    report_error
.Lop_assign_type:
    la      a0, err_op_assign_type
    mv      a1, s0
    li      a2, 0
    li      a3, 0
    ld      a4, 8(sp)
    ld      a5, 0(sp)
    call    type_error

# var_type: a0 = SYM_LOCAL or SYM_GLOBAL, a1 = the entry -> a0 = its type
var_type:
    li      t0, SYM_LOCAL
    bne     a0, t0, 1f
    ld      a0, L_TYPE(a1)
    ret
1:  ld      a0, G_TYPE(a1)
    ret

# find_variable: the current token must be a variable's name
#   returns a0 = its entry, a1 = SYM_LOCAL or SYM_GLOBAL
find_variable:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      t0, tok_start
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    call    find_name
    li      t0, SYM_LOCAL
    beq     a1, t0, 1f
    li      t0, SYM_GLOBAL
    beq     a1, t0, 1f
    la      a0, err_unknown
    beqz    a1, 2f
    la      a0, err_constant
    li      t0, SYM_CONST
    beq     a1, t0, 2f
    la      a0, err_type_name
    li      t0, SYM_STRUCT
    beq     a1, t0, 2f
    la      a0, err_function
2:  call    tok_error
1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# compile_multi_assign: q, r = f();   (_ for a value to throw away)
# -----------------------------------------------------------------------------
compile_multi_assign:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    li      s0, 0               # s0 = how many
1:  li      t0, 8
    bge     s0, t0, .Ltoo_many_names
    slli    s1, s0, 4           # (entry, kind) in decl_names, or (0, 0)
    la      t0, decl_names
    add     s1, s1, t0
    sd      zero, 0(s1)
    sd      zero, 8(s1)
    call    is_underscore
    bnez    a0, 2f
    call    find_variable
    sd      a0, 0(s1)
    sd      a1, 8(s1)
2:  addi    s0, s0, 1
    call    lex_next            # (name)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 3f
    call    lex_next
    j       1b
3:  li      s1, 0               # Their types: decl_types (0 for _).
5:  bge     s1, s0, 7f
    slli    t0, s1, 4
    la      t1, decl_names
    add     t1, t1, t0
    ld      a1, 0(t1)
    ld      a0, 8(t1)
    li      t2, 0
    beqz    a1, 6f
    call    var_type
    mv      t2, a0
6:  slli    t0, s1, 3
    la      t1, decl_types
    add     t1, t1, t0
    sd      t2, 0(t1)
    addi    s1, s1, 1
    j       5b
7:  li      a0, T_ASSIGN
    la      a1, err_multi_value
    call    expect
    mv      a0, s0
    la      a1, decl_types
    call    compile_results_call
    li      s1, 0               # Store a0, a1... in them (s2 = the next
    li      s2, 0               # register: a slice takes two).
4:  bge     s1, s0, 6f
    slli    t0, s1, 4
    la      t1, decl_names
    add     t1, t1, t0
    ld      a1, 0(t1)
    ld      a0, 8(t1)
    beqz    a1, 5f
    addi    a2, s2, A0
    call    emit_store_var
5:  slli    t0, s1, 3           # (Its words: from the function's result.)
    la      t1, cur_results
    ld      t1, 0(t1)
    add     t1, t1, t0
    ld      a0, G_RTYPES(t1)
    call    type_words
    add     s2, s2, a0
    addi    s1, s1, 1
    j       4b
6:  li      a0, T_SEMICOLON
    la      a1, err_semicolon
    call    expect
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# Jumps
#   emit_jump_if_false: bne a0, zero, +8; jal zero, 0  -> a0 = the jal's
#                       position, to patch
#   emit_jump:          jal zero, 0                    -> a0 = its position
#   patch_to_here:      a0 = a jal's position: make it jump here
# -----------------------------------------------------------------------------
emit_jump_if_false:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      a0, BNE
    li      a1, A0
    li      a2, ZERO
    li      a3, 8
    call    emit_b
    ld      ra, 8(sp)
    addi    sp, sp, 16
emit_jump:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    la      t0, code_pos
    ld      s0, 0(t0)
    li      a0, JAL
    li      a1, ZERO
    li      a2, 0
    call    emit_j
    mv      a0, s0
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

patch_to_here:
    la      t0, code_pos
    ld      a1, 0(t0)
    j       patch_j

.section .rodata
.balign 8
err_statement:          .asciz "expected a statement"
err_lbrace:             .asciz "expected {"
err_rbrace:             .asciz "expected } (or the file ends inside a block)"
err_semicolon:          .asciz "expected ;"
err_colon:              .asciz "expected : and a type after the name"
err_name:               .asciz "expected a name"
err_for:                .asciz "expected: for i: i64 in a..b { ... }"
err_for_range:          .asciz "expected .. : for i: i64 in a..b { ... }"
err_not_in_loop:        .asciz "break and continue only work inside a loop"
err_too_many_jumps:     .asciz "too many break and continue in this loop"
err_return_none:        .asciz "this function returns nothing: expected ; after return"
err_too_many_values:    .asciz "too many values for this function's results"
err_too_few_values:     .asciz "not enough values for this function's results"
err_too_many_names:     .asciz "8 names at most (a function gives 8 results at most)"
err_used:               .asciz "this name is already used (Hob doesn't let a name hide another)"
err_underscore:         .asciz "_ can't be a parameter's or a loop's name"
err_multi_value:        .asciz "several variables get their values from a call: a, b = f(...);"
err_results_count:      .asciz "this function doesn't give that many results"
err_results_type:       .asciz "this function's results have other types: expected "
msg_found:              .asciz ", found "
err_for_type:           .asciz "a for loop's variable must have an integer type"
err_expected_assign:    .asciz "expected = or an op= (+=, -=...)"
err_array_value:        .asciz "an array or a structure starts with zeros: set its elements or fields one by one"
err_array_assign:       .asciz "an array or a structure can't be assigned whole: copy its elements or fields"
err_type_name:          .asciz "this is a structure's name, a type: it can't be assigned"
err_not_place:          .asciz "this can't be assigned: only a variable, a[i] or *p"
err_const_place:        .asciz "this is in a []const: it can't be changed"
err_op_assign_type:     .asciz "op= works on integers and pointers, found "
err_not_function:       .asciz "expected a function's name"
err_dropped:            .asciz "this call's results would be dropped: say so with _ = f(...);"
err_discard:            .asciz "expected = after _"
err_nothing_to_drop:    .asciz "this function returns nothing: just call it, without _ ="
err_unknown:            .asciz "unknown name"
err_constant:           .asciz "this is a constant: it can't be changed"
err_function:           .asciz "this is a function: it can't be assigned (a call is f(...);)"

.section .bss
.balign 8
cur_func:       .dword 0        # the function being compiled (its entry)
loop_depth:     .dword 0
jumps:          .space MAX_JUMPS * 16   # (position of the jal, kind)
jumps_count:    .dword 0
decl_names:     .space 8 * 16   # the names of one declaration
decl_types:     .space 8 * 8    # and their types
decl_count:     .dword 0
param_entries:  .space 8 * 8    # the function's parameters
tmp_local:      .space L_SIZE   # a slot with no name (frame_access)
cur_results:    .dword 0        # the function of compile_results_call
