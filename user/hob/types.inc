# =============================================================================
# types.inc - how the compiler numbers types
# =============================================================================
#
# A type is a number. The basic types have fixed numbers:
#
#   1-4   i8 i16 i32 i64      signed integers
#   5-8   u8 u16 u32 u64      unsigned integers
#   9     bool
#   10    "a number": a literal (42, 'a') that hasn't met a type yet
#   11    null, before it meets a pointer type
#
# Types built from others get numbers from 16 up, as they're met: each is
# an entry in the type table (types.s), made once, so two types are the
# same exactly when their numbers are equal.
#
#   *T          a pointer                        8 bytes
#   [N]T        an array: N T's, one after the other     N * size of T
#   []T         a slice: a pointer and a length          16 bytes
#   []const T   a read-only slice                        16 bytes
# =============================================================================

.equ TY_I8,         1
.equ TY_I16,        2
.equ TY_I32,        3
.equ TY_I64,        4
.equ TY_U8,         5
.equ TY_U16,        6
.equ TY_U32,        7
.equ TY_U64,        8
.equ TY_BOOL,       9
.equ TY_NUMBER,     10
.equ TY_NULL,       11
.equ TY_FIRST_MADE, 16

.equ ARRAY_MAX,     1 << 30     # the biggest array or structure, in bytes

# Kinds of made types
.equ TK_POINTER,    1
.equ TK_ARRAY,      2
.equ TK_SLICE,      3
.equ TK_CONST_SLICE, 4
.equ TK_STRUCT,     5           # a structure: TE_ELEM = its entry in the
                                # table of names (symbols.inc)

# An entry of the type table
.equ TE_KIND,       0
.equ TE_ELEM,       8           # the type it's made of: *T, [N]T, []T
.equ TE_COUNT,      16          # an array: N
.equ TE_SIZE,       32
.equ TE_SHIFT,      5
