# =============================================================================
# decl.s - the first pass: reading the declarations
# =============================================================================
#
# Before compiling any code, the compiler reads every file and records the
# top-level declarations, in three rounds:
#
#   decl_first: imports, constants, and the structures' names
#     import "std";                      read std.hob too (once)
#     const NAME: type = value;          its value
#     struct Name { ... }                Name is a type now
#
#   decl_layout: the structures' fields: their offsets, the sizes
#     struct Name { x: i64, y: i64 }
#
#   decl_pass: functions and globals
#     fn name(params) -> results { ... } its parameters and results; the body
#                                        is skipped
#     name: type = value;                a global with a value: in the data
#     name: type;                        a global without: in the bss
#
# Why constants first? So that an array's length can be a constant declared
# anywhere: buf: [BUF_SIZE]u8; works even if BUF_SIZE comes further down.
# (A constant's value is a plain number: it never needs anything else.)
#
# Then the second pass (stmt.s) compiles the bodies, and a call to a
# function defined further down, or in another file, is no problem: its
# entry is already in the table.
# =============================================================================

.include "tokens.inc"
.include "symbols.inc"
.include "types.inc"

.equ MAX_REGS, 8                # arguments in a0-a7, results too
.equ IMPORT_MAX, 27             # a name, then ".hob": 31 characters at most

.section .text
.global decl_first, decl_layout, decl_pass, parse_const_value, skip_results
.global skip_struct

# -----------------------------------------------------------------------------
# decl_first: the imports, constants and structures' names of every file. An import adds a
# file at the end of the table: the loop reaches it too.
# -----------------------------------------------------------------------------
decl_first:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      s0, 0               # s0 = the file's number
1:  la      t0, files_count
    ld      t0, 0(t0)
    bgeu    s0, t0, 9f
    mv      a0, s0
    call    lex_select
    call    lex_next
2:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 8f              # The end of this file.
    li      t1, T_IMPORT
    beq     t0, t1, 3f
    li      t1, T_CONST
    beq     t0, t1, 4f
    li      t1, T_FN
    beq     t0, t1, 5f
    li      t1, T_NAME
    beq     t0, t1, 6f
    li      t1, T_STRUCT
    beq     t0, t1, 7f
    la      a0, err_top_level
    call    tok_error
7:  call    decl_struct_name
    j       2b
3:  call    decl_import
    j       2b
4:  call    decl_const
    j       2b
5:  call    skip_function       # (For the next round.)
    j       2b
6:  call    skip_to_semicolon
    j       2b
8:  addi    s0, s0, 1
    j       1b
9:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# decl_pass: the functions and globals of every file.
# -----------------------------------------------------------------------------
decl_pass:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    la      t0, rt_size         # The globals' data starts after the
    ld      t0, 0(t0)           # runtime, at a multiple of 8 (ld and sd
    addi    t0, t0, 7           # want their 8 bytes aligned).
    andi    t0, t0, -8
    la      t1, data_start
    sd      t0, 0(t1)
    li      s0, 0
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
    beq     t0, t1, 3f
    li      t1, T_NAME
    beq     t0, t1, 4f
    li      t1, T_STRUCT
    beq     t0, t1, 5f
    call    skip_to_semicolon   # import, const: done in the first round.
    j       2b
5:  call    skip_struct         # Done in decl_layout.
    j       2b
3:  call    decl_function
    j       2b
4:  call    decl_global
    j       2b
8:  addi    s0, s0, 1
    j       1b

9:  la      a0, name_main       # A program needs main.
    li      a1, 4
    call    find_global
    beqz    a0, .Lno_main
    ld      t0, G_KIND(a0)
    li      t1, SYM_FUNC
    bne     t0, t1, .Lno_main
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Lno_main:
    li      a0, 0               # (Reported at the end of the main file,
    call    lex_select          # where it could go.)
1:  call    lex_next
    la      t0, tok_kind
    ld      t0, 0(t0)
    bnez    t0, 1b
    la      a0, err_no_main
    call    tok_error

