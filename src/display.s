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

.equ SCREEN_W,      1024        # The screen's size, in pixels
.equ SCREEN_H,      768
.equ GPU_ROOM,      512         # Room for virtio.hob's Gpu structure
.equ SCREEN_ROOM,   12288       # ... and screen.hob's Screen
.equ LOG_SIZE,      4096        # Room for what's printed before the screen
.equ FLUSH_TICKS,   2           # display_flush_soon: at most every 20 ms

.section .text
.global display_init
.global display_putc
.global display_flush
.global display_flush_soon
.global display_update
.global memory_barrier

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

    la      a0, screen_state    # screen_init(screen, room, pixels, width,
    li      a1, SCREEN_ROOM     #             height, font)
    la      a2, framebuffer
    li      a3, SCREEN_W
    li      a4, SCREEN_H
    la      a5, font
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
log_length:     .dword 0
early_log:      .space LOG_SIZE
.balign 8
gpu_state:      .space GPU_ROOM
screen_state:   .space SCREEN_ROOM
.balign 4096
framebuffer:    .space SCREEN_W * SCREEN_H * 4
