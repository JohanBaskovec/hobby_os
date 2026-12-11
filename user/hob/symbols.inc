# =============================================================================
# symbols.inc - what the compiler knows about each name
# =============================================================================
#
# GLOBAL names (functions, constants, global variables) are found by the
# first pass and live for the whole compilation. Each one has an entry of
# 64 bytes in the global table:
#
#   G_KIND      SYM_FUNC, SYM_CONST, SYM_GLOBAL or SYM_BUILTIN
#   G_NAME      where its name is, in the source
#   G_LEN       the name's length
#   G_VALUE     a function: the position of its code (or of the runtime
#               routine, for print_int and print_char)
#               a constant: its value
#               a global variable: the position of its 8 bytes
#   G_PARAMS    a function: how many parameters
#   G_RESULTS   a function: how many results
#   G_INIT      a global variable: its initial value
#
# LOCAL names (parameters and variables) exist while their function is
# being compiled, and only in their block. Each has an entry of 32 bytes:
#
#   L_NAME, L_LEN   its name
#   L_OFFSET        where it is in the stack frame: s0 + L_OFFSET
# =============================================================================

.equ G_KIND,        0
.equ G_NAME,        8
.equ G_LEN,         16
.equ G_VALUE,       24
.equ G_PARAMS,      32
.equ G_RESULTS,     40
.equ G_INIT,        48
.equ G_SIZE,        64

.equ L_NAME,        0
.equ L_LEN,         8
.equ L_OFFSET,      16
.equ L_SIZE,        32

# What a name is (what find_name returns). Locals are 1; the others are
# the G_KIND of global entries.
.equ SYM_NONE,      0
.equ SYM_LOCAL,     1
.equ SYM_GLOBAL,    2
.equ SYM_CONST,     3
.equ SYM_FUNC,      4
.equ SYM_BUILTIN,   5

# The built-in functions (their G_VALUE for syscall, which isn't a call).
.equ BUILTIN_SYSCALL, -1

# Types (step 12 knows two; step 13 brings the others).
.equ TYPE_I64,      1
.equ TYPE_BOOL,     2