# -----------------------------------------------------------------------------
# decl_struct_name: struct Name { ... }  Name becomes a type. Its fields are
# read later (decl_layout): they can use structures declared further down.
# -----------------------------------------------------------------------------
decl_struct_name:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    call    lex_next            # (struct)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    bne     t0, t1, .Lstruct_name
    li      a0, SYM_STRUCT
    la      t0, tok_start
    ld      a1, 0(t0)
    la      t0, tok_len
    ld      a2, 0(t0)
    call    sym_add_global
    mv      s0, a0
    li      a0, TK_STRUCT       # Its type: "the structure of this entry".
    mv      a1, s0
    li      a2, 0
    call    make_type
    sd      a0, G_TYPE(s0)
    call    lex_next            # (name)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_LBRACE
    bne     t0, t1, .Lstruct_lbrace
    call    skip_block
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Lstruct_name:
    la      a0, err_struct_name
    call    tok_error
.Lstruct_lbrace:
    la      a0, err_struct_lbrace
    call    tok_error

# skip_struct: struct Name { ... }: skip it all
skip_struct:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    lex_next            # (struct)
    call    lex_next            # (name)
    call    skip_block
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# decl_layout: lay out every structure: where each field goes, and the
# structure's size.
#
#   struct Packet {             offset
#       kind: u8,               0
#       length: u32,            4    (a u32 goes at a multiple of 4: 3
#       data: [8]u8,            8     bytes are left empty, "padding")
#   }                           size 16
#
# A structure that CONTAINS another one (not a pointer to it) needs the
# other's size first. So this goes round all the files again and again: each
# time, every structure whose fields' sizes are all known is laid out. One
# that contains a structure not laid out yet waits for the next round. When
# a round lays out nothing new, those left are waiting for each other:
# A contains B, B contains A, an infinitely big structure. The last round
# reports it.
# -----------------------------------------------------------------------------
decl_layout:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    li      s2, 0               # s2 = 1: the last round, report what waits
1:  li      s1, 0               # s1 = bit 0: laid out one; bit 1: one waits
    li      s0, 0               # s0 = the file
2:  la      t0, files_count
    ld      t0, 0(t0)
    bgeu    s0, t0, 7f
    mv      a0, s0
    call    lex_select
    call    lex_next
3:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 6f
    li      t1, T_STRUCT
    beq     t0, t1, 4f
    li      t1, T_FN
    beq     t0, t1, 5f
    call    skip_to_semicolon   # import, const, a global
    j       3b
4:  mv      a0, s2
    call    layout_struct       # -> 0: done before, 1: now, 2: waits
    or      s1, s1, a0
    j       3b
5:  call    skip_function
    j       3b
6:  addi    s0, s0, 1
    j       2b
7:  andi    t0, s1, 2           # None waits: done.
    beqz    t0, 9f
    andi    t0, s1, 1           # Some were laid out: another round.
    bnez    t0, 1b
    li      s2, 1               # Nothing moves: the last round reports.
    j       1b
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

# layout_struct: struct Name { field: T, ... } (the current token is
# struct). a0 = 1 to report a field whose size isn't known yet.
#   returns a0 = 0 if it was laid out before, 1 if it is now, 2 if it waits
layout_struct:
    addi    sp, sp, -80
    sd      ra, 72(sp)
    sd      s0, 64(sp)
    sd      s1, 56(sp)
    sd      s2, 48(sp)
    sd      s3, 40(sp)
    sd      s4, 32(sp)
    sd      s5, 24(sp)
    sd      s6, 16(sp)
    mv      s6, a0              # s6 = report?
    call    lex_next            # (struct)
    la      t0, tok_start
    ld      a0, 0(t0)
    la      t0, tok_len
    ld      a1, 0(t0)
    call    find_global
    mv      s0, a0              # s0 = its entry
    call    lex_next            # (name)
    ld      t0, S_DONE(s0)
    beqz    t0, 1f
    call    skip_block          # Done in an earlier round.
    li      a0, 0
    j       .Llayout_end
1:  call    lex_next            # ({)
    la      t0, fields_count
    ld      s1, 0(t0)           # s1 = its first field
    li      s2, 0               # s2 = the offset so far
    li      s3, 1               # s3 = the largest alignment so far
