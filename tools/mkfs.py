#!/usr/bin/env python3
"""mkfs.py - create a HobbyFS disk image, or copy files onto one.

This runs on your computer, not in hobby_os. It's how files get onto the
OS's disk in the first place.

    python3 tools/mkfs.py disk.img [files...]        add or replace files
    python3 tools/mkfs.py --new disk.img [files...]  start from an empty disk
    python3 tools/mkfs.py --get disk.img path dest   copy a file OUT of it
    python3 tools/mkfs.py disk.img [files...] --if-missing [files...]
    python3 tools/mkfs.py --new --old-layout disk.img [files...]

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

    block 0          superblock: magic "HOBBYFS2", then the layout below
    blocks 1-256     FAT: one 16-bit entry per block of the disk
                         0      = the block is free
                         0xFFFF = last block of a file (or reserved)
                         n      = the file continues in block n
    blocks 257-320   the root folder: 512 entries of 64 bytes (256 until
                     step 162)
                         name (48 bytes, zero-terminated, so 47 chars max)
                         first block (16 bits, 0 for an empty file)
                         type (8 bits): 0 = file, 1 = folder; then 8 bits, 0
                         size in bytes (32 bits; 0 for a folder)
                         when it was changed (64 bits, step 138): seconds
                         since 1970, UTC; 0 if it isn't known. A file added
                         gets the time of the file it's copied from
                     an entry whose name starts with a 0 byte is free
    blocks 321-595   the journal (step 54): a header of 3 blocks (how
                     many blocks, and where each goes: 32-bit numbers),
                     then 272 blocks. (The header has room for a number
                     for each block of the journal, and the count: 1
                     block for the journals of 81 blocks before step 165.)
    blocks 596-65534 file contents, and the other folders: chains of
                     blocks of entries like the root's (see src/fs.s)

The superblock: "HOBBYFS2", then 32-bit numbers: the number of blocks,
the FAT's first block and its size, the root's, the first block for
contents, the journal's first block and its size (0: no journal).

Until step 137 an entry was 32 bytes, its name 24 (23 characters), and
the magic "HOBBYFS\0": the OLD FORMAT. The old layout (--old-layout) is
always of the old format.

The disk is 32 MiB since step 165, less a block: 65535 blocks, as many as
16-bit FAT entries can number, 0xFFFF being the end of a chain. (8 MiB
from step 122: a FAT of 64 blocks, the root at 65, a journal of 81
blocks from 129, or from 97 until step 162; 4 MiB from step 44: a FAT of 32 blocks,
the root at 33-48, a journal of 65 blocks; 2 MiB before, with a root of
128 entries: blocks 1-16, 17-24, 25-4095), with a journal since step 54. The kernel
and the boot loader read the layout from the superblock, so they read
all of them. Given a disk of an older layout, this makes a new one, with
the same files and folders. Given a disk whose journal holds a change
(the power went out while hobby_os wrote it), it finishes the change
first, as hobby_os would when booting.

--old-layout makes a new disk of the old layout: for seed/kernel, which
the build boots first (tools/hobbuild.py, tools/asmbuild.py). It comes from
step 26, and doesn't have room for a FAT of 32 blocks.
"""

import os
import struct
import time
import sys

