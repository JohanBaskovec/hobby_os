#!/usr/bin/env python3
"""boot.py - test the boot loader, build/boot (src/boot.s).

    python3 tests/boot.py           (make test runs it too)

QEMU loads the loader instead of the kernel, and the loader must:

- load the file "kernel" from the disk and run it: hobby_os starts as if
  QEMU had loaded the kernel itself;
- load a kernel written INSIDE hobby_os: on a disk with the kernel's
  sources, its banner changed, "hobc -k dtb.hob" writes dtb.s, "asm
  @kernel.args" writes a new kernel, and after "reboot" (QEMU starts again,
  from the loader) the new banner shows;
- and a Hob panic in that kernel (dtb.hob, made to read past the end of
  the device tree's header) stops it, with the message and the line of
  dtb.hob (src/hobrt.s, docs/30-kernel-in-hob.md);
- say what's wrong, and stop, when it can't: no disk, a disk that isn't
  HobbyFS, no file "kernel" (a folder of that name doesn't count), an
  empty one, one whose FAT chain is too short.
"""

import os
import re
import select
import shutil
import struct
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, KERNEL, MKFS      # tools/machine.py

BOOT = os.path.join(ROOT, "build", "boot")
ASM = os.path.join(ROOT, "build", "user", "asm")
HOBC = os.path.join(ROOT, "build", "user", "hobc")
STD = os.path.join(ROOT, "disk", "std.hob")
SRC = os.path.join(ROOT, "src")
HELLO = os.path.join(ROOT, "disk", "hello.txt")

failed = 0


def check(name, ok, output=""):
    global failed
    if ok:
        print(f"ok   {name}")
    else:
        failed += 1
        print(f"FAIL {name}")
        if output:
            print("     it printed:\n" + "".join("     | " + l + "\n"
                                                  for l in output.splitlines()[-12:]))


def mkfs(image, files):
    subprocess.check_call([sys.executable, MKFS, "--new", image] + files,
                          stdout=subprocess.DEVNULL)


def boot_until(image, text, seconds=10):
    """Boot the loader on image (None: no disk at all). Returns what it
    printed once a line with text has come whole, or after a few seconds."""
    disk = [] if image is None else [
        "-global", "virtio-mmio.force-legacy=false",
        "-drive", f"file={image},if=none,format=raw,id=disk0",
        "-device", "virtio-blk-device,drive=disk0,bus=virtio-mmio-bus.0"]
    p = subprocess.Popen(["qemu-system-riscv64", "-machine", "virt", "-bios", "default",
                          "-nographic", "-m", "128M", "-kernel", BOOT] + disk,
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL)
    out = b""
    end = time.time() + seconds
    while not re.search(re.escape(text).encode() + rb".*\r\n", out) and time.time() < end:
        r, _, _ = select.select([p.stdout], [], [], 0.05)
        if r:
            out += os.read(p.stdout.fileno(), 4096)
    p.kill()
    p.wait()
    return out.decode(errors="replace").replace("\r\n", "\n")