2:  la      t0, tok_kind        # A field: name: type
    ld      t0, 0(t0)
    li      t1, T_RBRACE
    beq     t0, t1, 5f
    li      t1, T_NAME
    bne     t0, t1, .Lfield_name
    la      t0, tok_start
    ld      a1, 0(t0)
    la      t0, tok_len
    ld      a2, 0(t0)
    sd      a1, 8(sp)           # 8(sp), 0(sp) = its name
    sd      a2, 0(sp)
    la      t0, fields_count    # Not twice in the same structure: look
    ld      t0, 0(t0)           # among the fields so far.
    sub     t0, t0, s1
    sd      t0, S_FIELDS(s0)
    sd      s1, S_FIRST(s0)
    mv      a0, s0
    call    find_field
    bnez    a0, .Lfield_twice
    call    lex_next            # (name)
    li      a0, T_COLON
    la      a1, err_colon
    call    expect
    la      t0, tok_line        # (s5 = where the type starts, for an
    ld      s5, 0(t0)           # error: the line << 20, then the column)
    la      t0, tok_col
    ld      t0, 0(t0)
    slli    s5, s5, 20
    or      s5, s5, t0
    call    parse_type
    mv      s4, a0              # s4 = its type
    call    type_ready
    beqz    a0, .Lwaits
    mv      a0, s4              # Its place: the offset rounded up to its
    call    type_align          # alignment.
    bleu    a0, s3, 3f
    mv      s3, a0
3:  addi    t0, a0, -1
    add     s2, s2, t0
    not     t0, t0
    and     s2, s2, t0
    ld      a0, 8(sp)
    ld      a1, 0(sp)
    mv      a2, s4
    mv      a3, s2
    call    field_add
    mv      a0, s4
    call    type_size
    add     s2, s2, a0
    li      t0, ARRAY_MAX
    bgtu    s2, t0, .Lstruct_too_big
    la      t0, tok_kind        # , or }
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 4f
    call    lex_next
    j       2b
4:  li      t1, T_RBRACE
    bne     t0, t1, .Lfield_end
5:  la      t0, fields_count    # The end. At least one field.
    ld      t0, 0(t0)
    sub     t0, t0, s1
    beqz    t0, .Lstruct_empty
    sd      t0, S_FIELDS(s0)
    sd      s1, S_FIRST(s0)
    addi    t0, s3, -1          # The size: rounded up to the alignment,
    add     s2, s2, t0          # so that in an array, every element's
    not     t0, t0              # fields are aligned too.
    and     s2, s2, t0
    sd      s2, S_SIZE(s0)
    sd      s3, S_ALIGN(s0)
    li      t0, 1
    sd      t0, S_DONE(s0)
    call    lex_next            # (})
    li      a0, 1
    j       .Llayout_end

.Lwaits:                        # A field's size isn't known yet: forget
    bnez    s6, .Lcontains      # this round's fields, skip to the }.
    la      t0, fields_count
    sd      s1, 0(t0)
    li      s1, 1               # (depth)
6:  la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_LBRACE
    bne     t0, t1, 7f
    addi    s1, s1, 1
7:  li      t1, T_RBRACE
    bne     t0, t1, 8f
    addi    s1, s1, -1
8:  call    lex_next
    bnez    s1, 6b
    li      a0, 2

.Llayout_end:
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
.Lfield_name:
    la      a0, err_field_name
    call    tok_error
.Lfield_twice:
    la      a0, err_field_twice
    call    tok_error
.Lfield_end:
    la      a0, err_field_end
    call    tok_error
.Lstruct_empty:
    la      a0, err_struct_empty
    call    tok_error
.Lstruct_too_big:
    la      a0, err_struct_too_big
    call    tok_error
.Lcontains:
    la      a0, err_contains
    srli    a1, s5, 20
    li      t0, 0xfffff
    and     a2, s5, t0
    call    report_error

# skip_to_semicolon: skip tokens up to and including the next ; (or to the
# end of the file). A global's value can hold { } but never a ;.
skip_to_semicolon:
    addi    sp, sp, -16
    sd      ra, 8(sp)
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 2f
    li      t1, T_SEMICOLON
    beq     t0, t1, 3f
    call    lex_next
    j       1b
3:  call    lex_next
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# skip_function: fn ... { ... }: skip to the {, then the body. (If the {
# never comes, the second round reports it.)
skip_function:
    addi    sp, sp, -16
    sd      ra, 8(sp)
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, 2f
    li      t1, T_LBRACE
    beq     t0, t1, 3f
    call    lex_next
    j       1b
