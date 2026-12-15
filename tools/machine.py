"""machine.py - hobby_os running in QEMU, driven from Python.

This runs on your computer. Machine boots hobby_os on a disk image, then
types commands into its shell as you would, and returns what they printed.
The compiler's tests (tests/run.py) and the build of the programs written in
Hob (tools/hobbuild.py) both use it.

With screen=True, the machine gets a screen and a keyboard (step 31):
screen_text() reads what the screen shows, as text, and key(), press() and
type_text() use the keyboard (step 32), as tests/screen.py does.

It boots build/kernel, the kernel hobby_os assembled (step 26), or the one
named by the environment variable HOBBY_KERNEL: make builds everything on
the seed kernel, with HOBBY_KERNEL=seed/kernel. Or, by hand,
    HOBBY_KERNEL=seed/kernel python3 tests/run.py

It has one hart (processor core), or as many as the environment variable
HOBBY_SMP says (QEMU's -smp, step 48): the tests run on 4 harts with
    HOBBY_SMP=4 make test
(A test that asks for -smp itself gets what it asks for. The seed kernel
expects one hart: leave it out of the build.)
"""

import json
import os
import re
import select
import shutil
import socket
import subprocess
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KERNEL = os.environ.get("HOBBY_KERNEL", os.path.join(ROOT, "build", "kernel"))
# The seed kernel reads disks of the old layout and format only (step 26,
# step 137): mkfs.py --old-layout. Any other kernel, today's.
SEED_KERNEL = os.path.join(ROOT, "seed", "kernel")
LAYOUT_ARGS = (["--old-layout"] if os.path.exists(KERNEL) and os.path.exists(SEED_KERNEL)
               and os.path.samefile(KERNEL, SEED_KERNEL) else [])
HOBC = os.path.join(ROOT, "build", "user", "hobc")
MKFS = os.path.join(ROOT, "tools", "mkfs.py")
STD = os.path.join(ROOT, "disk", "std.hob")      # the library, for import "std"
SMP = os.environ.get("HOBBY_SMP")
TIMEOUT = 30            # seconds for one command, at most
PROMPT = re.compile(rb"(hobby|sh)(:/[^\r\n>]*)?> ")   # "hobby> ", or "hobby:/src> "
                                                    # in a folder; or sh's (step 45)

# The screen, the keyboard and the mouse (a tablet, step 91), in slots
# after the disk's (make screen adds the same).
SCREEN_DEVICES = ["-device", "virtio-gpu-device,bus=virtio-mmio-bus.1",
                  "-device", "virtio-keyboard-device,bus=virtio-mmio-bus.2",
                  "-device", "virtio-tablet-device,bus=virtio-mmio-bus.4"]

# A sound card (step 141), in the slot after the mouse's: it plays into a
# WAV file, 16 bits, 44100 samples a second, as the card's stream; two
# channels, the same (QEMU's mixer would add them up into one: twice as
# loud). make screen's plays on the computer's speakers.
def sound_devices(path):
    return ["-audiodev", f"wav,id=snd0,path={path},out.frequency=44100,out.channels=2,"
                         "out.format=s16",
            "-device", "virtio-sound-device,audiodev=snd0,bus=virtio-mmio-bus.5"]


# The keys of a US keyboard, by QEMU's names: {character: (key, shift?)}.
KEYS = {" ": ("spc", False)}
for _keys, _shifted, _plain in [
        ("1234567890", "!@#$%^&*()", "1234567890"),
        (["minus", "equal", "bracket_left", "bracket_right", "backslash", "semicolon",
          "apostrophe", "grave_accent", "comma", "dot", "slash"], '_+{}|:"~<>?', "-=[]\\;'`,./")]:
    for _key, _up, _down in zip(_keys, _shifted, _plain):
        KEYS[_down], KEYS[_up] = (_key, False), (_key, True)
for _c in "abcdefghijklmnopqrstuvwxyz":
    KEYS[_c], KEYS[_c.upper()] = (_c, False), (_c, True)

# How src/screen.hob draws characters: cells of 12 x 18 pixels, each pixel
# of the font a 2 x 2 square, the grid centred on the screen.
CELL_W, CELL_H = 12, 18
SCREEN_W, SCREEN_H = 1024, 768
FOREGROUND, BACKGROUND = (0xd8, 0xd8, 0xd0), (0x10, 0x18, 0x20)


