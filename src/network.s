# =============================================================================
# network.s - the network: between the kernel's assembly and its Hob parts
# =============================================================================
#
# The network card's driver is in virtio.hob, the network itself (Ethernet,
# ARP...) in net.hob. Here: their state, in the .bss; the moments the
# kernel calls them (at boot, when the PLIC says the card interrupted, the
# shell's commands). And, since step 41, the sockets' functions, for
# file.hob. (Turning interrupts off and reading the time were here too,
# until Hob could: net.hob, step 70.)
# (docs/39-network-card.md, docs/41-udp.md)
# =============================================================================

.include "riscv.inc"
.include "virtio.inc"           # NetCard.SIZE, and net.inc's Net.SIZE:
.include "net.inc"              # hobc -k writes them (step 69)

.section .text
.global net_init
.global net_irq
.global net_card_interrupt
.global net_timer
.global net_config
.global cmd_net
.global cmd_arp
.global cmd_ping
.global socket_open
.global socket_read
.global socket_write
.global socket_close
.global socket_ready
.global socket_shutdown
.global socket_accept
.global sys_hostname
.equ ERR_NO_NETWORK, 16

# -----------------------------------------------------------------------------
# net_init: look for a network card. If there's one, net_irq is its
# interrupt number, for the PLIC (plic_init).
# -----------------------------------------------------------------------------
net_init:
    addi    sp, sp, -16
    sd      ra, 8(sp)
    la      a0, card_state
    call    netcard_init        # -> its interrupt, or 0
    beqz    a0, 1f
    sd      a0, 0(sp)
    la      a0, net_state
    la      a1, card_state
    call    net_setup
    ld      a0, 0(sp)           # Ready: the PLIC can send its interrupts.
    la      t0, net_irq
    sd      a0, 0(t0)
    la      a0, net_state       # "Network: virtio-net, 52:54:..., 10.0.2.15"
    call    net_boot_message
    j       3f
1:  la      a0, msg_no_net
    call    uart_puts
3:  ld      ra, 8(sp)
    addi    sp, sp, 16
    ret

# net_card_interrupt: called by plic_handle_interrupt.
net_card_interrupt:
    la      a0, net_state
    j       net_interrupt

# net_timer: called by the timer, 10 times a second (step 126): TCP's
# segments that no program waits for, sent again if they were lost.
net_timer:
    la      t0, net_irq
    ld      t0, 0(t0)
    beqz    t0, 1f              # (No card.)
    la      a0, net_state
    j       net_tick
1:  ret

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
#   socket_ready(id) -> 1 if read (or accept) wouldn't wait  (step 85)
#   socket_shutdown(id) -> 0, or -error: FIN, but still reading  (step 86)
# -----------------------------------------------------------------------------
# net_config(info, set): net.hob's net_configure (step 125), or
# -ERR_NO_NETWORK.
# --- 47: hostname(text, length, set) (step 161) -------------------------------
# The machine's name: net.hob's net_name, once the memory is checked
# (written, to get it; read, to set it: as if written).
sys_hostname:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)
    sd      s2, 0(sp)
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    call    check_user_write
    mv      t0, a0
    li      a0, -6              # (bad memory address)
    beqz    t0, 1f
    la      a0, net_state
    mv      a1, s0
    mv      a2, s1
    mv      a3, s2
    call    net_name
1:  ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    ld      s2, 0(sp)
    addi    sp, sp, 32
    ret

net_config:
    la      t0, net_irq
    ld      t0, 0(t0)
    beqz    t0, 1f
    mv      a2, a1
    mv      a1, a0
    la      a0, net_state
    j       net_configure
1:  li      a0, -ERR_NO_NETWORK
    ret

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
    j       1f
socket_ready:
    la      t0, net_socket_ready
    j       1f
socket_shutdown:
    la      t0, net_socket_shutdown
1:  mv      a3, a2
    mv      a2, a1
    mv      a1, a0
    la      a0, net_state
    jr      t0

.section .rodata
msg_no_net:     .asciz "Network: none (QEMU needs -netdev user,id=net0 -device virtio-net-device,netdev=net0)\r\n"

.section .bss
.balign 8
net_irq:        .dword 0        # Its interrupt number (0: no network)
net_state:      .space Net.SIZE
card_state:     .space NetCard.SIZE