3:  call    skip_block
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# decl_import: import "name";  read name.hob, unless it's read already.
# -----------------------------------------------------------------------------
decl_import:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    call    lex_next            # (import)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_STRING
    bne     t0, t1, .Limport_string
    la      t0, tok_value_len   # The file's name: the string, then ".hob".
    ld      s0, 0(t0)
    beqz    s0, .Limport_string
    li      t0, IMPORT_MAX
    bgtu    s0, t0, .Limport_long
    la      t0, tok_value
    ld      t0, 0(t0)
    la      t1, import_name
    li      t2, 0
1:  beq     t2, s0, 2f
    add     t3, t0, t2
    lbu     t3, 0(t3)
    add     t4, t1, t2
    sb      t3, 0(t4)
    addi    t2, t2, 1
    j       1b
2:  add     t1, t1, s0
    la      t0, hob_extension   # (5 bytes: ".hob" and a 0, for the error
    li      t2, 5               # message.)
21: lbu     t3, 0(t0)
    sb      t3, 0(t1)
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t2, t2, -1
    bnez    t2, 21b
    addi    s0, s0, 4
    la      a0, import_name
    mv      a1, s0
    call    lex_find_file
    bgez    a0, 3f              # Read already: nothing to do.
    la      a0, import_name
    mv      a1, s0
    call    lex_add_file
    li      t0, -3
    beq     a0, t0, .Ltoo_many_files
    li      t0, -2
    beq     a0, t0, .Limport_memory
    bltz    a0, .Limport_unreadable
3:  call    lex_next            # (the string)
    li      a0, T_SEMICOLON
    la      a1, err_semicolon
    call    expect
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Limport_string:
    la      a0, err_import
    call    tok_error
.Limport_long:
    la      a0, err_import_long
    call    tok_error
.Ltoo_many_files:
    la      a0, err_too_many_files
    call    tok_error
.Limport_memory:
    la      a0, err_memory
    call    tok_error
.Limport_unreadable:            # "can't read std.hob"
    la      a0, msg_cant_read
    li      a1, 0
    la      a2, import_name
    li      a3, 0
    la      t0, tok_line
    ld      a4, 0(t0)
    la      t0, tok_col
    ld      a5, 0(t0)
    call    type_error          # (It writes text and types: here, text.)

# -----------------------------------------------------------------------------
# decl_function: fn name(a: T, b: T) -> T { ... }
#                fn name() -> (T, T) { ... }
#                fn name() { ... }
#
# The arguments go in a0...a7, and a slice takes two of them (its pointer and
# its length): 8 registers' worth at most. The results come back the same
# way.
# -----------------------------------------------------------------------------
decl_function:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    call    lex_next            # (fn)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    bne     t0, t1, .Lfn_name
    li      a0, SYM_FUNC
    la      t0, tok_start
    ld      a1, 0(t0)
    la      t0, tok_len
    ld      a2, 0(t0)
    call    sym_add_global
    mv      s0, a0              # s0 = the entry
    li      t0, -1              # (Not compiled yet.)
    sd      t0, G_VALUE(s0)
    call    lex_next
    li      a0, T_LPAREN
    la      a1, err_lparen
    call    expect

    li      s1, 0               # s1 = number of parameters
    li      s2, 0               # s2 = registers they take
1:  la      t0, tok_kind        # name: type, name: type...
    ld      t0, 0(t0)
    li      t1, T_RPAREN
    beq     t0, t1, 2f
    la      t0, tok_line        # (param_pos: where it is, for an error)
    ld      t0, 0(t0)
    la      t1, tok_col
    ld      t1, 0(t1)
    la      t2, param_pos
    sd      t0, 0(t2)
    sd      t1, 8(t2)
    li      a0, T_NAME
    la      a1, err_param
    call    expect
    li      a0, T_COLON
    la      a1, err_param
    call    expect
    call    parse_type
    sd      a0, 8(sp)
    call    no_array_here
    ld      a0, 8(sp)
    call    type_words
    add     s2, s2, a0
    li      t0, MAX_REGS
    bgt     s2, t0, .Ltoo_many_params
    slli    t0, s1, 3           # Its type, in G_PTYPES.
    add     t0, t0, s0
    ld      t1, 8(sp)
    sd      t1, G_PTYPES(t0)
    addi    s1, s1, 1
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 2f
    call    lex_next
    j       1b
