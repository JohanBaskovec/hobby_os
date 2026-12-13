# =============================================================================
# hart.inc - the record of a hart (a processor core), shared by the files
# that need to know which hart they run on (steps 47-49)
# =============================================================================
#
# Each hart has a record in the table `harts`, at harts + id * HART_SIZE.
# While the kernel runs, the register tp ("thread pointer") of each hart
# holds the address of ITS record: the same code, run by two harts at once,
# finds two different records. (A program may change tp: trap_entry puts the
# kernel's back, see trap.s.)
# =============================================================================

.equ MAX_HARTS,     8           # Harts 0 to 7 (QEMU: -smp 8 at most here)
.equ HART_SIZE,     256

.equ H_ID,          0           # Its number, the hart id
.equ H_STATE,       8           # See below
.equ H_STACK,       16          # The top of its stack (a page of its own)
.equ H_JOB,         24          # A function to run, or 0 (see harts_run)
.equ H_ARG,         32          # Its argument
.equ H_JOBS,        40          # How many jobs it has run
.equ H_PROC,        48          # The process it runs, or 0 (step 48)
.equ H_DEADLINE,    56          # Its timer's next tick (timer.s)
.equ H_START,       64          # When its process got it (time counter)
.equ H_BUSY,        72          # Time it spent running processes
.equ H_WAITED,      80          # Time it spent waiting for the kernel lock
.equ H_TURNS,       88          # How many turns it gave to processes
.equ H_CONTEXT,     96          # Its scheduler's saved registers, while a
                                # process runs (as a process's: proc.s)
.equ HC_RA,         H_CONTEXT       # (ra and sp in it, as C_RA, C_SP)
.equ HC_SP,         H_CONTEXT + 8
.equ H_UP,          208         # When it started (time counter, step 49).
                                # (H_CONTEXT holds 112 bytes: up to 208.)
.equ H_WOKE,        216         # 1: wakeup made a process READY, and no
                                # hart was idle to take it, during the
                                # device interrupt being handled (step 51;
                                # trap.s)
.equ H_DEVICE,      224         # 1: handling a device's interrupt (uart.s)

.equ HART_ABSENT,   0           # No such hart (or it didn't start)
.equ HART_STARTING, 1           # Asked to start: hasn't said it's there yet
.equ HART_STARTED,  2           # Started: it runs programs
.equ HART_BOOT,     3           # The hart that booted. It runs programs
                                # too, and it alone takes the devices'
                                # interrupts and counts the ticks.