def read_font():
    """src/font.s's characters: {the 8 rows of bits: the character}."""
    rows = [int(m, 2) for m in re.findall(r"\.byte\s+0b([01]+)",
                                          open(os.path.join(ROOT, "src", "font.s")).read())]
    return {tuple(rows[i * 8:i * 8 + 8]): chr(32 + i) for i in range(len(rows) // 8)}


def read_hob_font(path):
    """A .font file (step 92, tools/mkfont.py): (height, baseline,
    {character: (advance, left, rows of '#' and '.')})."""
    lines = open(path).read().split("\n")
    start = next(i for i, l in enumerate(lines) if l.startswith("font "))
    height, baseline = map(int, lines[start].split()[1:])
    chars, i = {}, start + 1
    while i < len(lines) and lines[i]:
        _, code, advance, left = lines[i].split()
        chars[chr(int(code))] = (int(advance), int(left), lines[i + 1:i + 1 + height])
        i += 1 + height
    return height, baseline, chars


def font_pixels(font, x, y, text):
    """The pixels gfx.hob's Font.draw sets for this text: a set of (x, y).
    And where the next character would go."""
    height, _, chars = font
    pixels = set()
    for c in text:
        advance, left, rows = chars.get(c, chars["?"])
        for row, line in enumerate(rows):
            pixels |= {(x + left + col, y + row) for col, p in enumerate(line) if p == "#"}
        x += advance
    return pixels, x


class Machine:
    """hobby_os running in QEMU, on its own disk image (qemu_args: more
    options for QEMU, as tools/profile.py adds; boot: what QEMU loads, if
    not the kernel: the boot loader, say, as tests/boot.py does).
    boot_text is what it printed before the first prompt, and prompt the
    last prompt: "hobby> ", or "hobby:/work> " in a folder.

    It has a network card (step 39), on QEMU's user-mode network unless
    netdev says otherwise (QEMU's -netdev: "user,id=net0,hostfwd=...", or
    "dgram,id=net0,..." for a network made by a test, tests/net.py).
    dump=FILE records every frame in FILE, for Wireshark or tcpdump -r.
    mac="52:54:00:00:00:0b": the card's MAC (step 161: two machines on
    one network; hobby_os takes 10.0.2.11 then, its last byte).
    sound=FILE: a sound card, which plays into FILE, a WAV (step 141)."""

    def __init__(self, image, qemu_args=(), boot=None, screen=False, netdev="user,id=net0",
                 dump=None, sound=None, mac=None):
        self.qmp_socket = None
        if sound:
            qemu_args = [*sound_devices(sound), *qemu_args]
        if screen:                      # QMP: QEMU's control socket, for
            self.tmp = tempfile.mkdtemp(prefix="hobby_qmp_")    # screenshots
            path = os.path.join(self.tmp, "qmp")                # and keys
            qemu_args = [*SCREEN_DEVICES, "-qmp", f"unix:{path},server,nowait", *qemu_args]
        if dump:
            qemu_args = ["-object", f"filter-dump,id=dump0,netdev=net0,file={dump}", *qemu_args]
        self.p = subprocess.Popen(
            ["qemu-system-riscv64", "-machine", "virt", "-bios", "default",
             "-nographic", "-m", "128M", "-kernel", boot or KERNEL,
             "-global", "virtio-mmio.force-legacy=false",
             "-drive", f"file={image},if=none,format=raw,id=disk0",
             "-device", "virtio-blk-device,drive=disk0,bus=virtio-mmio-bus.0",
             "-netdev", netdev,
             "-device", "virtio-net-device,netdev=net0,bus=virtio-mmio-bus.3"
                        + (f",mac={mac}" if mac else ""),
             *(["-smp", SMP] if SMP and "-smp" not in qemu_args else []),
             *qemu_args],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL)
        os.set_blocking(self.p.stdout.fileno(), False)
        self.out = b""
        if screen:
            self.qmp_socket = socket.socket(socket.AF_UNIX)
            for _ in range(100):        # (QEMU makes the socket as it starts.)
                try:
                    self.qmp_socket.connect(path)
                    break
                except OSError:
                    time.sleep(0.05)
            self.qmp_file = self.qmp_socket.makefile("rw")
            self.qmp_file.readline()            # QEMU's greeting
            self.qmp("qmp_capabilities")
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

    def wait_prompt_for(self, start, seconds):
        """Does the shell's prompt appear after position start, within
        these seconds? (A program that should still be running.) Nothing
        is taken from the output."""
        end = time.time() + seconds
        while time.time() < end and self.p.poll() is None:
            if PROMPT.search(self.out, start):
                return True
            r, _, _ = select.select([self.p.stdout], [], [], 0.05)
            if r:
                self.out += self.p.stdout.read() or b""
        return PROMPT.search(self.out, start) is not None

    def send(self, text):
        """Type text on the serial port, as is (no Enter added)."""
        for ch in text.encode():
            self.p.stdin.write(bytes([ch]))
            self.p.stdin.flush()
            time.sleep(0.002)

    def expect(self, pattern):
        """Read until the output matches the regular expression (bytes)
        pattern, from where the last expect or command stopped. Returns
        what came until the end of the match, or None after TIMEOUT
        seconds."""
        end = time.time() + TIMEOUT
        while True:
            found = re.search(pattern, self.out)
            if found:
                text = self.out[:found.end()]
                self.out = self.out[found.end():]
                return text.decode(errors="replace")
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

    def qmp(self, command, **arguments):
        """Send a QMP command to QEMU; returns its answer."""
        self.qmp_file.write(json.dumps({"execute": command, "arguments": arguments}) + "\n")
        self.qmp_file.flush()
        while True:
            answer = json.loads(self.qmp_file.readline())
            if "return" in answer or "error" in answer:     # (Not an event.)
                return answer

    def screenshot(self):
        """The screen: (width, height, its pixels as RGB bytes)."""
        path = os.path.join(self.tmp, "screen.ppm")
        self.qmp("screendump", filename=path)
        data = open(path, "rb").read()
        # A PPM file: "P6", width, height, 255, each in text, then the bytes.
        # (The bytes are what's left at the end: the first ones may look
        # like spaces, 0x0b say, so splitting there could eat them.)
        header = data.split(maxsplit=3)
        width, height = int(header[1]), int(header[2])
        return width, height, data[len(data) - width * height * 3:]

    def screen_cells(self, area=None):
        """What the screen shows, read back with the font: a list of rows,
        each a list of (character, reverse video?). area: (left, top, cols,
        rows), a grid drawn elsewhere than the console's (a terminal in a
        window, step 105)."""
        font = read_font()
        # The screen shows the output a moment after the serial port: the
        # kernel draws it when the output pauses. Wait until it stops
        # changing.
        width, height, rgb = self.screenshot()
        for _ in range(40):
            time.sleep(0.05)
            before, (width, height, rgb) = rgb, self.screenshot()
            if rgb == before:
                break
        cols, rows = width // CELL_W, height // CELL_H
        left, top = (width - cols * CELL_W) // 2, (height - rows * CELL_H) // 2
        if area:
            left, top, cols, rows = area

        def pixel(x, y):
            i = (y * width + x) * 3
            return tuple(rgb[i:i + 3])

        grid = []
        for row in range(rows):
            line = []
            for col in range(cols):
                x, y = left + col * CELL_W, top + row * CELL_H
                reverse = pixel(x + 10, y) == FOREGROUND    # (The space column.)
                bits = tuple(sum(16 >> fx for fx in range(5)
                                 if (pixel(x + fx * 2, y + fy * 2) == FOREGROUND) != reverse)
                             for fy in range(8))
                line.append((font.get(bits, "?"), reverse))
            grid.append(line)
        return grid

    def screen_text(self):
        """What the screen shows, as lines of text (without the spaces at
        their ends)."""
        return ["".join(c for c, _ in line).rstrip() for line in self.screen_cells()]

    def key(self, name, down=True):
        """Press (or release, down=False) a key of the keyboard: QEMU's name
        for it, like "a", "ret", "up", "shift"."""
        self.qmp("input-send-event", events=[
            {"type": "key", "data": {"down": down, "key": {"type": "qcode", "data": name}}}])

    def press(self, *names):
        """Press keys together, then let them go: press("a"), or
        press("ctrl", "c") for Ctrl-C."""
        for name in names:
            self.key(name)
            time.sleep(0.01)
        for name in reversed(names):
            self.key(name, down=False)
            time.sleep(0.01)

    def move(self, x, y):
        """Move the mouse's pointer to the pixel (x, y). The tablet's axes
        go from 0 to 32767, whatever the screen's size: QEMU's windows turn
        a pixel into that the same way."""
        self.qmp("input-send-event", events=[
            {"type": "abs", "data": {"axis": "x", "value": x * 32767 // SCREEN_W}},
            {"type": "abs", "data": {"axis": "y", "value": y * 32767 // SCREEN_H}}])

    def button(self, down=True, name="left"):
        """Press (or release) a mouse button: "left", "right", "middle",
        or "wheel-up", "wheel-down"."""
        self.qmp("input-send-event", events=[
            {"type": "btn", "data": {"down": down, "button": name}}])

    def click(self, x, y, name="left"):
        """Move to (x, y) and click there."""
        self.move(x, y)
        time.sleep(0.05)
        self.button(True, name)
        time.sleep(0.05)
        self.button(False, name)
        time.sleep(0.05)

    def drag(self, points, name="left", pause=0.05):
        """Press the button at the first point, move through the others,
        let go at the last."""
        self.move(*points[0])
        time.sleep(pause)
        self.button(True, name)
        for x, y in points[1:]:
            time.sleep(pause)
            self.move(x, y)
        time.sleep(pause)
        self.button(False, name)
        time.sleep(pause)

    def type_text(self, text):
        """Type text on the keyboard (US layout), key by key: with Shift
        for capitals and the symbols above the digits."""
        for ch in text:
            name, shift = KEYS[ch]
            if shift:
                self.press("shift", name)
            else:
                self.press(name)

    def type_command(self, line):
        """Like command(), but typed on the keyboard, not on the serial
        port. Returns what was printed (on the serial port too), or None."""
        start = len(self.out)
        self.type_text(line)
        self.press("ret")
        text = self.wait_prompt(start)
        if text is None:
            return None
        text = text.decode(errors="replace").replace("\r\n", "\n")
        return text.split("\n", 1)[1] if "\n" in text else ""

    def stop(self):
        try:
            if self.p.poll() is None:       # (Unless it powered off.)
                self.p.stdin.write(b"\x01x")    # Ctrl-A x: QEMU's "quit".
                self.p.stdin.flush()
            self.p.wait(timeout=2)
        except Exception:
            self.p.kill()
            self.p.wait()
        try:
            self.p.stdin.close()
        except Exception:
            pass
        if self.qmp_socket:
            self.qmp_socket.close()
            shutil.rmtree(self.tmp, ignore_errors=True)
