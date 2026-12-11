# =============================================================================
# lib.s - the start-up code and helpers linked into every program
# =============================================================================
#
# The kernel starts a program at its first byte, in user mode, with:
#   a0 = the arguments typed after the program's name (a string)
#   sp = a stack, just below them
# _start calls main(arguments), then exit(whatever main returned).
#
# The other functions wrap the system calls (see the kernel's syscall.s),
# so programs can write "call write" instead of setting up a7 and ecall.
# =============================================================================

.equ SYS_EXIT,          0
.equ SYS_WRITE,         1
.equ SYS_GETC,          2
.equ SYS_READ_FILE,     3
.equ SYS_WRITE_FILE,    4
.equ SYS_UPTIME,        5
.equ SYS_SBRK,          6
.equ SYS_SLEEP,         7
.equ SYS_GETC_TIMEOUT,  8

.section .text.entry            # user.ld puts this first.
.global _start
_start:
    call    main                # a0 = arguments
    j       exit                # a0 = main's return value

.section .text
.global exit, write, getc, read_file, write_file, uptime, sbrk, sleep
.global getc_timeout
.global print, putc, print_dec, strlen

# --- The system calls ----------------------------------------------------------
# exit(code): never returns
exit:
    li      a7, SYS_EXIT
    ecall

# write(text, length) -> length, or < 0
write:
    li      a7, SYS_WRITE
    ecall
    ret

# getc() -> a key, or -1 if Ctrl-C was pressed (or if the program runs in
# the background: only the foreground program gets keys)
getc:
    li      a7, SYS_GETC
    ecall
    ret

# read_file(name, name_length, buffer, size) -> the file's size, or < 0
# (The name is an address and a length: no zero needed at its end.)
read_file:
    li      a7, SYS_READ_FILE
    ecall
    ret

# write_file(name, name_length, data, length) -> 0, or < 0
write_file:
    li      a7, SYS_WRITE_FILE
    ecall
    ret

# uptime() -> milliseconds since boot
uptime:
    li      a7, SYS_UPTIME
    ecall
    ret

# sbrk(bytes) -> address of that much new memory, or -1
sbrk:
    li      a7, SYS_SBRK
    ecall
    ret

# getc_timeout(milliseconds) -> a key, -1 (as getc), or -2 if no key came
# in time (0 milliseconds: just look, don't wait)
getc_timeout:
    li      a7, SYS_GETC_TIMEOUT
    ecall
    ret

# sleep(milliseconds): wait, letting other programs run
sleep:
    li      a7, SYS_SLEEP
    ecall
    ret

# --- Helpers -------------------------------------------------------------------
# strlen(string) -> its length
strlen:
    mv      t0, a0
1:  lbu     t1, 0(t0)
    beqz    t1, 2f
    addi    t0, t0, 1
    j       1b
2:  sub     a0, t0, a0
    ret

# print(string): write a zero-terminated string
print:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)
    mv      s0, a0
    call    strlen
    mv      a1, a0
    mv      a0, s0
    call    write
    ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# putc(character): write one character
putc:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sb      a0, 0(sp)           # Put it in memory, on the stack...
    mv      a0, sp              # ...and write that 1-byte "string".
    li      a1, 1
    call    write
    ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# print_dec(number): write an unsigned number in decimal
print_dec:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    addi    t0, sp, 32          # Digits are produced last first, so we fill
    li      t1, 10              # a buffer backwards, from sp+32 down.
1:  remu    t2, a0, t1
    addi    t2, t2, '0'
    addi    t0, t0, -1
    sb      t2, 0(t0)
    divu    a0, a0, t1
    bnez    a0, 1b
    mv      a0, t0
    addi    a1, sp, 32
    sub     a1, a1, t0
    call    write
    ld      ra, 40(sp)
    addi    sp, sp, 48
    ret
