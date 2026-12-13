# =============================================================================
# riscv.inc - constants for the RISC-V control registers (CSRs) we use.
# Included by other files with: .include "riscv.inc"
# =============================================================================

# --- sstatus: supervisor status register -------------------------------------
.equ SSTATUS_SIE,   1 << 1      # Supervisor Interrupt Enable: the master switch.
                                # While it is 0, no interrupt reaches the kernel.
.equ SSTATUS_SPIE,  1 << 5      # Previous SIE: the value SIE had before the trap.
                                # sret copies it back into SIE.
.equ SSTATUS_SPP,   1 << 8      # Previous Privilege: 0 = the trap came from user
                                # mode, 1 = from supervisor mode. sret returns
                                # to that mode.
.equ SSTATUS_SUM,   1 << 18     # permit Supervisor User Memory access: while it
                                # is 0, the kernel faults if it touches a page
                                # marked U (user).
.equ SSTATUS_FS_INITIAL, 1 << 13    # The floating-point unit (step 72). FS,
                                # bits 13-14, says what its registers hold:
                                # 0 Off (a float instruction is an illegal
                                # instruction), 1 Initial, 2 Clean (saved
                                # since), 3 Dirty (changed since). We only
                                # turn it on: proc.s saves them anyway.

# --- sie: supervisor interrupt enable register ------------------------------
# One bit per kind of interrupt. An interrupt is taken only if its bit here
# AND the master switch in sstatus are both 1.
.equ SIE_SSIE,      1 << 1      # Software interrupts: another hart's nudge (step 47)
.equ SIE_STIE,      1 << 5      # Timer interrupts
.equ SIE_SEIE,      1 << 9      # External interrupts (devices, through the PLIC)

# --- sip: supervisor interrupt pending register ------------------------------
# The same bits, set while an interrupt of that kind waits to be taken.
.equ SIP_SSIP,      1 << 1      # A software interrupt is pending. The kernel
                                # clears it itself.

# --- scause: why did we trap? -------------------------------------------------
# If the top bit (bit 63) is 1, it was an interrupt; the rest is its number.
# If the top bit is 0, it was an exception; the rest is the exception number.
.equ CAUSE_BREAKPOINT,  3       # Exception: the ebreak instruction
.equ CAUSE_USER_ECALL,  8       # Exception: ecall from user mode (a system call)
.equ IRQ_S_SOFTWARE,    1       # Interrupt: supervisor software (an IPI)
.equ IRQ_S_TIMER,       5       # Interrupt: supervisor timer
.equ IRQ_S_EXTERNAL,    9       # Interrupt: supervisor external (a device)

# --- Our own settings ----------------------------------------------------------
.equ TICK_HZ,           100     # Timer interrupts per second (see timer.s)
