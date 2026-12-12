# =============================================================================
# network.s - the network: between the kernel's assembly and its Hob parts
# =============================================================================
#
# The network card's driver is in virtio.hob, the network itself (Ethernet,
# ARP...) in net.hob. Here: their state, in the .bss; the moments the
# kernel calls them (at boot, when the PLIC says the card interrupted, the
# shell's commands); and two things Hob can't do: turn interrupts off, and
# read the time. And, since step 41, the sockets' functions, for file.hob.
# (docs/39-network-card.md, docs/41-udp.md)
# =============================================================================

.include "riscv.inc"

.equ CARD_ROOM,     40960       # Room for virtio.hob's NetCard
.equ NET_ROOM,      49152       # Room for net.hob's Net (its sockets)

.section .text
.global net_init
.global net_irq
.global net_card_interrupt
.global interrupts_off
.global interrupts_restore
.global time_ms
.global time_us
.global cmd_net
.global cmd_arp
.global cmd_ping
.global socket_open
.global socket_read
.global socket_write
.global socket_close
.global socket_accept
.equ ERR_NO_NETWORK, 16

# -----------------------------------------------------------------------------
# net_init: look for a network card. If there's one, net_irq is its
# interrupt number, for the PLIC (plic_init).
# -----------------------------------------------------------------------------
net_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, card_state
    li      a1, CARD_ROOM
    call    netcard_init        # -> its interrupt, or 0
    beqz    a0, 1f
    mv      a2, a0
    la      t0, net_irq         # (Not yet: if net_setup fails, there's
    sd      zero, 0(t0)         # no network.)
    la      a0, net_state
    li      a1, NET_ROOM
    sd      a2, 0(sp)
    la      a2, card_state
    call    net_setup
    ld      a2, 0(sp)
    beqz    a0, 2f
    la      t0, net_irq
    sd      a2, 0(t0)
    la      a0, net_state       # "Network: virtio-net, 52:54:..., 10.0.2.15"
    call    net_boot_message
    j       3f
2:  la      a0, msg_net_room
    call    panic
1:  la      a0, msg_no_net
    call    uart_puts
3:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# net_card_interrupt: called by plic_handle_interrupt.
net_card_interrupt:
    la      a0, net_state
    j       net_interrupt

# interrupts_off: -> a0 = the old state (SSTATUS_SIE or 0), for
# interrupts_restore.
interrupts_off:
    li      t0, SSTATUS_SIE
    csrrc   a0, sstatus, t0
    and     a0, a0, t0
    ret

# interrupts_restore: a0 = what interrupts_off returned.
interrupts_restore:
    csrs    sstatus, a0
    ret

# time_ms: -> a0 = milliseconds since boot (the time counter counts 10,000
# times a millisecond on QEMU's virt board).
time_ms:
    rdtime  a0
    li      t0, 10000
    divu    a0, a0, t0
    ret

# time_us: -> a0 = microseconds since boot (step 40: ping's times).
time_us:
    rdtime  a0
    li      t0, 10
    divu    a0, a0, t0
    ret

# The shell's commands: a0 = their arguments.
cmd_net:
    mv      a1, a0
    la      a0, net_state
    la      t0, net_irq
    ld      t0, 0(t0)
    bnez    t0, net_command
    la      a0, msg_no_net
    j       uart_puts

cmd_arp:
    mv      a1, a0
    la      a0, net_state
    la      t0, net_irq
    ld      t0, 0(t0)
    bnez    t0, arp_command
    la      a0, msg_no_net
    j       uart_puts

cmd_ping:
    mv      a1, a0
    la      a0, net_state
    la      t0, net_irq
    ld      t0, 0(t0)
    bnez    t0, ping_command
    la      a0, msg_no_net
    j       uart_puts

# -----------------------------------------------------------------------------
# The sockets (step 41), for file.hob: net.hob's functions, with net_state
# first. Without a network, opening one fails: -ERR_NO_NETWORK.
#   socket_open(protocol, ip, port, local_port) -> its number, or -error
#   socket_read(id, buf, length), socket_write(id, data, length)
#                                               -> bytes, or -error
#   socket_close(id)
#   socket_accept(id) -> a new socket's number, or -error  (step 42)
# -----------------------------------------------------------------------------
socket_open:
    la      t0, net_irq
    ld      t0, 0(t0)
    beqz    t0, 1f
    mv      a4, a3
    mv      a3, a2
    mv      a2, a1
    mv      a1, a0
    la      a0, net_state
    j       net_socket_open
1:  li      a0, -ERR_NO_NETWORK
    ret

socket_read:
    la      t0, net_socket_read
    j       1f
socket_write:
    la      t0, net_socket_write
    j       1f
socket_close:
    la      t0, net_socket_close
    j       1f
socket_accept:
    la      t0, net_socket_accept
1:  mv      a3, a2
    mv      a2, a1
    mv      a1, a0
    la      a0, net_state
    jr      t0

.section .rodata
msg_no_net:     .asciz "Network: none (QEMU needs -netdev user,id=net0 -device virtio-net-device,netdev=net0)\r\n"
msg_net_room:   .asciz "network.s: NET_ROOM is too small for net.hob's Net"

.section .bss
.balign 8
net_irq:        .dword 0        # Its interrupt number (0: no network)
net_state:      .space NET_ROOM
card_state:     .space CARD_ROOM
