# =============================================================================
# emit.inc - RISC-V registers and instructions, as the compiler emits them
# =============================================================================
#
# Every RISC-V instruction is 32 bits. Its fields depend on its FORMAT:
#
#   R  (register-register: add a0, t0, a0)
#      | funct7 | rs2 | rs1 | funct3 |  rd  | opcode |
#        31-25   24-20 19-15  14-12   11-7     6-0
#
#   I  (register-immediate, loads, jalr: addi a0, zero, 42)
#      |   imm[11:0]  | rs1 | funct3 |  rd  | opcode |
#
#   S  (stores: sd a0, 0(sp))
#      | imm[11:5] | rs2 | rs1 | funct3 | imm[4:0] | opcode |
#
#   B  (branches: beq a0, zero, label)   the offset's bits are shuffled
#   U  (lui: the upper 20 bits)          | imm[31:12] | rd | opcode |
#   J  (jal: jump and link)              the offset's bits are shuffled
#
# Below, each instruction is its 32 bits with all register and immediate
# fields at zero: the opcode, funct3 and funct7 that identify it. The emit_
# functions (emit.s) OR the registers and the immediate into place.
# =============================================================================

# --- Registers (their numbers: a0 is x10) ---
.equ ZERO,  0
.equ RA,    1
.equ SP,    2
.equ GP,    3                   # (the "global pointer": the bss, data.s)
.equ T0,    5
.equ T1,    6
.equ T2,    7
.equ S0,    8                   # (also called fp: the frame pointer)
.equ A0,    10                  # a0-a7 are 10-17
.equ A1,    11
.equ A2,    12
.equ A3,    13
.equ A7,    17

# --- R format: opcode 0x33 (0x3b for the 32-bit "w" versions) ---
.equ ADD,   0x00000033
.equ SUB,   0x40000033
.equ SLL,   0x00001033
.equ SLT,   0x00002033
.equ SLTU,  0x00003033
.equ XOR,   0x00004033
.equ SRL,   0x00005033          # (Shift right, bringing in zeros: unsigned.)
.equ SRA,   0x40005033          # (Copying the sign bit: signed.)
.equ OR,    0x00006033
.equ AND,   0x00007033
.equ MUL,   0x02000033          # (The M extension: funct7 = 1.)
.equ DIV,   0x02004033
.equ REM,   0x02006033
.equ DIVU,  0x02005033          # (Unsigned division and remainder.)
.equ REMU,  0x02007033

# --- I format ---
.equ ADDI,  0x00000013
.equ SLLI,  0x00001013          # (Shifts by a constant: the amount goes
.equ SLTIU, 0x00003013          # in the low 6 bits of the immediate.)
.equ XORI,  0x00004013
.equ SRLI,  0x00005013
.equ SRAI,  0x40005013
.equ ANDI,  0x00007013
.equ ADDIW, 0x0000001b          # (addiw rd, rs, 0: keep 32 bits, sign-extended.)
.equ LB,    0x00000003          # Loads: 1, 2, 4, 8 bytes, sign-extended...
.equ LH,    0x00001003
.equ LW,    0x00002003
.equ LD,    0x00003003
.equ LBU,   0x00004003          # ...or zero-extended ("unsigned").
.equ LHU,   0x00005003
.equ LWU,   0x00006003
.equ JALR,  0x00000067
.equ ECALL, 0x00000073

# --- S format ---
.equ SB,    0x00000023
.equ SH,    0x00001023
.equ SW,    0x00002023
.equ SD,    0x00003023

# --- B format ---
.equ BEQ,   0x00000063
.equ BNE,   0x00001063
.equ BLTU,  0x00006063          # (Branch if less than, unsigned...
.equ BGEU,  0x00007063          # ...or greater or equal.)

# --- U and J formats ---
.equ LUI,   0x00000037
.equ AUIPC, 0x00000017
.equ JAL,   0x0000006f
