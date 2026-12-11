# =============================================================================
# emit.s - writing machine code: the compiler's output
# =============================================================================
#
# The compiler writes the program's instructions, one 32-bit word at a time,
# into code_buf. When it's done, code_buf[0 .. code_pos) is the program file.
# The kernel loads it at 0x40000000 and starts at its first byte.
#
# Positions are offsets in code_buf (0 = the program's first byte). A jump
# from position P to position T has the offset T - P: RISC-V jumps and
# branches are relative to the instruction itself, so the code works
# wherever it's loaded, and the compiler never needs absolute addresses.
#
#   emit_init()                       get memory for the code
#   emit_word(word)                   append any 32-bit word
#   emit_bytes(address, length)       append bytes (a multiple of 4)
#   emit_r(instr, rd, rs1, rs2)       append an R-format instruction
#   emit_i(instr, rd, rs1, imm)       I format
#   emit_s(instr, rs2, rs1, imm)      S format (store rs2 at imm(rs1))
#   emit_b(instr, rs1, rs2, offset)   B format (branch)
#   emit_u(instr, rd, imm20)          U format
#   emit_j(instr, rd, offset)         J format (jal)
#   emit_li(rd, value)                load any 64-bit constant into rd
#   patch_b(position, target)         fix a branch's target, once known
#   patch_j(position, target)         fix a jal's target
#   patch_imm_i(position, imm)        fix the immediate of an I instruction
# =============================================================================

.include "emit.inc"

.equ CODE_MAX,  262144          # The biggest program we can produce.

.section .text
.global emit_init, emit_word, emit_bytes
.global emit_r, emit_i, emit_s, emit_b, emit_u, emit_j, emit_li
.global patch_b, patch_j, patch_imm_i
.global code_buf, code_pos

# emit_init: -> a0 = 0, or -1 if there's not enough memory
emit_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      a0, CODE_MAX
    call    sbrk
    li      t0, -1
    beq     a0, t0, 1f
    la      t0, code_buf
    sd      a0, 0(t0)
    la      t0, code_pos
    sd      zero, 0(t0)
    li      a0, 0
1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# emit_word: a0 = a 32-bit word to append
emit_word:
    la      t0, code_pos
    ld      t1, 0(t0)
    li      t2, CODE_MAX - 4
    bgtu    t1, t2, 1f
    la      t2, code_buf
    ld      t2, 0(t2)
    add     t2, t2, t1
    sw      a0, 0(t2)           # (Little-endian, like the processor.)
    addi    t1, t1, 4
    sd      t1, 0(t0)
    ret
1:  la      a0, err_too_big
    j       tok_error

# emit_bytes: a0 = address, a1 = length (a multiple of 4)
emit_bytes:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    add     s1, a0, a1
1:  bgeu    s0, s1, 2f
    lwu     a0, 0(s0)
    call    emit_word
    addi    s0, s0, 4
    j       1b
2:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# emit_r: a0 = instruction, a1 = rd, a2 = rs1, a3 = rs2
emit_r:
    slli    a1, a1, 7
    or      a0, a0, a1
    slli    a2, a2, 15
    or      a0, a0, a2
    slli    a3, a3, 20
    or      a0, a0, a3
    j       emit_word

# emit_i: a0 = instruction, a1 = rd, a2 = rs1, a3 = immediate (-2048..2047)
emit_i:
    slli    a1, a1, 7
    or      a0, a0, a1
    slli    a2, a2, 15
    or      a0, a0, a2
    slli    a3, a3, 52          # Keep its low 12 bits, at bits 20-31:
    srli    a3, a3, 32          # up to the top, then down again.
    or      a0, a0, a3
    j       emit_word

# emit_s: a0 = instruction, a1 = rs2 (the value), a2 = rs1 (the address),
# a3 = immediate. The immediate is split: bits 4-0 go where rd would be,
# bits 11-5 where funct7 would be.
emit_s:
    slli    a1, a1, 20
    or      a0, a0, a1
    slli    a2, a2, 15
    or      a0, a0, a2
    andi    t0, a3, 0x1f
    slli    t0, t0, 7
    or      a0, a0, t0
    srli    t0, a3, 5
    andi    t0, t0, 0x7f
    slli    t0, t0, 25
    or      a0, a0, t0
    j       emit_word

