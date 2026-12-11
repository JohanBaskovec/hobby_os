#!/usr/bin/env python3
"""mkfs.py - create a HobbyFS disk image, or copy files onto one.

This runs on your computer, not in hobby_os. It's how files get onto the
OS's disk in the first place.

    python3 tools/mkfs.py disk.img [files...]        add or replace files
    python3 tools/mkfs.py --new disk.img [files...]  start from an empty disk
    python3 tools/mkfs.py --get disk.img path dest   copy a file OUT of it
    python3 tools/mkfs.py disk.img [files...] --if-missing [files...]

Without --new, an existing image is updated: each file given replaces the
file of the same name (if any), and every other file is kept. If the image
doesn't exist yet, it's created. The files after --if-missing are added
only if the disk has no file of their name: the Makefile adds the kernel so,
for the boot loader, without replacing one that hobby_os assembled.

A file goes in the root folder, under its own name (user/edit.hob ->
edit.hob), unless it's given as PATH=FILE: then it goes at PATH, a path on
the disk, and the folders on the way are created ("src/boot.s=src/boot.s").
--get takes a path on the disk too.

HobbyFS layout (one block = one 512-byte sector, all numbers little-endian):

    block 0          superblock: magic "HOBBYFS", then the layout below
    blocks 1-16      FAT: one 16-bit entry per block of the disk
                         0      = the block is free
                         0xFFFF = last block of a file (or reserved)
                         n      = the file continues in block n
    blocks 17-24     the root folder: 128 entries of 32 bytes
                         name (24 bytes, zero-terminated, so 23 chars max)
                         first block (16 bits, 0 for an empty file)
                         type (8 bits): 0 = file, 1 = folder; then 8 bits, 0
                         size in bytes (32 bits; 0 for a folder)
                     an entry whose name starts with a 0 byte is free
    blocks 25-4095   file contents, and the other folders: chains of
                     blocks of entries like the root's (see src/fs.s)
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
ENTRY = "<24sHBxI"          # name, first block, type, (unused), size
PER_BLOCK = BLOCK_SIZE // ENTRY_SIZE                # 16
NAME_MAX = 23
END_OF_CHAIN = 0xFFFF
FILE, FOLDER = 0, 1
ROOT = DIR_START            # A folder is known by its first block.


class Disk:
    def __init__(self, path=None):
        if path is None:                            # An empty disk.
            self.image = bytearray(BLOCK_COUNT * BLOCK_SIZE)
            self.fat = [0] * BLOCK_COUNT
            for block in range(DATA_START):         # Superblock, FAT and
                self.fat[block] = END_OF_CHAIN      # root: never free.
            return
        self.image = bytearray(open(path, "rb").read())
        magic, count, *_ = struct.unpack_from("<8sIIIIII", self.image, 0)
        if magic != b"HOBBYFS\0" or count != BLOCK_COUNT:
            sys.exit(f"{path} isn't a HobbyFS disk made by this tool "
                     "(use --new to start over)")
        self.fat = list(struct.unpack_from(f"<{BLOCK_COUNT}H", self.image,
                                           FAT_START * BLOCK_SIZE))

    def save(self, path):
        struct.pack_into("<8sIIIIII", self.image, 0, b"HOBBYFS", BLOCK_COUNT,
                         FAT_START, FAT_BLOCKS, DIR_START, DIR_BLOCKS, DATA_START)
        struct.pack_into(f"<{BLOCK_COUNT}H", self.image, FAT_START * BLOCK_SIZE,
                         *self.fat)
        with open(path, "wb") as f:
            f.write(self.image)

    def chain(self, block):
        """The blocks of a chain, from its first one."""
        blocks = []
        while DATA_START <= block < BLOCK_COUNT and len(blocks) < BLOCK_COUNT:
            blocks.append(block)
            block = self.fat[block]
        return blocks

    def folder_blocks(self, folder):
        if folder == ROOT:
            return list(range(DIR_START, DIR_START + DIR_BLOCKS))
        return self.chain(folder)

    def entries(self, folder):
        """(block, slot, name, first, type, size) for each used entry."""
        for block in self.folder_blocks(folder):
            for slot in range(PER_BLOCK):
                name, first, kind, size = struct.unpack_from(
                    ENTRY, self.image, block * BLOCK_SIZE + slot * ENTRY_SIZE)
                name = name.split(b"\0")[0]
                if name:
                    yield block, slot, name.decode(), first, kind, size

    def set_entry(self, block, slot, name, first, kind, size):
        struct.pack_into(ENTRY, self.image, block * BLOCK_SIZE + slot * ENTRY_SIZE,
                         name.encode(), first, kind, size)

    def find(self, folder, name):
        for entry in self.entries(folder):
            if entry[2] == name:
                return entry
        return None

    def alloc(self, count):
        free = [b for b in range(DATA_START, BLOCK_COUNT) if self.fat[b] == 0]
        if count > len(free):
            sys.exit("disk full")
        blocks = free[:count]
        for i, block in enumerate(blocks):          # Chain the blocks.
            self.fat[block] = blocks[i + 1] if i + 1 < count else END_OF_CHAIN
        return blocks

    def free_slot(self, folder):
        for block in self.folder_blocks(folder):
            for slot in range(PER_BLOCK):
                offset = block * BLOCK_SIZE + slot * ENTRY_SIZE
                if self.image[offset] == 0:
                    return block, slot
        if folder == ROOT:
            sys.exit("the root folder is full")
        new = self.alloc(1)[0]                      # The folder grows.
        self.fat[self.folder_blocks(folder)[-1]] = new
        self.image[new * BLOCK_SIZE:(new + 1) * BLOCK_SIZE] = bytes(BLOCK_SIZE)
        return new, 0

    def folder(self, path, create=False):
        """The folder a path names ("src/user", "" for the root)."""
        folder = ROOT
        for name in [n for n in path.split("/") if n]:
            entry = self.find(folder, name)
            if entry is None and create:
                check_name(name)
                block = self.alloc(1)[0]
                self.image[block * BLOCK_SIZE:(block + 1) * BLOCK_SIZE] = bytes(BLOCK_SIZE)
                self.set_entry(*self.free_slot(folder), name, block, FOLDER, 0)
                entry = self.find(folder, name)
            if entry is None or entry[4] != FOLDER:
                sys.exit(f"{path}: no such folder")
            folder = entry[3]
        return folder

    def lookup(self, path):
        folder_path, _, name = path.rstrip("/").rpartition("/")
        return self.find(self.folder(folder_path), name)

    def add(self, path, data):
        folder_path, _, name = path.rpartition("/")
        check_name(name)
        folder = self.folder(folder_path, create=True)
        old = self.find(folder, name)
        if old:                                     # Replace it.
            if old[4] == FOLDER:
                sys.exit(f"{path} is a folder")
            for block in self.chain(old[3]):
                self.fat[block] = 0
            self.set_entry(old[0], old[1], "", 0, 0, 0)
        count = (len(data) + BLOCK_SIZE - 1) // BLOCK_SIZE
        blocks = self.alloc(count)
        for i, block in enumerate(blocks):
            chunk = data[i * BLOCK_SIZE:(i + 1) * BLOCK_SIZE]
            self.image[block * BLOCK_SIZE:(block + 1) * BLOCK_SIZE] = \
                chunk.ljust(BLOCK_SIZE, b"\0")
        self.set_entry(*self.free_slot(folder), name, blocks[0] if blocks else 0,
                       FILE, len(data))

    def get(self, path):
        entry = self.lookup(path)
        if entry is None or entry[4] != FILE:
            return None
        data = b"".join(self.image[b * BLOCK_SIZE:(b + 1) * BLOCK_SIZE]
                        for b in self.chain(entry[3]))
        return data[:entry[5]]

    def count_files(self, folder=ROOT):
        n = 0
        for entry in self.entries(folder):
            n += self.count_files(entry[3]) if entry[4] == FOLDER else 1
        return n


def check_name(name):
    if not 0 < len(name.encode()) <= NAME_MAX:
        sys.exit(f"{name}: a name has 1 to {NAME_MAX} characters")


def where(arg):
    """A file to add: (its path on the disk, the file on this computer)."""
    if "=" in arg:
        path, _, local = arg.partition("=")
        return path.strip("/"), local
    return os.path.basename(arg), arg


def main():
    args = sys.argv[1:]
    if args[:1] == ["--get"] and len(args) == 4:
        data = Disk(args[1]).get(args[2])
        if data is None:
            sys.exit(f"{args[1]}: no file called {args[2]}")
        with open(args[3], "wb") as f:
            f.write(data)
        return
    new = "--new" in args
    args = [a for a in args if a != "--new"]
    missing = []
    if "--if-missing" in args:
        i = args.index("--if-missing")
        args, missing = args[:i], args[i + 1:]
    if not args:
        sys.exit(__doc__)
    image_path, files = args[0], args[1:]

    disk = Disk() if new or not os.path.exists(image_path) else Disk(image_path)
    added = []
    for path, local in map(where, files):
        disk.add(path, open(local, "rb").read())
        added.append(path)
    for path, local in map(where, missing):
        if disk.lookup(path) is None:
            disk.add(path, open(local, "rb").read())
            added.append(path)
    disk.save(image_path)

    free = sum(1 for b in range(DATA_START, BLOCK_COUNT) if disk.fat[b] == 0)
    print(f"{image_path}: HobbyFS, {disk.count_files()} files, {free} blocks free"
          + (f" (wrote: {', '.join(added)})" if added else ""))


if __name__ == "__main__":
    main()
