# tie.s - ties: a branch that's right both as c.beqz and as beq (see
# insn_size in user/asm.hob). Which one GNU as picks depends on its first
# guess, which depends on where its fragments start: in each file here, a
# different thing starts one between the branch and its label.
# with: tie_call.s tie_jal.s tie_space.s tie_none.s tie_j.s

    .space  508                 # the beqz at 508
    beqz    a0, 1f              # 252 bytes before 1: a tie (see tie.s)
    la      a0, 1f              # la: a fragment starts after its auipc
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .dword  0x0000001300000013
    .word   0x00000013
1:  ret