2:  sd      s1, G_PARAMS(s0)
    li      a0, T_RPAREN
    la      a1, err_rparen_params
    call    expect

    addi    a0, s0, G_RTYPES    # The results, and their types.
    call    skip_results        # -> a0 = how many
    sd      a0, G_RESULTS(s0)

    ld      a0, G_NAME(s0)      # main: fn main() -> i64, or
    ld      a1, G_LEN(s0)       # fn main(args: []u8) -> i64.
    la      a2, name_main
    li      a3, 4
    call    same_name
    beqz    a0, 3f
    ld      t0, G_RESULTS(s0)
    li      t1, 1
    bne     t0, t1, .Lbad_main
    ld      t0, G_RTYPES(s0)
    li      t1, TY_I64
    bne     t0, t1, .Lbad_main
    ld      t0, G_PARAMS(s0)
    beqz    t0, 3f
    li      t1, 1
    bne     t0, t1, .Lbad_main
    li      a0, TK_SLICE
    li      a1, TY_U8
    li      a2, 0
    call    make_type
    ld      t0, G_PTYPES(s0)
    bne     t0, a0, .Lbad_main

3:  call    skip_block
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret
.Lfn_name:
    la      a0, err_fn_name
    call    tok_error
.Ltoo_many_params:
    la      a0, err_too_many_params
    la      t0, param_pos
    ld      a1, 0(t0)
    ld      a2, 8(t0)
    call    report_error
.Lbad_main:
    la      a0, err_bad_main
    call    tok_error

# no_array_here: a0 = the type just read (for a parameter or a result). An
# array or a structure can't be passed or returned: it can be big, and
# copying it silently would be slow. A slice (a[..]) or a pointer (&s) can.
no_array_here:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    is_aggregate
    bnez    a0, 1f
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
1:  la      a0, err_array_param
    call    tok_error

# -----------------------------------------------------------------------------
# skip_results: after the parameters: nothing, -> T, or -> (T, T, ...)
#   a0 = where to write their types
#   returns a0 = the number of results
# -----------------------------------------------------------------------------
skip_results:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    mv      s1, a0              # s1 = where their types go
    li      s0, 0               # s0 = how many
    li      s2, 0               # s2 = registers they take
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_ARROW
    bne     t0, t1, 9f
    call    lex_next
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_LPAREN
    beq     t0, t1, 1f
    call    one_result          # One result.
    j       9f
1:  call    lex_next            # Several: (T, T, ...)
2:  call    one_result
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 3f
    call    lex_next
    j       2b
3:  li      a0, T_RPAREN
    la      a1, err_rparen_results
    call    expect
9:  mv      a0, s0
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

# one_result: read a result's type (in skip_results: s0, s1, s2)
one_result:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    parse_type
    sd      a0, 0(sp)
    call    no_array_here
    ld      a0, 0(sp)
    call    type_words
    add     s2, s2, a0
    li      t0, MAX_REGS
    bgt     s2, t0, .Ltoo_many_results
    slli    t0, s0, 3
    add     t0, t0, s1
    ld      t1, 0(sp)
    sd      t1, 0(t0)
    addi    s0, s0, 1
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret
.Ltoo_many_results:
    la      a0, err_too_many_results
    call    tok_error

# skip_block: the current token is {: skip to after the matching }.
# Counting braces is enough: strings and comments are already gone, they're
# tokens or nothing.
skip_block:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    li      a0, T_LBRACE
    la      a1, err_lbrace
    call    expect
    li      s0, 1               # s0 = depth
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    beqz    t0, .Lunclosed
    li      t1, T_LBRACE
    bne     t0, t1, 2f
    addi    s0, s0, 1
2:  li      t1, T_RBRACE
    bne     t0, t1, 3f
    addi    s0, s0, -1
3:  call    lex_next
    bnez    s0, 1b
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Lunclosed:
    la      a0, err_unclosed
    call    tok_error