# emit_u: a0 = instruction, a1 = rd, a2 = the upper 20 bits
emit_u:
    slli    a1, a1, 7
    or      a0, a0, a1
    slli    a2, a2, 44          # Keep 20 bits, at bits 12-31.
    srli    a2, a2, 32
    or      a0, a0, a2
    j       emit_word

# emit_b: a0 = instruction, a1 = rs1, a2 = rs2, a3 = offset
emit_b:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    slli    a1, a1, 15
    or      a0, a0, a1
    slli    a2, a2, 20
    or      a0, a0, a2
    sd      a0, 0(sp)
    mv      a0, a3
    call    b_offset_bits
    ld      t0, 0(sp)
    or      a0, a0, t0
    ld      ra, 8(sp)
    addi    sp, sp, 16
    j       emit_word

# emit_j: a0 = instruction, a1 = rd, a2 = offset
emit_j:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    slli    a1, a1, 7
    or      a0, a0, a1
    sd      a0, 0(sp)
    mv      a0, a2
    call    j_offset_bits
    ld      t0, 0(sp)
    or      a0, a0, t0
    ld      ra, 8(sp)
    addi    sp, sp, 16
    j       emit_word

# -----------------------------------------------------------------------------
# b_offset_bits: a0 = a branch offset -> a0 = its bits, placed as the B
# format wants them:
#
#   bit 31     30-25     11-8     7
#   off[12]  off[10:5]  off[4:1]  off[11]
#
# (Bit 0 is always 0: instructions are at even addresses.) Why this
# shuffle? So that in every format, each bit of an immediate is at the same
# place as often as possible: the processor needs fewer wires. It makes the
# compiler's life a little harder, once, here.
#
# A branch reaches -4096 .. +4094 bytes. Further than that is an error.
# -----------------------------------------------------------------------------
b_offset_bits:
    li      t0, -4096
    blt     a0, t0, 1f
    li      t0, 4096
    bge     a0, t0, 1f
    srli    t0, a0, 12          # off[12] -> bit 31
    andi    t0, t0, 1
    slli    t1, t0, 31
    srli    t0, a0, 5           # off[10:5] -> bits 30-25
    andi    t0, t0, 0x3f
    slli    t0, t0, 25
    or      t1, t1, t0
    srli    t0, a0, 1           # off[4:1] -> bits 11-8
    andi    t0, t0, 0xf
    slli    t0, t0, 8
    or      t1, t1, t0
    srli    t0, a0, 11          # off[11] -> bit 7
    andi    t0, t0, 1
    slli    t0, t0, 7
    or      a0, t1, t0
    ret
1:  la      a0, err_too_far
    j       tok_error

# j_offset_bits: a0 = a jal offset -> a0 = its bits, J format:
#
#   bit 31     30-21     20       19-12
#   off[20]  off[10:1]  off[11]  off[19:12]
#
# A jal reaches +-1 MiB: more than any program we can produce.
j_offset_bits:
    srli    t0, a0, 20          # off[20] -> bit 31
    andi    t0, t0, 1
    slli    t1, t0, 31
    srli    t0, a0, 1           # off[10:1] -> bits 30-21
    andi    t0, t0, 0x3ff
    slli    t0, t0, 21
    or      t1, t1, t0
    srli    t0, a0, 11          # off[11] -> bit 20
    andi    t0, t0, 1
    slli    t0, t0, 20
    or      t1, t1, t0
    srli    t0, a0, 12          # off[19:12] -> bits 19-12
    andi    t0, t0, 0xff
    slli    t0, t0, 12
    or      a0, t1, t0
    ret

# -----------------------------------------------------------------------------
# patch_b, patch_j: a0 = the position of a branch (or jal) emitted earlier
# with offset 0, a1 = the position it should go to.
#
# When the compiler emits a jump forward, it doesn't know yet where to: the
# code it jumps over isn't written. So it emits the jump with offset 0,
# remembers its position, and patches it once the target is known.
# -----------------------------------------------------------------------------
patch_b:
    li      t2, 0x01fff07f      # The bits that aren't the offset.
    j       1f
patch_j:
    li      t2, 0x00000fff
