# =============================================================================
# data.s - the program's data: global variables and strings
# =============================================================================
#
# A program, as the compiler writes it, and as it is in memory once loaded:
#
#   0x40000000
#   [ runtime ][ data ][ code ............ ][ strings ]   the program file
#                                                        | the heap starts
#                                                        | at the next page:
#                                          [ bss: the globals without value ]
#
# DATA: the globals with an initial value (counter: i64 = 1;  primes: [5]i64
# = { 2, 3, 5, 7, 11 };). Their bytes are written into the file, so a table
# costs nothing when the program starts. The first pass fills data_buf;
# then hobc copies it after the runtime, before any code.
#
# BSS: the globals without a value (buf: [4096]u8;). They're all zeros, so
# writing them into the file would be a waste. Instead, the runtime asks the
# kernel for that much memory (sbrk) when the program starts, and keeps its
# address in the register gp ("global pointer"): a global of the bss is at
# gp + its offset. (The name comes from 1950s assemblers: "Block Started by
# Symbol".)
#
# STRINGS: "hello\n" in a function, or in a global's value. Their bytes go
# into a pool, appended after the code at the very end, once the code's size
# is known. Until then, every use of a string is a FIX-UP to do: an
# auipc/addi pair in the code, or an address in the data, to fill in with
# the string's address when it's known (data_finish).
#
#   data_init()                   get memory for all this
#   data_alloc(size)              room for a global with a value -> offset
#   data_write(offset, v, size)   write a value's bytes there
#   bss_alloc(size)               room for a global without -> offset
#   pool_add(address, length)     copy a string into the pool -> its offset
#   emit_string(address, length)  emit a0 = the string's address (fixed up
#                                 later), a1 = its length
#   data_string(offset, a, len)   a []const u8 in the data at offset
#   data_finish()                 append the pool, do the fix-ups
# =============================================================================

.include "emit.inc"

.equ DATA_MAX,      65536       # globals with a value: 64 KiB at most
.equ POOL_MAX,      65536       # strings: 64 KiB at most
.equ MAX_FIXUPS,    4096
.equ BSS_MAX,       0x10000000  # 256 MiB (the heap stops at 512 MiB)
.equ USER_BASE,     0x40000000  # where the kernel loads programs

.equ FIX_CODE,      0           # an auipc/addi pair at a code position
.equ FIX_DATA,      1           # an 8-byte address in the data

.section .text
.global data_init, data_alloc, data_write, bss_alloc, pool_add
.global emit_string, data_string, data_finish
.global data_buf, data_start, data_size, bss_size

# data_init: -> a0 = 0, or -1 if there's not enough memory
data_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      a0, DATA_MAX + POOL_MAX
    call    sbrk                # (New memory from sbrk is all zeros.)
    li      t0, -1
    beq     a0, t0, 1f
    la      t0, data_buf
    sd      a0, 0(t0)
    li      t1, DATA_MAX
    add     a0, a0, t1
    la      t0, pool_buf
    sd      a0, 0(t0)
    la      t0, data_size
    sd      zero, 0(t0)
    la      t0, bss_size
    sd      zero, 0(t0)
    la      t0, pool_size
    sd      zero, 0(t0)
    la      t0, fixups_count
    sd      zero, 0(t0)
    li      a0, 0
1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# data_alloc: a0 = a size -> a0 = the offset of that much room in the data
# (a multiple of 8: ld and sd want their 8 bytes aligned)
data_alloc:
    la      t0, data_size
    ld      t1, 0(t0)
    addi    a0, a0, 7
    andi    a0, a0, -8
    add     t2, t1, a0
    li      t3, DATA_MAX
    bgtu    t2, t3, 1f
    sd      t2, 0(t0)
    mv      a0, t1
    ret
1:  la      a0, err_data_full
    j       tok_error

# bss_alloc: a0 = a size -> a0 = the offset of that much room in the bss
bss_alloc:
    la      t0, bss_size
    ld      t1, 0(t0)
    addi    a0, a0, 7
    andi    a0, a0, -8
    add     t2, t1, a0
    li      t3, BSS_MAX
    bgtu    t2, t3, 1f
    sd      t2, 0(t0)
    mv      a0, t1
    ret
1:  la      a0, err_bss_full
    j       tok_error

# data_write: a0 = an offset in the data, a1 = a value, a2 = its size (1,
# 2, 4 or 8). Little-endian: the low byte first, like the processor.
data_write:
    la      t0, data_buf
    ld      t0, 0(t0)
    add     t0, t0, a0
1:  beqz    a2, 2f
    sb      a1, 0(t0)
    srli    a1, a1, 8
    addi    t0, t0, 1
    addi    a2, a2, -1
    j       1b
2:  ret

# pool_add: a0 = the address of some bytes, a1 = how many
#   returns a0 = their offset in the pool
pool_add:
    la      t0, pool_size
    ld      t1, 0(t0)           # t1 = the offset
    add     t2, t1, a1
    li      t3, POOL_MAX
    bgtu    t2, t3, 2f
    sd      t2, 0(t0)
    la      t0, pool_buf
    ld      t0, 0(t0)
    add     t0, t0, t1
1:  beqz    a1, 3f
    lbu     t3, 0(a0)
    sb      t3, 0(t0)
    addi    a0, a0, 1
    addi    t0, t0, 1
    addi    a1, a1, -1
    j       1b
