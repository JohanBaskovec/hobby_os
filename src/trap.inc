# =============================================================================
# trap.inc - the layout of a TRAP FRAME, shared by trap.s, proc.s, syscall.s
# =============================================================================
#
# When a trap arrives, trap_entry saves everything the interrupted code was
# using into a trap frame on the kernel stack:
#
#   offset   0      sepc     where to resume
#   offset   8*N    xN       register xN, for N = 1..31 (x2 = sp)
#   offset 256      sstatus  (its SPP bit says if we came from user mode)
#   offset 264      the kernel's tp, while a program runs (step 47, trap.s)
#
# Whatever is in the frame when we return is what the interrupted code gets
# back. That's how a system call returns a value (we change the saved a0),
# and how the kernel starts a program (it builds a frame by hand).
#
# Since step 70, it's a Hob structure too, TrapFrame, in traps.hob: hobc -k
# writes its layout in traps.inc (step 69), and the numbers come from there.
# =============================================================================

.include "traps.inc"

.equ FRAME_SIZE,    TrapFrame.SIZE
.equ F_SEPC,        TrapFrame.sepc
.equ F_RA,          1 * 8       # x1
.equ F_SP,          2 * 8       # x2
.equ F_A0,          10 * 8      # x10
.equ F_A1,          11 * 8
.equ F_A2,          12 * 8
.equ F_A3,          13 * 8
.equ F_A7,          17 * 8      # x17
.equ F_SSTATUS,     TrapFrame.sstatus
.equ F_KERNEL_TP,   TrapFrame.kernel_tp
