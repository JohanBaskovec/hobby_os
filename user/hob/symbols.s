# =============================================================================
# symbols.s - the compiler's tables of names
# =============================================================================
#
# When the compiler meets a name, like count in  count + 1 , it must know
# what count is: a local variable (load it from the stack frame), a global
# (load it from the program's data), a constant (just its value), a
# function (call it)... These tables remember it. See symbols.inc for what
# an entry holds.
#
#   sym_init()                        empty tables, plus the built-ins
#   sym_add_global(kind, name, len)   a new global name -> its entry
#   find_global(name, len)            -> its entry, or 0
#   find_name(name, len)              -> a0 = entry, a1 = what it is
#   name_taken(name, len)             -> a0 = 1 if a new local can't have it
#
#   locals_reset()                    a new function: no locals yet
#   local_add(name, len, type)        a new local -> its entry
#   slot_alloc(size)                  room in the frame, nameless
#   scope_enter() / scope_leave(..)   a block starts / ends
#
# Every search is a simple loop over the table, comparing names. With a few
# hundred names at most, that's fast enough. (Big compilers use hash
# tables.)
# =============================================================================

.include "symbols.inc"
.include "types.inc"
.include "tokens.inc"

.equ MAX_GLOBALS,   1024
.equ MAX_LOCALS,    128
.equ MAX_FIELDS,    1024        # the fields of every structure, together
.equ MAX_FRAME,     12288       # A program's stack is 16 KiB: a function's
                                # variables can take 12 KiB of it, at most.

.section .text
.global sym_init, sym_add_global, find_global, find_name, same_name
.global name_taken, field_add, find_field, fields, fields_count
.global locals_reset, local_add, slot_alloc, scope_enter, scope_leave
.global frame_max, globals, globals_count

# -----------------------------------------------------------------------------
# sym_init: empty the tables, and add the built-in functions:
#   syscall(n: i64, a: i64, b: i64, c: i64, d: i64) -> i64
#                                 not a call at all: an ecall, inline
#   size_of(type)                 not a call either: a number, while
#                                 compiling
# (print_int and print_char were built in until step 13: now they're
# written in Hob, in the library, std.hob.)
sym_no_memory:
    la      a0, err_no_memory
    call    print
    li      a0, 3
    call    exit

# -----------------------------------------------------------------------------
sym_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      t0, globals_count
    sd      zero, 0(t0)
    li      a0, MAX_GLOBALS * G_SIZE    # The table: 256 KiB, from the heap
    call    sbrk                        # (in the .bss, it would make
    li      t0, -1                      # hobc's file that much bigger).
    beq     a0, t0, sym_no_memory
    la      t0, globals
    sd      a0, 0(t0)

    li      a0, SYM_BUILTIN
    la      a1, name_syscall
    li      a2, 7
    call    sym_add_global
    li      t0, BUILTIN_SYSCALL
    sd      t0, G_VALUE(a0)
    li      t0, 5
    sd      t0, G_PARAMS(a0)
    li      t0, 1
    sd      t0, G_RESULTS(a0)
    li      t0, TY_I64
    sd      t0, G_PTYPES(a0)
    sd      t0, G_PTYPES+8(a0)
    sd      t0, G_PTYPES+16(a0)
    sd      t0, G_PTYPES+24(a0)
    sd      t0, G_PTYPES+32(a0)
    sd      t0, G_RTYPES(a0)

    li      a0, SYM_BUILTIN
    la      a1, name_size_of
    li      a2, 7
    call    sym_add_global
    li      t0, BUILTIN_SIZE_OF
    sd      t0, G_VALUE(a0)
    li      t0, 1
    sd      t0, G_PARAMS(a0)
    sd      t0, G_RESULTS(a0)
    li      t0, TY_NUMBER
    sd      t0, G_RTYPES(a0)

    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# sym_add_global: a0 = kind, a1 = name, a2 = its length -> a0 = the entry
# (all its other fields at 0). A name declared twice is an error, reported
# at the current token.
# -----------------------------------------------------------------------------
sym_add_global:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      a0, s1
    mv      a1, s2
    call    find_global
    bnez    a0, .Lglobal_twice
    la      t0, globals_count
    ld      t1, 0(t0)
    li      t2, MAX_GLOBALS
    bgeu    t1, t2, .Lglobal_full
    addi    t2, t1, 1
    sd      t2, 0(t0)
    slli    t1, t1, G_SIZE_SHIFT # * G_SIZE
    la      a0, globals
    ld      a0, 0(a0)
    add     a0, a0, t1
    li      t0, 0               # Clear the entry...
