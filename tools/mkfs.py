#!/usr/bin/env python3
"""mkfs.py - create a HobbyFS disk image, and copy files onto it.

This runs on your computer, not in hobby_os. It's how files get onto the
OS's disk in the first place.

    python3 tools/mkfs.py disk.img [files to copy...]

HobbyFS layout (one block = one 512-byte sector, all numbers little-endian):

    block 0          superblock: magic "HOBBYFS", then the layout below
    blocks 1-16      FAT: one 16-bit entry per block of the disk
                         0      = the block is free
                         0xFFFF = last block of a file (or reserved)
                         n      = the file continues in block n
    blocks 17-20     directory: 64 entries of 32 bytes
                         name (24 bytes, zero-terminated, so 23 chars max)
                         first block (32 bits, 0 for an empty file)
                         size in bytes (32 bits)
                     an entry whose name starts with a 0 byte is free
    blocks 21-4095   file contents
"""

import os
import struct
import sys

BLOCK_SIZE = 512
BLOCK_COUNT = 4096                                  # 2 MiB disk
FAT_START = 1
FAT_BLOCKS = BLOCK_COUNT * 2 // BLOCK_SIZE          # 16
DIR_START = FAT_START + FAT_BLOCKS                  # 17
DIR_BLOCKS = 4
DATA_START = DIR_START + DIR_BLOCKS                 # 21
ENTRY_SIZE = 32
NAME_MAX = 23
END_OF_CHAIN = 0xFFFF


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    image_path, files = sys.argv[1], sys.argv[2:]

    image = bytearray(BLOCK_COUNT * BLOCK_SIZE)
    fat = [0] * BLOCK_COUNT
    for block in range(DATA_START):                 # Superblock, FAT and
        fat[block] = END_OF_CHAIN                   # directory: never free.
    entries = []
    next_free = DATA_START

    for path in files:
        name = os.path.basename(path).encode()
        if len(name) > NAME_MAX:
            sys.exit(f"{path}: name longer than {NAME_MAX} characters")
        if len(entries) == DIR_BLOCKS * BLOCK_SIZE // ENTRY_SIZE:
            sys.exit("too many files")
        data = open(path, "rb").read()
        count = (len(data) + BLOCK_SIZE - 1) // BLOCK_SIZE
        if next_free + count > BLOCK_COUNT:
            sys.exit("disk full")
        blocks = list(range(next_free, next_free + count))
        next_free += count
        for i, block in enumerate(blocks):          # Chain the blocks.
            fat[block] = blocks[i + 1] if i + 1 < count else END_OF_CHAIN
            chunk = data[i * BLOCK_SIZE:(i + 1) * BLOCK_SIZE]
            image[block * BLOCK_SIZE:block * BLOCK_SIZE + len(chunk)] = chunk
        entries.append((name, blocks[0] if blocks else 0, len(data)))

    struct.pack_into("<8sIIIIII", image, 0, b"HOBBYFS", BLOCK_COUNT,
                     FAT_START, FAT_BLOCKS, DIR_START, DIR_BLOCKS, DATA_START)
    struct.pack_into(f"<{BLOCK_COUNT}H", image, FAT_START * BLOCK_SIZE, *fat)
    for i, (name, first, size) in enumerate(entries):
        struct.pack_into("<24sII", image, DIR_START * BLOCK_SIZE + i * ENTRY_SIZE,
                         name, first, size)

    with open(image_path, "wb") as f:
        f.write(image)
    print(f"{image_path}: HobbyFS, {BLOCK_COUNT} blocks, {len(entries)} files, "
          f"{BLOCK_COUNT - next_free} blocks free")


if __name__ == "__main__":
    main()