# -----------------------------------------------------------------------------
# decl_const: const NAME: T = value;
# -----------------------------------------------------------------------------
decl_const:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    call    lex_next            # (const)
    li      a0, SYM_CONST
    call    add_named_global
    mv      s0, a0
    ld      a0, G_TYPE(s0)      # A number, a bool or a pointer: one value.
    call    type_kind
    beqz    a0, 1f
    li      t0, TK_POINTER
    bne     a0, t0, .Lconst_type
1:  li      a0, T_ASSIGN
    la      a1, err_const_value
    call    expect
    mv      a0, s0
    call    const_value_for     # (checked against its type)
    sd      a0, G_VALUE(s0)
    li      a0, T_SEMICOLON
    la      a1, err_global_const
    call    expect
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
.Lconst_type:
    la      a0, err_const_type
    call    tok_error

# -----------------------------------------------------------------------------
# decl_global: name: T;  or  name: T = value;
#
# With a value, it goes into the data, and its value is written there now:
#   counter: i64 = 1;
#   primes: [5]i64 = { 2, 3, 5, 7, 11 };    (missing elements are 0)
#   greeting: []const u8 = "hello";
#   words: [3][]const u8 = { "fn", "if", "else" };
#   name: [8]u8 = "hob";                     (bytes, then zeros)
# Without, it goes into the bss: zeros, and nothing in the file.
# -----------------------------------------------------------------------------
decl_global:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    li      a0, SYM_GLOBAL
    call    add_named_global
    mv      s0, a0
    ld      a0, G_TYPE(s0)
    call    type_size
    mv      s1, a0              # s1 = its size
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_ASSIGN
    bne     t0, t1, 1f
    call    lex_next            # With a value: the data.
    mv      a0, s1
    call    data_alloc
    mv      s1, a0              # (s1 = its offset in the data)
    la      t0, data_start
    ld      t0, 0(t0)
    add     t0, t0, s1
    sd      t0, G_VALUE(s0)
    ld      a0, G_TYPE(s0)
    mv      a1, s1
    call    parse_init
    la      a1, err_global_const
    j       2f
1:  mv      a0, s1              # Without: the bss.
    call    bss_alloc
    sd      a0, G_VALUE(s0)
    li      t0, 1
    sd      t0, G_BSS(s0)
    la      a1, err_global_end
2:  li      a0, T_SEMICOLON
    call    expect
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# parse_init: a global's value. a0 = its type, a1 = where it goes in the
# data. Written there now, in the bytes the program will have.
#   an array:  { value, value, ... }    each value of the element's type
#              "text"                   for an array of u8
#   a slice:   "text"                   (a []const u8)
#   the rest:  a constant: a number, a character, true, false, null
# -----------------------------------------------------------------------------
parse_init:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    sd      s5, 8(sp)
    mv      s0, a0              # s0 = type
    mv      s1, a1              # s1 = offset
    call    check_stack         # ({{{{...}}}}: each { is a call.)
    la      t0, tok_line        # s4, s5 = where the value starts
    ld      s4, 0(t0)
    la      t0, tok_col
    ld      s5, 0(t0)
    mv      a0, s0
    call    type_kind
    li      t0, TK_ARRAY
    beq     a0, t0, .Linit_array
    li      t0, TK_STRUCT
    beq     a0, t0, .Linit_struct
    li      t0, TK_SLICE
    beq     a0, t0, .Linit_slice
    li      t0, TK_CONST_SLICE
    beq     a0, t0, .Linit_slice

    call    parse_const_value   # A constant.
    sd      a1, 0(sp)
    mv      a2, s0
    mv      a3, s4
    mv      a4, s5
    call    check_implicit
    mv      a0, s0
    call    type_size
    mv      a2, a0
    mv      a0, s1
    ld      a1, 0(sp)
    call    data_write
    j       9f

.Linit_slice:                   # "text": a []const u8 (a []u8 can't take it)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_STRING
    bne     t0, t1, .Lexpected_string
    li      a0, TK_CONST_SLICE
    li      a1, TY_U8
    li      a2, 0
    call    make_type
    li      a1, 0
    mv      a2, s0
    mv      a3, s4
    mv      a4, s5
    call    check_implicit
    mv      a0, s1
    la      t0, tok_value
    ld      a1, 0(t0)
    la      t0, tok_value_len
    ld      a2, 0(t0)
    call    data_string
    call    lex_next
    j       9f

