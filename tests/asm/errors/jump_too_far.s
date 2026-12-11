loop:
    j       loop
    .space  0x100000 - 8        # j and jal reach 1 MiB away, not further.
    beqz    a0, loop            # A branch reaches as far: bnez a0, 8; then
    j       loop                # jal zero, loop (docs/27-compressed.md).
