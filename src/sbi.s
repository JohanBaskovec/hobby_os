# =============================================================================
# sbi.s - calls to the firmware (OpenSBI) through the SBI interface
# =============================================================================
#
# Some things only machine mode can do: program the timer comparator, power
# the machine off, reboot it. The kernel runs in supervisor mode, so it asks
# the firmware with `ecall`, the instruction to call the level above. It's a
# "system call" from the kernel to the firmware.
#
# SBI calling convention:
#   a7 = extension id (a group of functions), a6 = function id,
#   a0, a1, ... = arguments. On return: a0 = error code, a1 = value.
# =============================================================================

.equ SBI_EXT_TIME,  0x54494D45  # "TIME": timer extension
.equ SBI_EXT_SRST,  0x53525354  # "SRST": system reset extension
.equ SRST_SHUTDOWN, 0           # Reset type: power off
.equ SRST_REBOOT,   1           # Reset type: cold reboot
.equ SBI_EXT_HSM,   0x48534D    # "HSM": hart state management (step 47)
.equ SBI_EXT_IPI,   0x735049    # "sPI": inter-processor interrupts

.section .text
.global sbi_set_timer
.global sbi_shutdown
.global sbi_reboot
.global sbi_hart_start
.global sbi_hart_status
.global sbi_send_ipi

# -----------------------------------------------------------------------------
# sbi_set_timer: fire a timer interrupt when the time counter reaches a0.
#   a0 = the deadline (an absolute value of the time counter)
# -----------------------------------------------------------------------------
sbi_set_timer:
    li      a7, SBI_EXT_TIME
    li      a6, 0               # Function 0: set_timer
    ecall
    ret

# -----------------------------------------------------------------------------
# sbi_shutdown / sbi_reboot: power off or restart the machine.
# They only return if the firmware refused.
# -----------------------------------------------------------------------------
sbi_shutdown:
    li      a0, SRST_SHUTDOWN
    j       sbi_system_reset

sbi_reboot:
    li      a0, SRST_REBOOT
    # Fall through into sbi_system_reset.

sbi_system_reset:               # a0 = reset type
    li      a1, 0               # Reason: none in particular
    li      a7, SBI_EXT_SRST
    li      a6, 0               # Function 0: system_reset
    ecall
    ret

# -----------------------------------------------------------------------------
# sbi_hart_start: wake a stopped hart (step 47). It starts in supervisor
# mode at a physical address, virtual memory off, with a0 = its id and
# a1 = opaque.
#   a0 = the hart id, a1 = the address, a2 = opaque (any value)
#   returns a0 = 0, or an SBI error (-3: no such hart, -6: already started)
# -----------------------------------------------------------------------------
sbi_hart_start:
    li      a7, SBI_EXT_HSM
    li      a6, 0               # Function 0: hart_start
    ecall
    ret

# -----------------------------------------------------------------------------
# sbi_hart_status: what a hart is doing.
#   a0 = the hart id
#   returns a0 = 0 (or -3: no such hart), a1 = 0 started, 1 stopped, ...
# -----------------------------------------------------------------------------
sbi_hart_status:
    li      a7, SBI_EXT_HSM
    li      a6, 2               # Function 2: hart_get_status
    ecall
    ret

# -----------------------------------------------------------------------------
# sbi_send_ipi: a software interrupt to some harts: their sip.SSIP turns on.
#   a0 = the harts, one bit each (bit 0 = hart a1, bit 1 = hart a1 + 1...)
#   a1 = the first hart of the mask
# -----------------------------------------------------------------------------
sbi_send_ipi:
    li      a7, SBI_EXT_IPI
    li      a6, 0               # Function 0: send_ipi
    ecall
    ret
