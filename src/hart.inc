# =============================================================================
# hart.inc - the record of a hart (a processor core), shared by harts.s and
# the files that need to know which hart they run on (step 47)
# =============================================================================
#
# Each hart has a record in the table `harts`, at harts + id * HART_SIZE.
# While the kernel runs, the register tp ("thread pointer") of each hart
# holds the address of ITS record: the same code, run by two harts at once,
# finds two different records. (A program may change tp: trap_entry puts the
# kernel's back, see trap.s.)
# =============================================================================

.equ MAX_HARTS,     8           # Harts 0 to 7 (QEMU: -smp 8 at most here)
.equ HART_SIZE,     64

.equ H_ID,          0           # Its number, the hart id
.equ H_STATE,       8           # See below
.equ H_STACK,       16          # The top of its stack (a page of its own)
.equ H_JOB,         24          # A function to run, or 0 (see harts_run)
.equ H_ARG,         32          # Its argument
.equ H_JOBS,        40          # How many jobs it has run

.equ HART_ABSENT,   0           # No such hart (or it didn't start)
.equ HART_STARTING, 1           # Asked to start: hasn't said it's there yet
.equ HART_PARKED,   2           # Started, waiting for a job
.equ HART_BOOT,     3           # The hart that booted: it runs the kernel