def main():
    for f in (BOOT, KERNEL, ASM, HOBC):
        if not os.path.exists(f):
            sys.exit(f"{f} is missing: run make first.")
    tmp = tempfile.mkdtemp(prefix="hobby_boot_")
    try:
        # 1. The kernel the Makefile built, as the file "kernel".
        image = os.path.join(tmp, "disk.img")
        mkfs(image, [KERNEL, HELLO])
        m = Machine(image, boot=BOOT)
        text = (m.boot_text or "").replace("\r\n", "\n")
        size = os.path.getsize(KERNEL)
        check("loads the kernel",
              f"Loading kernel ({size} bytes)\n" in text and
              re.search(r"booted on hart \d", text),
              text)
        out = m.command("ls")
        check("and the kernel works", out is not None and "hello.txt" in out, out or "")
        m.stop()

        # 2. A kernel assembled inside hobby_os, then "reboot".
        src = os.path.join(tmp, "src")
        shutil.copytree(SRC, src)
        kernel_s = os.path.join(src, "kernel.s")
        s = open(kernel_s).read()
        s2 = re.sub(r'(msg_banner:\s*\.asciz "\\r\\nhobby_os [^ ]*)', r"\1 (rebuilt)", s)
        assert s2 != s, "kernel.s: the banner moved?"
        open(kernel_s, "w").write(s2)
        words = re.sub(r"#.*", "", open(os.path.join(src, "kernel.args")).read()).split()
        files = [os.path.join(src, w) for w in words if w.endswith(".s") or w.endswith(".ld")]
        files = [f for f in files if os.path.exists(f)]  # (not dtb.s: hobc -k writes it)
        files += [os.path.join(src, f) for f in os.listdir(src) if f.endswith(".inc")]
        parts = sorted(f for f in os.listdir(src) if f.endswith(".hob"))   # dtb.hob...
        files += [os.path.join(src, f) for f in parts] + [HOBC, STD]
        mkfs(image, [KERNEL, ASM, os.path.join(src, "kernel.args")] + files)
        m = Machine(image, boot=BOOT)
        out = "".join(m.command("hobc -k " + f) or "" for f in parts)
        check("hobc -k dtb.hob (and the other parts in Hob)",
              all(re.search(rf"^hobc: wrote {f[:-4]}\.s \(\d+ bytes\)$", out, re.M)
                  for f in parts), out)
        out = m.command("asm @kernel.args") or ""
        check("asm @kernel.args", re.search(r"^asm: wrote kernel \(\d+ bytes\)$", out, re.M),
              out)
        out = m.command("reboot") or ""
        check("reboot: the new kernel runs",
              "hobby_os boot loader" in out and
              re.search(r"\(rebuilt\) - booted on hart \d", out)
              and "RAM: 128 MiB" in out, out)
        m.stop()

        # 2b. The same, with a bug in dtb.hob: the kernel's Hob panics.
        dtb_hob = os.path.join(src, "dtb.hob")
        s = open(dtb_hob).read()
        bug = "    at: i64 = be32(dtb, FDT_OFF_STRUCT);"
        assert bug in s, "dtb.hob: the line moved?"
        s = s.replace(bug, "    at: i64 = be32(header(address), 40); // 40: past the end")
        # (It's be32 that reads dtb[40]: the panic gives its line.)
        line = s[:s.index("return (dtb[at] as i64)")].count("\n") + 1
        open(dtb_hob, "w").write(s)
        mkfs(image, [KERNEL, ASM, os.path.join(src, "kernel.args")] + files)
        m = Machine(image, boot=BOOT)
        out = "".join(m.command("hobc -k " + f) or "" for f in parts)
        out += m.command("asm @kernel.args") or ""
        m.stop()
        out += boot_until(image, "System halted")
        check("a panic in Hob code, in the kernel",
              f"*** KERNEL PANIC: index 40 out of bounds (length 40), line {line} (in Hob code)\n"
              "System halted.\n" in out, out)

        # 3. What the loader can't do.
        out = boot_until(None, "boot: ")
        check("no disk", "boot: there is no disk\n" in out, out)

        with open(image, "wb") as f:
            f.truncate(2048 * 1024)                 # all zeros
        out = boot_until(image, "boot: ")
        check("a disk that isn't HobbyFS", "boot: the disk isn't HobbyFS\n" in out, out)

        mkfs(image, [HELLO])
        out = boot_until(image, "boot: ")
        check("no kernel", 'boot: there is no file "kernel" on the disk\n' in out, out)

        mkfs(image, [f"kernel/kernel={KERNEL}"])
        out = boot_until(image, "boot: ")
        check("a folder called kernel", 'boot: there is no file "kernel" on the disk\n' in out,
              out)

        empty = os.path.join(tmp, "kernel")
        open(empty, "w").close()
        mkfs(image, [empty, HELLO])
        out = boot_until(image, "boot: ")
        check("an empty kernel", 'boot: the file "kernel" is empty\n' in out, out)

        # The kernel's directory entry says it's 2 KiB longer than its chain
        # of blocks: the loader reaches the chain's end too soon.
        mkfs(image, [KERNEL])
        data = bytearray(open(image, "rb").read())
        dir_start = struct.unpack_from("<I", data, 20)[0]
        entry = dir_start * 512
        assert data[entry:entry + 7] == b"kernel\0"
        struct.pack_into("<I", data, entry + 28, size + 2048)
        open(image, "wb").write(data)
        out = boot_until(image, "boot: ")
        check("a damaged kernel", 'boot: the file "kernel" is damaged' in out, out)
    finally:
        shutil.rmtree(tmp)

    if failed:
        print(f"{failed} boot loader tests failed")
        sys.exit(1)
    print("All the boot loader tests passed")


if __name__ == "__main__":
    main()