.Linit_struct:                  # { value, value, ... }: the fields, in order
    mv      a0, s0
    call    struct_entry
    ld      s2, S_FIELDS(a0)    # s2 = fields left
    ld      s3, S_FIRST(a0)     # s3 = the next field
    slli    s3, s3, FD_SHIFT
    la      t0, fields
    add     s3, s3, t0
    li      a0, T_LBRACE
    la      a1, err_expected_braces_struct
    call    expect
1:  la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_RBRACE
    beq     t0, t1, 5f
    beqz    s2, .Ltoo_many_fields
    ld      a0, FD_TYPE(s3)
    ld      a1, FD_OFFSET(s3)
    add     a1, a1, s1
    call    parse_init
    addi    s3, s3, FD_SIZE
    addi    s2, s2, -1
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 5f
    call    lex_next
    j       1b

.Linit_array:
    mv      a0, s0
    call    array_len
    mv      s2, a0              # s2 = N
    mv      a0, s0
    call    elem_type
    mv      s0, a0              # s0 = the element's type
    call    type_size
    mv      s3, a0              # s3 = its size
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_STRING
    bne     t0, t1, 3f
    li      t0, TY_U8           # A string, for an array of u8.
    bne     s0, t0, .Lexpected_braces
    la      t0, tok_value_len
    ld      t2, 0(t0)
    bgtu    t2, s2, .Ltoo_long
    la      t0, tok_value
    ld      t1, 0(t0)
    la      t0, data_buf
    ld      t0, 0(t0)
    add     t0, t0, s1
1:  beqz    t2, 2f
    lbu     t3, 0(t1)
    sb      t3, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t2, t2, -1
    j       1b
2:  call    lex_next
    j       9f
3:  li      a0, T_LBRACE        # { value, value, ... }
    la      a1, err_expected_braces
    call    expect
4:  la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_RBRACE
    beq     t0, t1, 5f
    beqz    s2, .Ltoo_many_values
    mv      a0, s0
    mv      a1, s1
    call    parse_init
    add     s1, s1, s3          # The next element.
    addi    s2, s2, -1
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_COMMA
    bne     t0, t1, 5f
    call    lex_next
    j       4b
5:  li      a0, T_RBRACE
    la      a1, err_rbrace_init
    call    expect

9:  ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    ld      s5, 8(sp)
    addi    sp, sp, 64
    ret
.Lexpected_string:
    la      a0, err_expected_string
    call    tok_error
.Ltoo_many_fields:
    la      a0, err_too_many_fields
    call    tok_error
.Lexpected_braces:
    la      a0, err_expected_braces
    call    tok_error
.Ltoo_long:
    la      a0, err_string_too_long
    call    tok_error
.Ltoo_many_values:
    la      a0, err_too_many_values
    call    tok_error

# add_named_global: a0 = a kind. NAME: T at the current token: a new global
# entry, with its type.
#   returns a0 = the new entry
add_named_global:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_NAME
    bne     t0, t1, 1f
    la      t0, tok_start
    ld      a1, 0(t0)
    la      t0, tok_len
    ld      a2, 0(t0)
    call    sym_add_global
    mv      s0, a0
    call    lex_next
    li      a0, T_COLON
    la      a1, err_colon
    call    expect
    call    parse_type
    sd      a0, G_TYPE(s0)
    mv      a0, s0
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret
1:  la      a0, err_name
    call    tok_error

# const_value_for: a0 = an entry. Read a constant, and check that it can
# have the entry's type: 300 can't be a u8.
#   returns a0 = its value
const_value_for:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    mv      s0, a0
    la      t0, tok_line        # (Where it starts, for an error.)
    ld      s1, 0(t0)
    la      t0, tok_col
    ld      s2, 0(t0)
    call    parse_const_value   # -> a0 = its type, a1 = its value
    sd      a1, 8(sp)
    ld      a2, G_TYPE(s0)
    mv      a3, s1
    mv      a4, s2
    call    check_implicit
    ld      a0, 8(sp)
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# parse_const_value: a constant: 42, -42, 'x', true, false, null
#   returns a0 = its type (a number, bool or null), a1 = its value
# -----------------------------------------------------------------------------
parse_const_value:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    li      s0, 0               # s0 = 1 if negative
    li      s1, TY_NUMBER       # s1 = its type
    la      t0, tok_kind
    ld      t0, 0(t0)
    li      t1, T_MINUS
    bne     t0, t1, 1f
    li      s0, 1
    call    lex_next
    la      t0, tok_kind
    ld      t0, 0(t0)