1:  add     t1, a0, t0
    sd      zero, 0(t1)
    addi    t0, t0, 8
    li      t1, G_SIZE
    blt     t0, t1, 1b
    sd      s0, G_KIND(a0)      # ...and fill it in.
    sd      s1, G_NAME(a0)
    sd      s2, G_LEN(a0)
    la      t0, lex_file
    ld      t0, 0(t0)
    sd      t0, G_FILE(a0)
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret
.Lglobal_twice:                 # Declared twice: in this file, or another?
    ld      t0, G_FILE(a0)
    la      t1, lex_file
    ld      t1, 0(t1)
    beq     t0, t1, 1f
    bltz    t0, 1f
    mv      a0, t0              # "...already declared in std.hob"
    call    lex_file_name
    mv      s0, a0
    la      a0, err_twice_in
    la      a1, msg_buf
    call    append_text
    mv      a0, s0
    call    append_text
    sb      zero, 0(a1)
    la      a0, msg_buf
    call    tok_error
1:  la      a0, err_twice
    call    tok_error
.Lglobal_full:
    la      a0, err_globals_full
    call    tok_error

# find_global: a0 = name, a1 = length -> a0 = the entry, or 0
find_global:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0
    mv      s1, a1
    la      s2, globals         # s2 = the entry being looked at
    ld      s2, 0(s2)
    la      t0, globals_count
    ld      s3, 0(t0)           # s3 = how many are left
1:  beqz    s3, 2f
    ld      a0, G_NAME(s2)
    ld      a1, G_LEN(s2)
    mv      a2, s0
    mv      a3, s1
    call    same_name
    bnez    a0, 3f
    addi    s2, s2, G_SIZE
    addi    s3, s3, -1
    j       1b
2:  li      s2, 0
3:  mv      a0, s2
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# find_name: a0 = name, a1 = length
#   returns a0 = the entry (local or global), a1 = SYM_LOCAL, or the global's
#   kind, or SYM_NONE if the name isn't declared
# -----------------------------------------------------------------------------
find_name:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1
    call    find_local
    li      a1, SYM_LOCAL
    bnez    a0, 1f
    mv      a0, s0
    mv      a1, s1
    call    find_global
    li      a1, SYM_NONE
    beqz    a0, 1f
    ld      a1, G_KIND(a0)
1:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# name_taken: a0 = name, a1 = length -> a0 = 1 if a new local can't have
# this name: a local has it, or a global of the same file (or a built-in).
#
# A global of ANOTHER file can be hidden: std.hob's read_file(name: ...)
# must work even if your program has a global called name. Inside
# read_file, name is its parameter; everywhere else, your global.
# -----------------------------------------------------------------------------
name_taken:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    find_name
    beqz    a1, 2f              # Nothing has it.
    li      t0, SYM_LOCAL
    beq     a1, t0, 1f
    ld      t0, G_FILE(a0)
    li      t1, -1
    beq     t0, t1, 1f          # A built-in.
    la      t1, lex_file
    ld      t1, 0(t1)
    bne     t0, t1, 2f          # A global of another file: free.
1:  li      a0, 1
    j       9f
2:  li      a0, 0
9:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# The fields of structures: one table for all of them. A structure's fields
# are together in it, in order: S_FIRST is the first one's index, S_FIELDS
# how many (see symbols.inc).
#
#   field_add(name, len, type, offset)   -> a0 = the new field's index
#   find_field(structure, name, len)     -> a0 = the field's entry, or 0
# -----------------------------------------------------------------------------
field_add:
    la      t0, fields_count
    ld      t1, 0(t0)
    li      t2, MAX_FIELDS
    bgeu    t1, t2, 1f
    addi    t2, t1, 1
    sd      t2, 0(t0)
    slli    t2, t1, FD_SHIFT
    la      t0, fields
    add     t0, t0, t2
    sd      a0, FD_NAME(t0)
    sd      a1, FD_LEN(t0)
    sd      a2, FD_TYPE(t0)
    sd      a3, FD_OFFSET(t0)
    mv      a0, t1
    ret
1:  la      a0, err_too_many_fields
    j       tok_error

find_field:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a1              # s0, s1 = the name
    mv      s1, a2
    ld      t0, S_FIRST(a0)
    slli    t0, t0, FD_SHIFT
    la      s2, fields
    add     s2, s2, t0          # s2 = the field being looked at
    ld      s3, S_FIELDS(a0)    # s3 = how many are left
1:  beqz    s3, 2f
    ld      a0, FD_NAME(s2)
    ld      a1, FD_LEN(s2)
    mv      a2, s0
    mv      a3, s1
    call    same_name
    bnez    a0, 3f
    addi    s2, s2, FD_SIZE
    addi    s3, s3, -1
    j       1b
2:  li      s2, 0
3:  mv      a0, s2
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# find_local: a0 = name, a1 = length -> a0 = the entry, or 0
find_local:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0
    mv      s1, a1
    la      s2, locals
    la      t0, locals_count
    ld      s3, 0(t0)
1:  beqz    s3, 2f
    ld      a0, L_NAME(s2)
    ld      a1, L_LEN(s2)
    mv      a2, s0
    mv      a3, s1
    call    same_name
    bnez    a0, 3f
    addi    s2, s2, L_SIZE
    addi    s3, s3, -1
    j       1b
2:  li      s2, 0
3:  mv      a0, s2
    ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# same_name: a0, a1 = a name and its length, a2, a3 = another
