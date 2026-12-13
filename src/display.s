# =============================================================================
# display.s - the screen: between the kernel's assembly and its Hob drivers
# =============================================================================
#
# The screen is drawn by two parts of the kernel written in Hob (step 31):
# virtio.hob, the GPU's driver, and screen.hob, a text console. A part of
# the kernel has no global variables: their state lives here, in the .bss,
# and they get it as a pointer. Here too:
#
#   - the FRAMEBUFFER: the screen's pixels, 1024 x 768 x 4 bytes = 3 MiB.
#     The GPU reads them from here (in RAM: the GPU of a virtual machine
#     has no memory of its own to draw in);
#   - display_putc, which uart_putc calls for every character it sends:
#     the screen shows what the serial port shows;
#   - display_flush, which the kernel calls when the output pauses (the
#     shell waits for a key, a program sleeps...): screen.hob draws what
#     changed and sends it to the GPU.
#
# Before the GPU is set up, there's no screen yet: what's printed until then
# (the banner, the RAM...) is kept in early_log, and shown once it is.
# (docs/31-screen.md)
# =============================================================================

.include "riscv.inc"
.include "virtio.inc"           # Gpu.SIZE, and screen.inc's Screen.SIZE:
.include "screen.inc"           # hobc -k writes them (step 69)

.equ SCREEN_W,      1024        # The screen's size, in pixels
.equ SCREEN_H,      768
.equ LOG_SIZE,      4096        # Room for what's printed before the screen
.equ FLUSH_TICKS,   2           # display_flush_soon: at most every 20 ms
.equ PROGRAM_SCREEN, 0x60000000 # Where a program sees the framebuffer (step
                                # 33): above its heap (HEAP_LIMIT, proc.s)
.equ PTE_R,         1 << 1      # (Same values as in vm.s.)
.equ PTE_W,         1 << 2
.equ PTE_U,         1 << 4
.equ PTE_SHARED,    1 << 8      # Not the program's: vm_free_user keeps it

.section .text
.global display_init
.global display_putc
.global display_flush
.global display_flush_soon
.global display_update
.global memory_barrier
.global display_take
.global display_present
.global display_key
.global display_mouse
.global display_release

# -----------------------------------------------------------------------------
# display_init: look for a GPU. If there's one, show the framebuffer on it,
# and from now on, everything printed (and what was printed before).
# -----------------------------------------------------------------------------
display_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    sd      s0, 0(sp)

    la      a0, gpu_state       # gpu_init(gpu, pixels, width, height)
    la      a1, framebuffer
    li      a2, SCREEN_W
    li      a3, SCREEN_H
    call    gpu_init
    beqz    a0, .Lno_screen

    la      a0, screen_state    # screen_init(screen, pixels, width,
    la      a1, framebuffer     #             height, font)
    li      a2, SCREEN_W
    li      a3, SCREEN_H
    la      a4, font
    call    screen_init
    beqz    a0, .Lno_screen

    la      t0, screen_on       # From now on, characters go to the screen.
    li      t1, 1
    sd      t1, 0(t0)
    li      s0, 0               # What was printed before: to the screen.
1:  la      t0, log_length
    ld      t0, 0(t0)
    bgeu    s0, t0, 2f
    la      t0, early_log
    add     t0, t0, s0
    lbu     a1, 0(t0)
    la      a0, screen_state
    call    screen_putc
    addi    s0, s0, 1
    j       1b

2:  la      a0, msg_screen      # "Screen: 1024 x 768 pixels (virtio-gpu)"
    call    uart_puts
    call    display_flush
    j       3f
.Lno_screen:
    la      a0, msg_no_screen
    call    uart_puts