3:  mv      a0, t1
    ret
2:  la      a0, err_pool_full
    j       tok_error

# add_fixup: a0 = FIX_CODE or FIX_DATA, a1 = where (a code position, or a
# data offset), a2 = the string's offset in the pool
add_fixup:
    la      t0, fixups_count
    ld      t1, 0(t0)
    li      t2, MAX_FIXUPS
    bgeu    t1, t2, 1f
    addi    t2, t1, 1
    sd      t2, 0(t0)
    li      t2, 24
    mul     t1, t1, t2
    la      t0, fixups
    add     t0, t0, t1
    sd      a0, 0(t0)
    sd      a1, 8(t0)
    sd      a2, 16(t0)
    ret
1:  la      a0, err_too_many_strings
    j       tok_error

# -----------------------------------------------------------------------------
# emit_string: a0 = the address of a string's bytes, a1 = its length.
# Emit the code that gives the string as a []const u8 value:
#
#   auipc a0, hi          a0 = the string's address (hi and lo: fixed up
#   addi  a0, a0, lo      at the end, when the pool's position is known)
#   li    a1, length
# -----------------------------------------------------------------------------
emit_string:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s1, a1
    call    pool_add
    mv      a2, a0
    li      a0, FIX_CODE
    la      t0, code_pos
    ld      a1, 0(t0)
    call    add_fixup
    li      a0, AUIPC
    li      a1, A0
    li      a2, 0
    call    emit_u
    li      a0, ADDI
    li      a1, A0
    li      a2, A0
    li      a3, 0
    call    emit_i
    li      a0, A1
    mv      a1, s1
    call    emit_li
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# data_string: a0 = an offset in the data, a1 = a string's bytes, a2 = its
# length. Write a []const u8 there: the address (fixed up later), then the
# length.
data_string:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a2
    mv      a0, a1
    mv      a1, a2
    call    pool_add
    mv      a2, a0
    li      a0, FIX_DATA
    mv      a1, s0
    call    add_fixup
    addi    a0, s0, 8
    mv      a1, s1
    li      a2, 8
    call    data_write
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# data_finish: the code is all written. Append the pool of strings after
# it, then fill in every fix-up, now that the strings' addresses are known:
#
#   in the code: the auipc/addi pair gets the distance to the string
#                (relative, like every address in the code)
#   in the data: the string's full address, 0x40000000 + its position
#                (data can't be relative: it isn't an instruction)
# -----------------------------------------------------------------------------
data_finish:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    la      t0, code_pos
    ld      s2, 0(t0)           # s2 = where the pool goes
    la      t0, pool_buf        # Append it (padded to a multiple of 4).
    ld      a0, 0(t0)
    la      t0, pool_size
    ld      a1, 0(t0)
    addi    a1, a1, 3
    andi    a1, a1, -4
    call    emit_bytes

    la      s0, fixups
    la      t0, fixups_count
    ld      s1, 0(t0)
1:  beqz    s1, 9f
    ld      t0, 0(s0)           # kind
    ld      a0, 8(s0)           # where
    ld      a1, 16(s0)          # the string's offset in the pool
    add     a1, a1, s2          # -> its position in the program
    bnez    t0, 2f
    call    patch_auipc_addi
    j       3f
2:  la      t0, data_start      # In the data: its address in memory.
    ld      t0, 0(t0)
    add     a0, a0, t0
    la      t0, code_buf
    ld      t0, 0(t0)
    add     a0, a0, t0          # (where those 8 bytes are, in code_buf)
    li      t0, USER_BASE
    add     a1, a1, t0
    sd      a1, 0(a0)
3:  addi    s0, s0, 24
    addi    s1, s1, -1
    j       1b
9:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    addi    sp, sp, 48
    ret

# patch_auipc_addi: a0 = the position of an auipc, followed by an addi (or
# a load), a1 = the position they must reach. The distance is split as for
# a global (see var_access): hi = (distance + 0x800) >> 12, lo = the rest.
patch_auipc_addi:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sub     t0, a1, a0          # the distance
    li      t1, 0x800
    add     t1, t0, t1
    srai    t1, t1, 12          # hi
    slli    t2, t1, 12
    sub     t2, t0, t2          # lo
    la      t3, code_buf
    ld      t3, 0(t3)
    add     t3, t3, a0
    lwu     t4, 0(t3)
    li      t5, 0xfff           # Keep the auipc's rd and opcode...
    and     t4, t4, t5
    slli    t1, t1, 12          # ...and put hi above them.
    or      t4, t4, t1
    sw      t4, 0(t3)
    addi    a0, a0, 4           # lo goes into the next instruction.
    mv      a1, t2
    call    patch_imm_i
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

.section .rodata
err_data_full:          .asciz "too much data in the globals' values (64 KiB at most)"
err_bss_full:           .asciz "the globals are too big (256 MiB at most)"
err_pool_full:          .asciz "too many strings (64 KiB at most)"
err_too_many_strings:   .asciz "too many strings (4096 at most)"

.section .bss
.balign 8
data_buf:       .dword 0        # the globals' values, as they'll be in the file
data_start:     .dword 0        # where the data starts in the program
data_size:      .dword 0
bss_size:       .dword 0
pool_buf:       .dword 0
pool_size:      .dword 0
fixups:         .space MAX_FIXUPS * 24  # (kind, where, offset in the pool)
fixups_count:   .dword 0