#   returns a0 = 1 if they're the same, else 0
same_name:
    bne     a1, a3, 2f
    li      t0, 0
1:  beq     t0, a1, 3f
    add     t1, a0, t0
    lbu     t1, 0(t1)
    add     t2, a2, t0
    lbu     t2, 0(t2)
    bne     t1, t2, 2f
    addi    t0, t0, 1
    j       1b
2:  li      a0, 0
    ret
3:  li      a0, 1
    ret

# -----------------------------------------------------------------------------
# Locals
#
# The stack frame of a function, as it runs (addresses grow upwards):
#
#            |  the caller's frame        |
#            |  saved ra                  |  s0 + 8
#   s0 ----> |  saved s0 (the caller's)   |  s0 + 0
#            |  first local or parameter  |  s0 - 8
#            |  second                    |  s0 - 16
#            |  ...                       |
#   sp ----> |  (values pushed while computing expressions, below)
#
# s0, the FRAME POINTER, stays put while the function runs, so every local
# has a fixed address: s0 minus its offset. sp moves as expressions push
# and pop.
#
# A block's variables disappear when the block ends: scope_leave forgets
# their names, and their slots can be reused by the next block. frame_max
# remembers the most ever used at once: the frame's size.
# -----------------------------------------------------------------------------
locals_reset:
    la      t0, locals_count
    sd      zero, 0(t0)
    la      t0, frame_used
    sd      zero, 0(t0)
    la      t0, frame_max
    sd      zero, 0(t0)
    ret

# local_add: a0 = name, a1 = length, a2 = type -> a0 = its new entry, with
# room in the frame for its type. No shadowing: the name can't already mean
# anything (local or global).
local_add:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    call    name_taken
    bnez    a0, .Lshadow
    la      t0, locals_count
    ld      t1, 0(t0)
    li      t2, MAX_LOCALS
    bgeu    t1, t2, .Ltoo_many_locals
    addi    t2, t1, 1
    sd      t2, 0(t0)
    slli    t1, t1, 5           # * L_SIZE (32)
    la      t0, locals
    add     t0, t0, t1
    sd      s0, L_NAME(t0)
    sd      s1, L_LEN(t0)
    sd      s2, L_TYPE(t0)
    mv      s0, t0
    mv      a0, s2
    call    type_size
    call    slot_alloc
    sd      a0, L_OFFSET(s0)
    mv      a0, s0
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret
.Lshadow:
    la      a0, err_shadow
    call    tok_error

# slot_alloc: a0 = a size in bytes -> a0 = the offset of that many new
# bytes in the frame (negative: below s0). Every slot starts on a multiple
# of 8, so ld and sd always find their 8 bytes aligned.
slot_alloc:
    addi    a0, a0, 7
    andi    a0, a0, -8
    la      t0, frame_used
    ld      t1, 0(t0)
    add     t1, t1, a0
    li      t2, MAX_FRAME
    bgtu    t1, t2, .Lframe_full
    sd      t1, 0(t0)
    la      t0, frame_max
    ld      t2, 0(t0)
    bgeu    t2, t1, 1f
    sd      t1, 0(t0)
1:  neg     a0, t1
    ret
.Lframe_full:
    la      a0, err_frame_full
    call    tok_error
.Ltoo_many_locals:
    la      a0, err_too_many_locals
    call    tok_error

# scope_enter: -> a0, a1 = what scope_leave needs to forget this block's
# variables (how many locals, how much frame was used)
scope_enter:
    la      t0, locals_count
    ld      a0, 0(t0)
    la      t0, frame_used
    ld      a1, 0(t0)
    ret

# scope_leave: a0, a1 = what scope_enter returned
scope_leave:
    la      t0, locals_count
    sd      a0, 0(t0)
    la      t0, frame_used
    sd      a1, 0(t0)
    ret

.section .rodata
name_syscall:       .ascii "syscall"
name_size_of:       .ascii "size_of"
err_twice:          .asciz "this name is already declared"
err_twice_in:       .asciz "this name is already declared in "
err_no_memory:      .asciz "hobc: not enough memory\n"
err_globals_full:   .asciz "too many functions, constants and globals (1024 at most)"
err_shadow:         .asciz "this name is already used (Hob doesn't let a name hide another)"
err_too_many_fields: .asciz "too many fields in this program's structures (1024 at most)"
err_too_many_locals: .asciz "too many variables in this function (128 at most)"
err_frame_full:     .asciz "this function's variables take more than 12 KiB (the stack has 16): use a global, or alloc"

.section .bss
.balign 8
globals:        .dword 0        # the table: MAX_GLOBALS entries (sym_init)
globals_count:  .dword 0
locals:         .space MAX_LOCALS * L_SIZE
locals_count:   .dword 0
frame_used:     .dword 0        # bytes of the frame used right now
frame_max:      .dword 0        # the most ever used: the frame's size
fields:         .space MAX_FIELDS * FD_SIZE
fields_count:   .dword 0