3:  ld      ra, 8(sp)
    ld      s0, 0(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# display_putc: one character for the screen (or for early_log, before
# there's a screen). Called by uart_putc, whose callers expect it to change
# t0 and t1 at most: so this saves every other register screen_putc, in Hob,
# may change. And it turns interrupts off meanwhile: a key's interrupt can
# print too (Ctrl-C prints "^C"), and it mustn't do so in the middle of
# another character's changes to the screen.
#   a0 = the character
# -----------------------------------------------------------------------------
display_putc:
    addi    sp, sp, -128
    sd      ra, 0(sp)
    sd      t2, 8(sp)
    sd      t3, 16(sp)
    sd      t4, 24(sp)
    sd      t5, 32(sp)
    sd      t6, 40(sp)
    sd      a0, 48(sp)
    sd      a1, 56(sp)
    sd      a2, 64(sp)
    sd      a3, 72(sp)
    sd      a4, 80(sp)
    sd      a5, 88(sp)
    sd      a6, 96(sp)
    sd      a7, 104(sp)
    csrrci  t0, sstatus, SSTATUS_SIE    # Interrupts off (and their state
    sd      t0, 112(sp)                 # before, to put it back).

    la      t0, screen_on
    ld      t0, 0(t0)
    beqz    t0, 1f
    mv      a1, a0              # screen_putc(screen, c)
    la      a0, screen_state
    call    screen_putc
    j       2f
1:  la      t0, log_length      # No screen yet: keep it for later.
    ld      t1, 0(t0)
    li      t2, LOG_SIZE
    bgeu    t1, t2, 2f          # (Full: drop it.)
    la      t2, early_log
    add     t2, t2, t1
    sb      a0, 0(t2)
    addi    t1, t1, 1
    sd      t1, 0(t0)

2:  ld      t0, 112(sp)         # Interrupts back as they were.
    andi    t0, t0, SSTATUS_SIE
    csrs    sstatus, t0
    ld      ra, 0(sp)
    ld      t2, 8(sp)
    ld      t3, 16(sp)
    ld      t4, 24(sp)
    ld      t5, 32(sp)
    ld      t6, 40(sp)
    ld      a0, 48(sp)
    ld      a1, 56(sp)
    ld      a2, 64(sp)
    ld      a3, 72(sp)
    ld      a4, 80(sp)
    ld      a5, 88(sp)
    ld      a6, 96(sp)
    ld      a7, 104(sp)
    addi    sp, sp, 128
    ret

# -----------------------------------------------------------------------------
# display_flush: draw what changed on the screen, and show it. Changes no
# register but t0 and t1, like display_putc: it's called from places that
# don't expect a call to change much (console_getc, panic...).
# display_flush_soon: the same, unless the last flush was less than 20 ms
# ago. For the places that come often: each write of a program, each timer
# tick while a program runs.
# -----------------------------------------------------------------------------
display_flush_soon:
    la      t0, ticks
    ld      t0, 0(t0)
    la      t1, last_flush
    ld      t1, 0(t1)
    sub     t0, t0, t1
    li      t1, FLUSH_TICKS
    bgeu    t0, t1, display_flush
    ret

display_flush:
    la      t0, screen_on
    ld      t0, 0(t0)
    beqz    t0, 1f
    addi    sp, sp, -128
    sd      ra, 0(sp)
    sd      t2, 8(sp)
    sd      t3, 16(sp)
    sd      t4, 24(sp)
    sd      t5, 32(sp)
    sd      t6, 40(sp)
    sd      a0, 48(sp)
    sd      a1, 56(sp)
    sd      a2, 64(sp)
    sd      a3, 72(sp)
    sd      a4, 80(sp)
    sd      a5, 88(sp)
    sd      a6, 96(sp)
    sd      a7, 104(sp)
    csrrci  t0, sstatus, SSTATUS_SIE    # Interrupts off, as in display_putc.
    sd      t0, 112(sp)

    la      t0, ticks
    ld      t0, 0(t0)
    la      t1, last_flush
    sd      t0, 0(t1)
    la      a0, screen_state
    call    screen_flush

    ld      t0, 112(sp)
    andi    t0, t0, SSTATUS_SIE
    csrs    sstatus, t0
    ld      ra, 0(sp)
    ld      t2, 8(sp)
    ld      t3, 16(sp)
    ld      t4, 24(sp)
    ld      t5, 32(sp)
    ld      t6, 40(sp)
    ld      a0, 48(sp)
    ld      a1, 56(sp)
    ld      a2, 64(sp)
    ld      a3, 72(sp)
    ld      a4, 80(sp)
    ld      a5, 88(sp)
    ld      a6, 96(sp)
    ld      a7, 104(sp)
    addi    sp, sp, 128
1:  ret

# -----------------------------------------------------------------------------
# display_update: make a rectangle of the framebuffer visible. For
# screen.hob, which doesn't know about the GPU.
#   a0, a1 = x, y; a2, a3 = width, height (in pixels)
# -----------------------------------------------------------------------------
display_update:
    mv      a4, a3              # gpu_update(gpu, x, y, w, h)
    mv      a3, a2
    mv      a2, a1
    mv      a1, a0
    la      a0, gpu_state
    j       gpu_update          # (Its result: ignored.)

# =============================================================================
# Step 33: the screen for a program. One program at a time can take it:
# the framebuffer appears in its memory, at PROGRAM_SCREEN, and it draws
# there itself. The text console stops drawing (it keeps its text, for
# later), and the keyboard's keys go to the program as events. When the
# program ends, however it ends, proc_exit calls display_release: the
# console draws its text again. (docs/33-graphics.md)
# =============================================================================

# -----------------------------------------------------------------------------
# display_take: system call 9, screen(info).
#   a0 = info: 3 numbers in the program's memory, which this fills in: the
#        pixels' address, the width and the height
#   returns a0 = 0, -1 (no screen), -2 (another program has it), or -6 (a
#   bad address)
# -----------------------------------------------------------------------------
display_take:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0              # s0 = info
    li      a0, -1
    la      t0, screen_on
    ld      t0, 0(t0)
    beqz    t0, 9f
    mv      a0, s0
    li      a1, 24
    call    check_user_write
    mv      t0, a0
    li      a0, -6
    beqz    t0, 9f
    call    proc_pid
    mv      s1, a0              # s1 = the program's PID
    la      t0, graphics_pid
    ld      t0, 0(t0)
    beq     t0, s1, 2f          # It has the screen already.
    li      a0, -2
    bnez    t0, 9f              # Someone else has it.

    call    proc_pagetable      # The framebuffer, in its memory. Marked
    li      a1, PROGRAM_SCREEN  # SHARED: when the program ends, its pages
    la      a2, framebuffer     # aren't freed as if they were its own.
    li      a3, SCREEN_W * SCREEN_H * 4
    li      a4, PTE_R | PTE_W | PTE_U | PTE_SHARED
    call    vm_map
    sfence.vma zero, zero

    csrrci  t0, sstatus, SSTATUS_SIE    # (Interrupts off: the keyboard's
    sd      t0, 0(sp)                   # might draw, or send an event.)
    la      t0, graphics_pid
    sd      s1, 0(t0)
    la      a0, screen_state    # The console stops drawing...
    li      a1, 1
    call    screen_graphics
    li      a0, 1               # ...and the keys go to the program.
    call    keyboard_raw
    ld      t0, 0(sp)
    andi    t0, t0, SSTATUS_SIE
    csrs    sstatus, t0

2:  li      t0, PROGRAM_SCREEN
    sd      t0, 0(s0)
    li      t0, SCREEN_W
    sd      t0, 8(s0)
    li      t0, SCREEN_H
    sd      t0, 16(s0)
    li      a0, 0
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# display_present: system call 10, flush(x, y, width, height): show a
# rectangle of what the program drew.
#   returns a0 = 0, or -1 if the program hasn't got the screen
# -----------------------------------------------------------------------------
display_present:
    addi    sp, sp, -48
    sd      ra, 40(sp)
    sd      s0, 32(sp)
    sd      s1, 24(sp)
    sd      s2, 16(sp)
    sd      s3, 8(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    call    proc_pid
    la      t0, graphics_pid
    ld      t0, 0(t0)
    mv      t1, a0
    li      a0, -1
    bne     t0, t1, 1f
    csrrci  t0, sstatus, SSTATUS_SIE    # The GPU's queue: one user at a time.
    sd      t0, 0(sp)
    la      a0, screen_state    # screen_present(screen, x, y, w, h): within
    mv      a1, s0              # the screen, then to the GPU.
    mv      a2, s1
    mv      a3, s2
    mv      a4, s3
    call    screen_present
    ld      t0, 0(sp)
    andi    t0, t0, SSTATUS_SIE
    csrs    sstatus, t0
    li      a0, 0
1:  ld      ra, 40(sp)
    ld      s0, 32(sp)
    ld      s1, 24(sp)
    ld      s2, 16(sp)
    ld      s3, 8(sp)
    addi    sp, sp, 48
    ret

# -----------------------------------------------------------------------------
# display_key: system call 11, key_event(): the next key event of the
# program that has the screen.
#   returns a0 = +code (a key went down), -code (up), 0 (none, or not the
#   program that has the screen). The codes are Linux's: virtio.hob.
# -----------------------------------------------------------------------------
display_key:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    proc_pid
    la      t0, graphics_pid
    ld      t0, 0(t0)
    mv      t1, a0
    li      a0, 0
    bne     t0, t1, 1f
    call    keyboard_event
1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# display_mouse: system call 33, mouse(): where the pointer is, for the
# program that has the screen (step 91). Its buttons come as key events.
#   returns a0 = x | y << 16 | buttons << 32 (1: left, 2: right, 4: middle),
#   or -1 (no mouse, or not the program that has the screen)
# -----------------------------------------------------------------------------
display_mouse:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    call    proc_pid
    la      t0, graphics_pid
    ld      t0, 0(t0)
    mv      t1, a0
    li      a0, -1
    bne     t0, t1, 1f
    la      t0, mouse_irq
    ld      t0, 0(t0)
    beqz    t0, 1f
    call    mouse_where
1:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# display_release: a process ended (proc_exit, interrupts off). If it had
# the screen, give it back to the console.
#   a0 = its PID
# -----------------------------------------------------------------------------
display_release:
    la      t0, graphics_pid
    ld      t1, 0(t0)
    bne     t1, a0, 1f
    sd      zero, 0(t0)
    addi    sp, sp, -16
    sd      ra, 8(sp)
    li      a0, 0               # The keys, back to the console.
    call    keyboard_raw
    la      a0, screen_state    # The console's text, drawn again.
    li      a1, 0
    call    screen_graphics
    call    display_flush
    ld      ra, 8(sp)
    addi    sp, sp, 16
1:  ret

# memory_barrier: fence rw, rw, for Hob, which has no such instruction.
memory_barrier:
    fence   rw, rw
    ret

.section .rodata
msg_screen:     .asciz "Screen: 1024 x 768 pixels (virtio-gpu)\r\n"
msg_no_screen:  .asciz "Screen: none (make screen adds one)\r\n"

.section .bss
.balign 8
screen_on:      .dword 0        # 1 once the screen works
last_flush:     .dword 0        # ticks at the last flush
graphics_pid:   .dword 0        # the program that has the screen, or 0
log_length:     .dword 0
early_log:      .space LOG_SIZE
.balign 8
gpu_state:      .space Gpu.SIZE
screen_state:   .space Screen.SIZE
.balign 4096
framebuffer:    .space SCREEN_W * SCREEN_H * 4
