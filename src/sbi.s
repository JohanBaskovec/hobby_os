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

.section .text
.global sbi_set_timer
.global sbi_shutdown
.global sbi_reboot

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