1:  addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    la      t0, code_buf
    ld      s0, 0(t0)
    add     s0, s0, a0          # s0 = the instruction's address
    lwu     s1, 0(s0)
    and     s1, s1, t2          # Clear the old offset.
    sub     a0, a1, a0          # The offset: target - position.
    li      t0, 0x00000fff
    beq     t2, t0, 2f
    call    b_offset_bits
    j       3f
2:  call    j_offset_bits
3:  or      s1, s1, a0
    sw      s1, 0(s0)
    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# patch_imm_i: a0 = the position of an I-format instruction, a1 = its new
# immediate (-2048..2047)
patch_imm_i:
    la      t0, code_buf
    ld      t0, 0(t0)
    add     t0, t0, a0
    lwu     t1, 0(t0)
    li      t2, 0x000fffff      # Keep everything but bits 20-31...
    and     t1, t1, t2
    slli    a1, a1, 52          # ...and put the immediate there.
    srli    a1, a1, 32
    or      t1, t1, a1
    sw      t1, 0(t0)
    ret

# -----------------------------------------------------------------------------
# emit_li: a0 = a register, a1 = any 64-bit value. Emit the instructions
# that load the value into the register.
#
# An instruction is 32 bits, so it can't contain a 64-bit constant. It takes
# one, two or eight instructions, depending on the value:
#
#   -2048 .. 2047       addi rd, zero, value        (12 bits fit in an I)
#   fits in 32 bits     lui rd, upper 20 bits       (bits 31-12)
#                       addiw rd, rd, lower 12      (bits 11-0)
#   anything else       the upper half, shifted left 32, plus the lower
#                       half (each loaded as above)
#
# A detail: addi and addiw ADD a SIGNED 12-bit value. If bit 11 of the value
# is 1, the low part counts as negative, so the upper part must be one more
# to compensate. Adding 0x800 before taking the upper bits does exactly that.
# -----------------------------------------------------------------------------
emit_li:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0              # s0 = register
    mv      s1, a1              # s1 = value

    li      t0, 2048            # -2048 <= value < 2048? Then value + 2048
    add     t0, s1, t0          # is 0..4095 (compared unsigned, anything
    li      t1, 4096            # below -2048 becomes huge).
    bgeu    t0, t1, 1f
    li      a0, ADDI
    mv      a1, s0
    li      a2, ZERO
    mv      a3, s1
    call    emit_i
    j       9f

1:  sext.w  t0, s1              # Fits in 32 bits (signed)?
    bne     t0, s1, 2f
    mv      a0, s0
    mv      a1, s1
    call    emit_lui_addiw
    j       9f

2:  mv      a0, s0              # 64 bits: the upper half...
    srai    a1, s1, 32
    call    emit_lui_addiw
    li      a0, SLLI            # ...moved up...
    mv      a1, s0
    mv      a2, s0
    li      a3, 32
    call    emit_i
    li      a0, T1              # ...the lower half in t1...
    sext.w  a1, s1
    call    emit_lui_addiw
    li      a0, SLLI            # ...without its sign extension (shift up
    li      a1, T1              # then down, bringing in zeros)...
    li      a2, T1
    li      a3, 32
    call    emit_i
    li      a0, SRLI
    li      a1, T1
    li      a2, T1
    li      a3, 32
    call    emit_i
    li      a0, ADD             # ...and both together.
    mv      a1, s0
    mv      a2, s0
    li      a3, T1
    call    emit_r

9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# emit_lui_addiw: a0 = register, a1 = a value that fits in 32 bits (signed)
emit_lui_addiw:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    addi    t0, a1, 2047        # upper = (value + 0x800) >> 12
    addi    t0, t0, 1
    srai    t0, t0, 12
    slli    t1, t0, 12          # lower = value - (upper << 12): -2048..2047
    sub     s1, a1, t1
    li      a0, LUI
    mv      a1, s0
    mv      a2, t0
    call    emit_u
    beqz    s1, 1f              # (Lower part 0: lui alone is enough.)
    li      a0, ADDIW
    mv      a1, s0
    mv      a2, s0
    mv      a3, s1
    call    emit_i
1:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

.section .rodata
err_too_big:    .asciz "the program is too big (256 KiB at most)"
err_too_far:    .asciz "this code is too long: a branch can't jump over more than 4 KiB"

.section .bss
.balign 8
code_buf:       .dword 0        # where the code is written
code_pos:       .dword 0        # how many bytes so far