BLOCK_SIZE = 512
BLOCK_COUNT = 65535                                 # 32 MiB disk, less a block
FAT_START = 1
FAT_BLOCKS = -(-BLOCK_COUNT * 2 // BLOCK_SIZE)      # 256
DIR_START = FAT_START + FAT_BLOCKS                  # 257
DIR_BLOCKS = 64                                     # 512 entries of 64
LOG_START = DIR_START + DIR_BLOCKS                  # 321: the journal
LOG_BLOCKS = 275                                    # its header, 272 blocks
DATA_START = LOG_START + LOG_BLOCKS                 # 596
LAYOUT = (BLOCK_COUNT, FAT_START, FAT_BLOCKS, DIR_START, DIR_BLOCKS, DATA_START,
          LOG_START, LOG_BLOCKS)
OLD_LAYOUT = (4096, 1, 16, 17, 8, 25, 0, 0)         # 2 MiB, until step 44
SUPER = "<8s8I"                                     # The superblock
MAGIC = b"HOBBYFS2"                                 # Since step 137,
ENTRY_SIZE = 64                                     # entries of 64 bytes:
ENTRY = "<48sHBxIQ"         # name, first block, type, (unused), size, (time)
NAME_MAX = 47
E_FIRST, E_TYPE, E_SIZE = 48, 50, 52                # (for the tests)
OLD_MAGIC = b"HOBBYFS\0"                            # Before: 32 bytes.
OLD_ENTRY_SIZE = 32
OLD_ENTRY = "<24sHBxI"
OLD_NAME_MAX = 23
END_OF_CHAIN = 0xFFFF
FILE, FOLDER = 0, 1


def log_head(log_blocks):
    """The journal's header, in blocks: room for a 32-bit number for each
    of its blocks, and the count (src/journal.hob's journal_head)."""
    return -(-(log_blocks + 1) * 4 // BLOCK_SIZE)


class Disk:
    def __init__(self, path=None, layout=LAYOUT, wide=None):
        if path is None:                            # An empty disk: of the
            if wide is None:                        # old format if it's of
                wide = layout != OLD_LAYOUT         # the old layout.
            self.use_layout(layout, wide)
            self.image = bytearray(self.count * BLOCK_SIZE)
            self.fat = [0] * self.count
            for block in range(self.data_start):    # Superblock, FAT, root
                self.fat[block] = END_OF_CHAIN      # and journal: never free.
            return
        self.image = bytearray(open(path, "rb").read())
        magic, *layout = struct.unpack_from(SUPER, self.image, 0)
        count, fat_start, fat_blocks, dir_start, dir_blocks, data_start, log_start, log_blocks \
            = layout
        if (magic not in (MAGIC, OLD_MAGIC) or len(self.image) != count * BLOCK_SIZE
                or fat_blocks * BLOCK_SIZE // 2 < count
                or not fat_start < dir_start < data_start <= count):
            sys.exit(f"{path} isn't a HobbyFS disk made by this tool "
                     "(use --new to start over)")
        self.use_layout(layout, magic == MAGIC)
        if log_blocks:
            self.replay(path)
        self.fat = list(struct.unpack_from(f"<{count}H", self.image,
                                           fat_start * BLOCK_SIZE))

    def use_layout(self, layout, wide):
        (self.count, self.fat_start, self.fat_blocks, self.dir_start, self.dir_blocks,
         self.data_start, self.log_start, self.log_blocks) = self.layout = tuple(layout)
        self.root = self.dir_start          # A folder is known by its first block.
        self.wide = wide                    # Entries of 64 bytes, or 32 (old)
        self.entry_size = ENTRY_SIZE if wide else OLD_ENTRY_SIZE
        self.entry_format = ENTRY if wide else OLD_ENTRY
        self.name_max = NAME_MAX if wide else OLD_NAME_MAX
        self.per_block = BLOCK_SIZE // self.entry_size

    def replay(self, path):
        """A change in the journal (src/journal.hob): put its blocks in their
        places, as hobby_os does when it boots, and clear the header."""
        header = self.log_start * BLOCK_SIZE
        head = log_head(self.log_blocks)            # (Its blocks: 1 or 3.)
        n = struct.unpack_from("<I", self.image, header)[0]
        if n == 0:
            return
        if n > self.log_blocks - head:
            sys.exit(f"{path}: its journal's header makes no sense")
        targets = struct.unpack_from(f"<{n}I", self.image, header + 4)
        for i, target in enumerate(targets):
            at = (self.log_start + head + i) * BLOCK_SIZE
            self.image[target * BLOCK_SIZE:(target + 1) * BLOCK_SIZE] = \
                self.image[at:at + BLOCK_SIZE]
        struct.pack_into("<I", self.image, header, 0)
        print(f"{path}: a change the power cut, finished from the journal ({n} blocks)")

    def save(self, path):
        struct.pack_into(SUPER, self.image, 0, MAGIC if self.wide else OLD_MAGIC, *self.layout)
        struct.pack_into(f"<{self.count}H", self.image,
                         self.fat_start * BLOCK_SIZE, *self.fat)
        with open(path, "wb") as f:
            f.write(self.image)

    def upgraded(self):
        """This disk, if its layout is today's; or else a new disk, with the
        same files and folders."""
        if self.layout == LAYOUT and self.wide:
            return self
        new = Disk()

        def copy(folder, path):
            for _, _, name, first, kind, size, when in self.entries(folder):
                if kind == FOLDER:
                    new.folder(path + name, create=True, when=when)
                    copy(first, path + name + "/")
                else:
                    new.add(path + name, self.get(path + name), when)
        copy(self.root, "")
        return new

    def chain(self, block):
        """The blocks of a chain, from its first one."""
        blocks = []
        while self.data_start <= block < self.count and len(blocks) < self.count:
            blocks.append(block)
            block = self.fat[block]
        return blocks

    def folder_blocks(self, folder):
        if folder == self.root:
            return list(range(self.dir_start, self.dir_start + self.dir_blocks))
        return self.chain(folder)

    def entries(self, folder):
        """(block, slot, name, first, type, size, time) for each used entry.
        The time: when it was changed, in seconds since 1970 (step 138); 0
        if it isn't known (always, on the old format)."""
        for block in self.folder_blocks(folder):
            for slot in range(self.per_block):
                name, first, kind, size, *when = struct.unpack_from(
                    self.entry_format, self.image,
                    block * BLOCK_SIZE + slot * self.entry_size)
                name = name.split(b"\0")[0]
                if name:
                    yield block, slot, name.decode(), first, kind & 15, size, (when or [0])[0]

    def set_entry(self, block, slot, name, first, kind, size, when=0):
        struct.pack_into(self.entry_format, self.image,
                         block * BLOCK_SIZE + slot * self.entry_size,
                         name.encode(), first, kind, size, *([when] if self.wide else []))

    def find(self, folder, name):
        for entry in self.entries(folder):
            if entry[2] == name:
                return entry
        return None

    def alloc(self, count):
        free = [b for b in range(self.data_start, self.count) if self.fat[b] == 0]
        if count > len(free):
            sys.exit("disk full")
        blocks = free[:count]
        for i, block in enumerate(blocks):          # Chain the blocks.
            self.fat[block] = blocks[i + 1] if i + 1 < count else END_OF_CHAIN
        return blocks

    def free_slot(self, folder):
        for block in self.folder_blocks(folder):
            for slot in range(self.per_block):
                offset = block * BLOCK_SIZE + slot * self.entry_size
                if self.image[offset] == 0:
                    return block, slot
        if folder == self.root:
            sys.exit("the root folder is full")
        new = self.alloc(1)[0]                      # The folder grows.
        self.fat[self.folder_blocks(folder)[-1]] = new
        self.image[new * BLOCK_SIZE:(new + 1) * BLOCK_SIZE] = bytes(BLOCK_SIZE)
        return new, 0

    def folder(self, path, create=False, when=None):
        """The folder a path names ("src/user", "" for the root). With
        create, the folders missing are made: changed now, or when."""
        folder = self.root
        for name in [n for n in path.split("/") if n]:
            entry = self.find(folder, name)
            if entry is None and create:
                self.check_name(name)
                block = self.alloc(1)[0]
                self.image[block * BLOCK_SIZE:(block + 1) * BLOCK_SIZE] = bytes(BLOCK_SIZE)
                self.set_entry(*self.free_slot(folder), name, block, FOLDER, 0,
                               int(time.time()) if when is None else when)
                entry = self.find(folder, name)
            if entry is None or entry[4] != FOLDER:
                sys.exit(f"{path}: no such folder")
            folder = entry[3]
        return folder

    def lookup(self, path):
        folder_path, _, name = path.rstrip("/").rpartition("/")
        return self.find(self.folder(folder_path), name)

    def add(self, path, data, when=None):
        """A file, changed when (seconds since 1970), or now."""
        folder_path, _, name = path.rpartition("/")
        self.check_name(name)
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
                       FILE, len(data), int(time.time()) if when is None else when)

    def get(self, path):
        entry = self.lookup(path)
        if entry is None or entry[4] != FILE:
            return None
        data = b"".join(self.image[b * BLOCK_SIZE:(b + 1) * BLOCK_SIZE]
                        for b in self.chain(entry[3]))
        return data[:entry[5]]

    def count_files(self, folder=None):
        n = 0
        for entry in self.entries(self.root if folder is None else folder):
            n += self.count_files(entry[3]) if entry[4] == FOLDER else 1
        return n

    def check_name(self, name):
        if not 0 < len(name.encode()) <= self.name_max:
            sys.exit(f"{name}: a name has 1 to {self.name_max} characters")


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
    old = "--old-layout" in args
    args = [a for a in args if a not in ("--new", "--old-layout")]
    missing = []
    if "--if-missing" in args:
        i = args.index("--if-missing")
        args, missing = args[:i], args[i + 1:]
    if not args:
        sys.exit(__doc__)
    image_path, files = args[0], args[1:]

    if old:
        disk = Disk(layout=OLD_LAYOUT)
    elif new or not os.path.exists(image_path):
        disk = Disk()
    else:
        disk = Disk(image_path)
    if (disk.layout != LAYOUT or not disk.wide) and not old:
        print(f"{image_path}: an older layout: copying its files to a new one")
        disk = disk.upgraded()
    added = []
    for path, local in map(where, files):       # (Changed when the file
        disk.add(path, open(local, "rb").read(), int(os.path.getmtime(local)))  # here was.)
        added.append(path)
    for path, local in map(where, missing):
        if disk.lookup(path) is None:
            disk.add(path, open(local, "rb").read(), int(os.path.getmtime(local)))
            added.append(path)
    disk.save(image_path)

    free = sum(1 for b in range(disk.data_start, disk.count) if disk.fat[b] == 0)
    print(f"{image_path}: HobbyFS, {disk.count_files()} files, {free} blocks free"
          + (f" (wrote: {', '.join(added)})" if added else ""))


if __name__ == "__main__":
    main()