1:  li      t1, T_NUMBER
    beq     t0, t1, 2f
    li      t1, T_CHAR
    beq     t0, t1, 2f
    bnez    s0, .Lbad_const     # (No -true.)
    li      s1, TY_BOOL
    li      a0, 1
    li      t1, T_TRUE
    beq     t0, t1, 3f
    li      a0, 0
    li      t1, T_FALSE
    beq     t0, t1, 3f
    li      s1, TY_NULL
    li      t1, T_NULL
    beq     t0, t1, 3f
.Lbad_const:
    la      a0, err_const
    call    tok_error
2:  la      t0, tok_value
    ld      a0, 0(t0)
    beqz    s0, 3f
    neg     a0, a0
3:  mv      s0, a0
    call    lex_next
    mv      a0, s1
    mv      a1, s0
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

.section .rodata
name_main:              .ascii "main"
hob_extension:          .asciz ".hob"
err_top_level:          .asciz "expected a declaration: fn, const, import, or a global variable (name: type)"
err_struct_name:        .asciz "expected the structure's name after struct"
err_struct_lbrace:      .asciz "expected { and the fields after the structure's name"
err_field_name:         .asciz "expected a field: name: type"
err_field_twice:        .asciz "this structure already has a field with this name"
err_field_end:          .asciz "expected , or } after a field"
err_struct_empty:       .asciz "a structure needs at least one field"
err_struct_too_big:     .asciz "this structure is too big (1 GiB at most)"
err_contains:           .asciz "this structure would contain itself, through this field: use a pointer (*T)"
err_too_many_fields:    .asciz "too many values for this structure"
err_no_main:            .asciz "there's no main function: a program needs fn main(args: []u8) -> i64"
err_bad_main:           .asciz "main must be: fn main(args: []u8) -> i64, or fn main() -> i64"
err_fn_name:            .asciz "expected the function's name after fn"
err_lparen:             .asciz "expected ( after the function's name"
err_param:              .asciz "expected a parameter: name: type"
err_rparen_params:      .asciz "expected ) after the parameters"
err_rparen_results:     .asciz "expected ) after the results"
err_too_many_params:    .asciz "too many parameters: 8 registers' worth at most (a slice takes 2; use a structure)"
err_too_many_results:   .asciz "too many results: 8 registers' worth at most (a slice takes 2)"
err_array_param:        .asciz "an array or a structure can't be passed or returned: use a slice (a[..]) or a pointer (&s)"
err_lbrace:             .asciz "expected { to start the function's body"
err_unclosed:           .asciz "the file ends inside a function: a } is missing"
err_const_value:        .asciz "a constant needs a value: const NAME: type = value;"
err_const_type:         .asciz "a constant is one value: its type can't be an array, a slice or a structure"
err_global_end:         .asciz "expected = value or ; after the global's type"
err_global_const:       .asciz "expected ; : the value must be one constant (a number, a character, true, false or null), not a calculation"
err_name:               .asciz "expected a name"
err_colon:              .asciz "expected : and a type after the name"
err_const:              .asciz "expected a constant: a number, a character, true, false or null"
err_semicolon:          .asciz "expected ;"
err_import:             .asciz "expected a file's name: import \"std\";"
err_import_long:        .asciz "this file's name is too long"
err_too_many_files:     .asciz "too many files (16 at most)"
err_memory:             .asciz "not enough memory"
msg_cant_read:          .asciz "can't read "
err_expected_string:    .asciz "expected a string: a slice's value can only be \"text\""
err_expected_braces_struct: .asciz "expected { and the fields' values, in order"
err_expected_braces:    .asciz "expected { and the elements' values (or \"text\" for a [N]u8)"
err_string_too_long:    .asciz "this string is longer than the array"
err_too_many_values:    .asciz "too many values for this array"
err_rbrace_init:        .asciz "expected , or } after a value"

.section .bss
.balign 8
import_name:    .space 32
param_pos:      .space 16       # a parameter's line and column
