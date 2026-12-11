#!/usr/bin/env python3
"""mkfs.py - create a HobbyFS disk image, or copy files onto one.

This runs on your computer, not in hobby_os. It's how files get onto the
OS's disk in the first place.

    python3 tools/mkfs.py disk.img [files...]        add or replace files
    python3 tools/mkfs.py --new disk.img [files...]  start from an empty disk
    python3 tools/mkfs.py --get disk.img name dest   copy a file OUT of it
    python3 tools/mkfs.py disk.img [files...] --if-missing [files...]

Without --new, an existing image is updated: each file given replaces the
file of the same name (if any), and every other file is kept. If the image
doesn't exist yet, it's created. The files after --if-missing are added
only if the disk has no file of their name: the Makefile adds the kernel so,
for the boot loader, without replacing one that hobby_os assembled.

HobbyFS layout (one block = one 512-byte sector, all numbers little-endian):

    block 0          superblock: magic "HOBBYFS", then the layout below
    blocks 1-16      FAT: one 16-bit entry per block of the disk
                         0      = the block is free
                         0xFFFF = last block of a file (or reserved)
                         n      = the file continues in block n
    blocks 17-24     directory: 128 entries of 32 bytes
                         name (24 bytes, zero-terminated, so 23 chars max)
                         first block (32 bits, 0 for an empty file)
                         size in bytes (32 bits)
                     an entry whose name starts with a 0 byte is free
    blocks 25-4095   file contents
"""

import os
import struct
import sys

BLOCK_SIZE = 512
BLOCK_COUNT = 4096                                  # 2 MiB disk
FAT_START = 1
FAT_BLOCKS = BLOCK_COUNT * 2 // BLOCK_SIZE          # 16
DIR_START = FAT_START + FAT_BLOCKS                  # 17
DIR_BLOCKS = 8
DATA_START = DIR_START + DIR_BLOCKS                 # 25
ENTRY_SIZE = 32
NAME_MAX = 23
END_OF_CHAIN = 0xFFFF


ENTRIES = DIR_BLOCKS * BLOCK_SIZE // ENTRY_SIZE      # 128


def empty_image():
    image = bytearray(BLOCK_COUNT * BLOCK_SIZE)
    fat = [0] * BLOCK_COUNT
    for block in range(DATA_START):                 # Superblock, FAT and
        fat[block] = END_OF_CHAIN                   # directory: never free.
    entries = [None] * ENTRIES
    return image, fat, entries


def load_image(path):
    image = bytearray(open(path, "rb").read())
    magic, count, *_ = struct.unpack_from("<8sIIIIII", image, 0)
    if magic != b"HOBBYFS\0" or count != BLOCK_COUNT:
        sys.exit(f"{path} isn't a HobbyFS disk made by this tool "
                 "(use --new to start over)")
    fat = list(struct.unpack_from(f"<{BLOCK_COUNT}H", image,
                                  FAT_START * BLOCK_SIZE))
    entries = []
    for i in range(ENTRIES):
        name, first, size = struct.unpack_from(
            "<24sII", image, DIR_START * BLOCK_SIZE + i * ENTRY_SIZE)
        name = name.split(b"\0")[0]
        entries.append((name, first, size) if name else None)
    return image, fat, entries


def delete(fat, entries, name):
    for i, entry in enumerate(entries):
        if entry and entry[0] == name:
            block = entry[1]
            while DATA_START <= block < BLOCK_COUNT:  # Free the chain.
                next_block = fat[block]
                fat[block] = 0
                block = next_block
            entries[i] = None


def add(image, fat, entries, path):
    name = os.path.basename(path).encode()
    if not 0 < len(name) <= NAME_MAX:
        sys.exit(f"{path}: name longer than {NAME_MAX} characters")
    data = open(path, "rb").read()
    delete(fat, entries, name)
    if None not in entries:
        sys.exit("too many files")
    count = (len(data) + BLOCK_SIZE - 1) // BLOCK_SIZE
    free = [b for b in range(DATA_START, BLOCK_COUNT) if fat[b] == 0]
    if count > len(free):
        sys.exit("disk full")
    blocks = free[:count]
    for i, block in enumerate(blocks):              # Chain the blocks.
        fat[block] = blocks[i + 1] if i + 1 < count else END_OF_CHAIN
        chunk = data[i * BLOCK_SIZE:(i + 1) * BLOCK_SIZE]
        image[block * BLOCK_SIZE:(block + 1) * BLOCK_SIZE] = \
            chunk.ljust(BLOCK_SIZE, b"\0")
    entries[entries.index(None)] = (name, blocks[0] if blocks else 0, len(data))
    return name.decode()


def get(image_path, name, dest):
    """Copy the file called name out of the image, into dest: for example a
    program compiled inside hobby_os, to disassemble it on your computer."""
    image, fat, entries = load_image(image_path)
    for entry in entries:
        if entry and entry[0] == name.encode():
            _, block, size = entry
            data = bytearray()
            while len(data) < size:           # Follow the chain.
                data += image[block * BLOCK_SIZE:(block + 1) * BLOCK_SIZE]
                block = fat[block]
            with open(dest, "wb") as f:
                f.write(data[:size])
            return
    sys.exit(f"{image_path}: no file called {name}")


def main():
    args = sys.argv[1:]
    if args[:1] == ["--get"] and len(args) == 4:
        return get(*args[1:])
    new = "--new" in args
    args = [a for a in args if a != "--new"]
    missing = []
    if "--if-missing" in args:
        i = args.index("--if-missing")
        args, missing = args[:i], args[i + 1:]
    if not args:
        sys.exit(__doc__)
    image_path, files = args[0], args[1:]

    if new or not os.path.exists(image_path):
        image, fat, entries = empty_image()
    else:
        image, fat, entries = load_image(image_path)

    added = [add(image, fat, entries, path) for path in files]
    names = [e[0] for e in entries if e]
    added += [add(image, fat, entries, path) for path in missing
              if os.path.basename(path).encode() not in names]

    struct.pack_into("<8sIIIIII", image, 0, b"HOBBYFS", BLOCK_COUNT,
                     FAT_START, FAT_BLOCKS, DIR_START, DIR_BLOCKS, DATA_START)
    struct.pack_into(f"<{BLOCK_COUNT}H", image, FAT_START * BLOCK_SIZE, *fat)
    for i, entry in enumerate(entries):
        name, first, size = entry or (b"", 0, 0)
        struct.pack_into("<24sII", image, DIR_START * BLOCK_SIZE + i * ENTRY_SIZE,
                         name, first, size)

    with open(image_path, "wb") as f:
        f.write(image)
    used = sum(1 for e in entries if e)
    free = sum(1 for b in range(DATA_START, BLOCK_COUNT) if fat[b] == 0)
    print(f"{image_path}: HobbyFS, {used} files, {free} blocks free"
          + (f" (wrote: {', '.join(added)})" if added else ""))


if __name__ == "__main__":
    main()
