# =============================================================================
# symbols.inc - what the compiler knows about each name
# =============================================================================
#
# GLOBAL names (functions, constants, global variables) are found by the
# first pass and live for the whole compilation. Each one has an entry of
# 256 bytes in the global table:
#
#   G_KIND      SYM_FUNC, SYM_CONST, SYM_GLOBAL or SYM_BUILTIN
#   G_NAME      where its name is, in the source
#   G_LEN       the name's length
#   G_VALUE     a function: the position of its code
#               a constant: its value
#               a global variable: its position (see G_BSS)
#   G_PARAMS    a function: how many parameters
#   G_RESULTS   a function: how many results
#   G_BSS       a global variable: 1 if it's in the bss (no initial value:
#               G_VALUE is then its offset from gp), 0 if it's in the data
#   G_TYPE      a constant's or global variable's type
#   G_PTYPES    a function: its parameters' types (8 at most)
#   G_RTYPES    a function: its results' types (8 at most)
#   G_FILE      the number of the file that declares it (-1: a built-in)
#
# LOCAL names (parameters and variables) exist while their function is
# being compiled, and only in their block. Each has an entry of 32 bytes:
#
#   L_NAME, L_LEN   its name
#   L_OFFSET        where it is in the stack frame: s0 + L_OFFSET
#   L_TYPE          its type
# =============================================================================

.equ G_KIND,        0
.equ G_NAME,        8
.equ G_LEN,         16
.equ G_VALUE,       24
.equ G_PARAMS,      32
.equ G_RESULTS,     40
.equ G_BSS,         48
.equ G_TYPE,        56
.equ G_PTYPES,      64
.equ G_RTYPES,      128
.equ G_FILE,        192
.equ G_SIZE,        256
.equ G_SIZE_SHIFT,  8

.equ L_NAME,        0
.equ L_LEN,         8
.equ L_OFFSET,      16
.equ L_TYPE,        24
.equ L_SIZE,        32

# What a name is (what find_name returns). Locals are 1; the others are
# the G_KIND of global entries.
.equ SYM_NONE,      0
.equ SYM_LOCAL,     1
.equ SYM_GLOBAL,    2
.equ SYM_CONST,     3
.equ SYM_FUNC,      4
.equ SYM_BUILTIN,   5

# The built-in functions that aren't calls: their G_VALUE.
.equ BUILTIN_SYSCALL, -1
.equ BUILTIN_SIZE_OF, -2

# What var_access (expr.s) does with a variable
.equ MODE_LOAD,     0
.equ MODE_STORE,    1
.equ MODE_ADDRESS,  2

# What kind of expression compile_unary_any (expr.s) returns: see "PLACES"
.equ K_VALUE,       0           # just a value
.equ K_ADDR,        1           # a place: its address is in a0
.equ K_VAR,         2           # a variable: nothing emitted yet
.equ K_CONST_ADDR,  3           # like K_ADDR, in a []const: read only
