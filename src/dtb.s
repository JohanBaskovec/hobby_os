# =============================================================================
# dtb.s - reading the device tree to find out how much RAM there is
# =============================================================================
#
# At boot, OpenSBI gives us (in a1) the address of a "device tree blob"
# (DTB): a binary description of the hardware. It's a tree of nodes, each
# with properties, like this (in its text form):
#
#   / {
#       #address-cells = <2>;
#       #size-cells = <2>;
#       memory@80000000 {
#           device_type = "memory";
#           reg = <0x0 0x80000000 0x0 0x8000000>;   // base, size
#       };
#       ...
#   };
#
# We look for a node whose name starts with "memory" just below the root,
# and read its "reg" property: two 64-bit numbers, the base address and the
# size of the RAM. (We assume #address-cells and #size-cells are 2, meaning
# addresses and sizes are 2 x 32 bits. That's the case on QEMU's virt board.)
#
# The binary format ("flattened device tree"):
#   - A header of 32-bit numbers. Among them, the offsets of the
#     "structure block" (the tree) and the "strings block" (property names).
#   - The structure block is a list of 32-bit tokens:
#       FDT_BEGIN_NODE  then the node's name (zero-terminated)
#       FDT_PROP        then: value length, offset of its name in the
#                       strings block, the value itself
#       FDT_END_NODE    end of the current node
#       FDT_NOP         ignore
#       FDT_END         end of the tree
#     Everything is padded to a multiple of 4 bytes.
#   - All numbers are BIG-ENDIAN (most significant byte first), while
#     RISC-V is little-endian. So we assemble them byte by byte.
# =============================================================================

.equ FDT_MAGIC,         0xd00dfeed
.equ FDT_TOTALSIZE,     4       # Header offsets
.equ FDT_OFF_STRUCT,    8
.equ FDT_OFF_STRINGS,   12

.equ FDT_BEGIN_NODE,    1       # Structure block tokens
.equ FDT_END_NODE,      2
.equ FDT_PROP,          3
.equ FDT_NOP,           4
.equ FDT_END,           9

.section .text
.global dtb_find_memory
.global dtb_total_size

# -----------------------------------------------------------------------------
# be32: read a 32-bit big-endian number.
#   a0 = its address
#   returns a0 = the number
# -----------------------------------------------------------------------------
be32:
    lbu     t0, 0(a0)           # Most significant byte first.
    lbu     t1, 1(a0)
    lbu     t2, 2(a0)
    lbu     t3, 3(a0)
    slli    t0, t0, 24
    slli    t1, t1, 16
    slli    t2, t2, 8
    or      a0, t0, t1
    or      a0, a0, t2
    or      a0, a0, t3
    ret

# -----------------------------------------------------------------------------
# be64: read a 64-bit big-endian number (two 32-bit halves, high one first).
#   a0 = its address
#   returns a0 = the number
# -----------------------------------------------------------------------------
be64:
    addi    sp, sp, -32
    sd      ra, 24(sp)
    sd      s0, 16(sp)
    sd      s1, 8(sp)

    mv      s0, a0
    call    be32                # High half
    mv      s1, a0
    addi    a0, s0, 4
    call    be32                # Low half
    slli    s1, s1, 32
    or      a0, s1, a0

    ld      ra, 24(sp)
    ld      s0, 16(sp)
    ld      s1, 8(sp)
    addi    sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# dtb_total_size: the size in bytes of the whole device tree blob.
#   a0 = address of the DTB
#   returns a0 = its size
# -----------------------------------------------------------------------------
dtb_total_size:
    addi    a0, a0, FDT_TOTALSIZE
    j       be32                # Tail call: be32 returns straight to our caller.

# -----------------------------------------------------------------------------
# dtb_find_memory: find the RAM described in the device tree.
#   a0 = address of the DTB
#   returns a0 = RAM base address, a1 = RAM size (a1 = 0 if not found)
# -----------------------------------------------------------------------------
dtb_find_memory:
    addi    sp, sp, -64
    sd      ra, 56(sp)
    sd      s0, 48(sp)
    sd      s1, 40(sp)
    sd      s2, 32(sp)
    sd      s3, 24(sp)
    sd      s4, 16(sp)
    sd      s5, 8(sp)

    mv      s0, a0              # s0 = start of the DTB
    call    be32
    li      t0, FDT_MAGIC
    bne     a0, t0, .Lnot_found # Not a device tree at all.

    addi    a0, s0, FDT_OFF_STRUCT
    call    be32
    add     s1, s0, a0          # s1 = cursor in the structure block
    addi    a0, s0, FDT_OFF_STRINGS
    call    be32
    add     s2, s0, a0          # s2 = start of the strings block
    li      s3, 0               # s3 = depth in the tree (root = 1)
    li      s4, 0               # s4 = 1 while inside a memory node

.Lnext_token:
    mv      a0, s1
    call    be32
    mv      s5, a0              # s5 = token
    addi    s1, s1, 4

    li      t0, FDT_BEGIN_NODE
    beq     s5, t0, .Lbegin_node
    li      t0, FDT_END_NODE
    beq     s5, t0, .Lend_node
    li      t0, FDT_PROP
    beq     s5, t0, .Lprop
    li      t0, FDT_NOP
    beq     s5, t0, .Lnext_token
    j       .Lnot_found         # FDT_END (or garbage): we didn't find it.

.Lbegin_node:
    addi    s3, s3, 1           # One level deeper.
    li      t0, 2               # A direct child of the root?
    bne     s3, t0, 1f
    mv      a0, s1              # Is its name "memory..."?
    la      a1, str_memory
    call    str_starts_with
    mv      s4, a0
1:  mv      a0, s1              # Skip the name: its length + the zero,
    call    str_len             # rounded up to a multiple of 4.
    addi    a0, a0, 1 + 3
    andi    a0, a0, -4          # -4 = ...11111100: clears the low 2 bits.
    add     s1, s1, a0
    j       .Lnext_token

.Lend_node:
    li      s4, 0               # Leaving a node: no longer in a memory node.
    addi    s3, s3, -1
    j       .Lnext_token

.Lprop:
    beqz    s4, .Lskip_prop     # Only memory nodes interest us.
    addi    a0, s1, 4
    call    be32                # a0 = offset of the property's name
    add     a0, s2, a0          # a0 = the name, in the strings block
    la      a1, str_reg
    call    str_equal
    beqz    a0, .Lskip_prop

    addi    a0, s1, 8           # Found "reg": the value starts after
    call    be64                # length and name offset.
    mv      s5, a0              # s5 = base address
    addi    a0, s1, 16
    call    be64
    mv      a1, a0              # a1 = size
    mv      a0, s5              # a0 = base address
    j       .Ldone

.Lskip_prop:
    mv      a0, s1
    call    be32                # a0 = length of the value
    addi    a0, a0, 3
    andi    a0, a0, -4          # Rounded up to a multiple of 4
    addi    s1, s1, 8           # Skip length and name offset...
    add     s1, s1, a0          # ...and the value.
    j       .Lnext_token

.Lnot_found:
    li      a0, 0
    li      a1, 0

.Ldone:
    ld      ra, 56(sp)
    ld      s0, 48(sp)
    ld      s1, 40(sp)
    ld      s2, 32(sp)
    ld      s3, 24(sp)
    ld      s4, 16(sp)
    ld      s5, 8(sp)
    addi    sp, sp, 64
    ret

.section .rodata
str_memory: .asciz "memory"
str_reg:    .asciz "reg"
