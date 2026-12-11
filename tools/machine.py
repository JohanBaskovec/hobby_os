"""machine.py - hobby_os running in QEMU, driven from Python.

This runs on your computer. Machine boots hobby_os on a disk image, then
types commands into its shell as you would, and returns what they printed.
The compiler's tests (tests/run.py) and the build of the programs written in
Hob (tools/hobbuild.py) both use it.

It boots build/kernel, the kernel hobby_os assembled (step 26), or the one
named by the environment variable HOBBY_KERNEL: make builds everything on
the seed kernel, with HOBBY_KERNEL=seed/kernel. Or, by hand,
    HOBBY_KERNEL=seed/kernel python3 tests/run.py
"""

import os
import re
import select
import subprocess
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KERNEL = os.environ.get("HOBBY_KERNEL", os.path.join(ROOT, "build", "kernel"))
HOBC = os.path.join(ROOT, "build", "user", "hobc")
MKFS = os.path.join(ROOT, "tools", "mkfs.py")
STD = os.path.join(ROOT, "disk", "std.hob")      # the library, for import "std"
TIMEOUT = 30            # seconds for one command, at most
PROMPT = re.compile(rb"hobby(:/[^\r\n>]*)?> ")  # "hobby> ", or "hobby:/src> " in a folder


class Machine:
    """hobby_os running in QEMU, on its own disk image (qemu_args: more
    options for QEMU, as tools/profile.py adds; boot: what QEMU loads, if
    not the kernel: the boot loader, say, as tests/boot.py does).
    boot_text is what it printed before the first prompt, and prompt the
    last prompt: "hobby> ", or "hobby:/work> " in a folder."""

    def __init__(self, image, qemu_args=(), boot=None):
        self.p = subprocess.Popen(
            ["qemu-system-riscv64", "-machine", "virt", "-bios", "default",
             "-nographic", "-m", "128M", "-kernel", boot or KERNEL,
             "-global", "virtio-mmio.force-legacy=false",
             "-drive", f"file={image},if=none,format=raw,id=disk0",
             "-device", "virtio-blk-device,drive=disk0,bus=virtio-mmio-bus.0",
             *qemu_args],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL)
        os.set_blocking(self.p.stdout.fileno(), False)
        self.out = b""
        text = self.wait_prompt(0)
        self.boot_text = None if text is None else text.decode(errors="replace")

    def wait_prompt(self, start):
        """Read until the shell's prompt appears after position start.
        Returns what came before it, or None after TIMEOUT seconds."""
        end = time.time() + TIMEOUT
        while True:
            found = PROMPT.search(self.out, start)
            if found:
                self.prompt = found.group().decode()
                text = self.out[start:found.start()]
                self.out = self.out[found.end():]
                return text
            if time.time() > end or self.p.poll() is not None:
                return None
            r, _, _ = select.select([self.p.stdout], [], [], 0.05)
            if r:
                self.out += self.p.stdout.read() or b""

    def command(self, line):
        """Type a command, wait for the next prompt, return what was printed
        (as text, without the command's own echo), or None on a timeout."""
        start = len(self.out)
        for ch in line.encode() + b"\r":
            self.p.stdin.write(bytes([ch]))
            self.p.stdin.flush()
            time.sleep(0.002)
        text = self.wait_prompt(start)
        if text is None:
            return None
        text = text.decode(errors="replace").replace("\r\n", "\n")
        return text.split("\n", 1)[1] if "\n" in text else ""

    def stop(self):
        try:
            self.p.stdin.write(b"\x01x")    # Ctrl-A x: QEMU's "quit".
            self.p.stdin.flush()
            self.p.wait(timeout=2)
        except Exception:
            self.p.kill()
            self.p.wait()
