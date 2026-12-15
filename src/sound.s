# =============================================================================
# sound.s - the sound card (step 141): between the kernel's assembly and
# its driver, in virtio.hob
# =============================================================================
#
# Its state, in the .bss; the moments the kernel calls it: at boot (is
# there one?), at each tick of the timer (the buffers it has played, free
# again), and the system call that gives it samples to play.
# (docs/141-sound-card.md)
# =============================================================================

.include "riscv.inc"
.include "virtio.inc"           # Sound.SIZE: hobc -k writes it (step 69)

.section .text
.global sound_start
.global sound_timer
.global sys_sound
.global sys_tone
.equ ERR_NO_SOUND, 25
.equ FS_BAD_ADDRESS, 6

# -----------------------------------------------------------------------------
# sound_start: look for a sound card, and start its stream out.
# -----------------------------------------------------------------------------
sound_start:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, sound_state
    call    sound_init
    beqz    a0, 1f
    la      t0, sound_on
    li      t1, 1
    sd      t1, 0(t0)
    la      a0, msg_sound
    call    uart_puts
    j       2f
1:  la      a0, msg_no_sound
    call    uart_puts
2:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# sound_timer: called by the timer, 100 times a second.
sound_timer:
    la      t0, sound_on
    ld      t0, 0(t0)
    beqz    t0, 1f              # (No card.)
    la      a0, sound_state
    j       sound_tick
1:  ret

# -----------------------------------------------------------------------------
# sys_sound: a0 = samples (16 bits, one channel, 44100 a second), a1 = their
# length in bytes -> a0 = the length, once they're all in the card's
# buffers (it sleeps until there's room); or an error. A length of 0: how
# many bytes are still to play.
# -----------------------------------------------------------------------------
sys_sound:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    mv      s0, a0
    mv      s1, a1
    la      t0, sound_on
    ld      t0, 0(t0)
    li      a0, -ERR_NO_SOUND
    beqz    t0, 9f
    beqz    s1, 2f
    li      a0, -FS_BAD_ADDRESS
    bltz    s1, 9f
    mv      a0, s0
    mv      a1, s1
    call    check_user_range
    mv      t0, a0
    li      a0, -FS_BAD_ADDRESS
    beqz    t0, 9f
    la      a0, sound_state
    mv      a1, s0
    mv      a2, s1
    call    sound_write
    j       9f
2:  la      a0, sound_state
    call    sound_queued
9:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# sys_tone (step 142): a0 = its pitch, in Hz (0: a rest), a1 = its length,
# in ms -> 0 at once, the tone queued; the kernel makes it. Or an error.
# -----------------------------------------------------------------------------
sys_tone:
    la      t0, sound_on
    ld      t0, 0(t0)
    beqz    t0, 1f
    li      t0, 20000           # From 0 to 20000 Hz, 0 to 60 s.
    bltu    t0, a0, 2f
    li      t0, 60000
    bltu    t0, a1, 2f
    mv      a2, a1
    mv      a1, a0
    la      a0, sound_state
    j       sound_play_tone
1:  li      a0, -ERR_NO_SOUND
    ret
2:  li      a0, -1
    ret

.section .rodata
msg_sound:      .asciz "Sound: virtio-sound, 44100 Hz, 16 bits, one channel\r\n"
msg_no_sound:   .asciz "Sound: none (make screen adds one)\r\n"

.section .bss
.balign 8
sound_on:       .dword 0
sound_state:    .space Sound.SIZE
