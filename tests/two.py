#!/usr/bin/env python3
"""two.py - two hobby_os's on one network (steps 161 to 164), and since
step 176 three.

    python3 tests/two.py            (make test runs it too)

QEMUs, each with its own disk, their cards on a network made here: each
sends its frames to a UDP socket of ours (-netdev dgram), and this
script passes each one on to the other machines, as a switch would (a
hub, really: everything to everyone else). Their cards have MACs of
their own, 52:54:00:00:00:0b, ...:0c and ...:0d: hobby_os takes
10.0.2.11, 10.0.2.12 and 10.0.2.13 then (step 161). alpha does most of
the asking; beta and gamma answer.

- step 161: hostname, then machines on each: both listed; ping from one
  to the other.
- step 162: beta shares /public (fileserve); alpha sends a file there,
  lists it, fetches it back.
- step 163: Files on alpha: the Network, beta's /public; Paste sends a
  file there, a file opened from there comes into /downloads.
- step 164: Sketch, shared: alpha's page and beta's, the same lines.
- step 173: names wherever an address goes: ping beta (the kernel asks),
  udp beta, nc beta (dns.hob asks).
- step 174: on beta hostname: a command run there, by fileserve, for
  whoever knows its password.
- step 175: send pics beta: a folder, and its folders; New Folder in
  Files, on beta; a file dragged onto beta in the Network.
- step 176: three machines: gamma, 52:54:00:00:00:0d, 10.0.2.13, too.
  machines lists them by name; on all hostname asks both others.
"""

import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS                 # tools/machine.py
sys.path.insert(0, os.path.join(ROOT, "tests"))
from screen import (read_hob_font, text_shown, files_row, files_status,    # (step 163)
                    editor_status, open_program, leave_desk, wait_pixel, until,
                    SANS, SANS_BOLD, D_DESKTOP, D_WHITE,
                    held, BAR, PAPER, BLUE, RED, PEN_X, PEN_Y,                # (164)
                    carry, drop_row)                                          # (175)

HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")
PROGRAMS = [os.path.join(ROOT, "build", "user", p)
            for p in ("machines", "hostname", "cat", "ls", "fileserve", "fetch", "send",
                      "cmp", "desk", "files", "editor", "terminal", "sh", "sketch",
                      "udp", "nc", "echo", "on", "rm", "wc", "mkdir")] + [
    os.path.join(ROOT, "disk", f) for f in ("sans.font", "sans_bold.font", "sans_big.font",
                                             "sans_bold_big.font")]

failed = 0


def check(name, ok, output=""):
    global failed
    if ok:
        print(f"ok   {name}")
    else:
        failed += 1
        print(f"FAIL {name}")
        if output:
            print("     got:\n" + "".join("     | " + l + "\n" for l in str(output).splitlines()))


class Hub:
    """The network: a UDP socket for each machine's card; a frame from one
    goes to the others."""

    def __init__(self, count):
        self.socks = []
        self.qemu_ports = []
        for _ in range(count):
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.bind(("127.0.0.1", 0))
            self.socks.append(s)
            free = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            free.bind(("127.0.0.1", 0))
            self.qemu_ports.append(free.getsockname()[1])
            free.close()
        self.frames = 0
        for k in range(count):
            threading.Thread(target=self.listen, args=(k,), daemon=True).start()

    def netdev(self, k):
        return (f"dgram,id=net0,local.type=inet,local.host=127.0.0.1,"
                f"local.port={self.qemu_ports[k]},remote.type=inet,remote.host=127.0.0.1,"
                f"remote.port={self.socks[k].getsockname()[1]}")

    def listen(self, k):
        while True:
            f, _ = self.socks[k].recvfrom(2048)
            self.frames += 1
            for j, s in enumerate(self.socks):
                if j != k:
                    s.sendto(f, ("127.0.0.1", self.qemu_ports[j]))


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_two_")
    machines = []
    try:
        hub = Hub(3)                    # (A third: step 176.)
        for k, mac in enumerate(["52:54:00:00:00:0b", "52:54:00:00:00:0c", "52:54:00:00:00:0d"]):
            image = os.path.join(tmp, f"disk{k}.img")
            subprocess.check_call([sys.executable, MKFS, "--new", image, HELLO_TXT] + PROGRAMS,
                                  stdout=subprocess.DEVNULL)
            machines.append(Machine(image, netdev=hub.netdev(k), mac=mac, screen=True))
        a, b, c = machines
        check("three machines: 10.0.2.11, .12 and .13, from their MACs",
              "52:54:00:00:00:0b, 10.0.2.11" in (a.boot_text or "")
              and "52:54:00:00:00:0c, 10.0.2.12" in (b.boot_text or "")
              and "52:54:00:00:00:0d, 10.0.2.13" in (c.boot_text or ""),
              (a.boot_text or "")[-300:] + (b.boot_text or "")[-300:] + (c.boot_text or "")[-300:])

        # Step 161: names, machines, ping.
        out = a.command("hostname")
        check("hostname: hobby, at first", out == "hobby\n", out)
        a.command("hostname alpha")
        b.command("hostname beta")
        c.command("hostname gamma")
        out = b.command("hostname")
        check("hostname beta: its name now", out == "beta\n", out)
        out = a.command("hostname not/this")
        check("hostname: a bad name, refused", out == "hostname: not/this: 1 to 23 letters, digits, - or _\n"
              "[exited with code 1]\n", out)
        out = a.command("machines")
        check("machines on alpha: it, then the others by name (step 176)",
              out == "alpha    10.0.2.11  (this one)\nbeta     10.0.2.12\ngamma    10.0.2.13\n", out)
        out = b.command("machines")
        check("machines on beta: it, then alpha and gamma",
              out == "beta     10.0.2.12  (this one)\nalpha    10.0.2.11\ngamma    10.0.2.13\n", out)
        out = a.command("ping 10.0.2.12 2")
        check("ping from alpha to beta", re.fullmatch(
            r"(reply from 10\.0\.2\.12: seq [12], ttl \d+, \d+\.\d\d\d ms\n){2}2 sent, 2 received\n",
            out or ""), out)

        # Step 173: a machine's name, where an address goes.
        out = a.command("ping beta 1")
        check("ping beta: the kernel finds its address (step 173)", re.fullmatch(
            r"reply from 10\.0\.2\.12: seq 1, ttl \d+, \d+\.\d\d\d ms\n1 sent, 1 received\n",
            out or ""), out)
        out = a.command("ping alpha 1")
        check("ping alpha: its own name, its own address", re.fullmatch(
            r"reply from 10\.0\.2\.11: seq 1, .*\n1 sent, 1 received\n", out or ""), out)
        out = a.command("ping delta 1")
        check("ping delta: no such machine", out == "ping: no machine called delta\n", out)
        out = b.command("udp -l 5000 &") or ""
        check("udp -l 5000: in the background on beta", "[started in the background" in out, out)
        a.command("echo hello beta > line.txt")
        out = a.command("udp beta 5000 < line.txt")
        check("udp beta 5000: a name, found by dns.hob; the echo back", out == "hello beta\n", out)
        out = a.command("udp delta 5000 < line.txt") or ""
        check("udp delta: no such machine, said", out.startswith("udp: delta: "), out)

        # Step 162: fileserve on beta; send, fetch on alpha.
        out = b.command("fileserve &") or ""
        check("fileserve: in the background on beta", "[started in the background" in out, out)
        if "sharing /public" not in out:    # (Listening: it says so, maybe
            b.expect(rb"sharing /public")   # after the prompt.)
        out = a.command("send hello.txt beta") or ""
        check("send hello.txt beta: its bytes there", out == "send: 67 bytes to beta:/hello.txt\n", out)
        out = b.command("cmp hello.txt /public/hello.txt") or ""
        check("...beta's /public/hello.txt is it",   # (fileserve, in the
              out.endswith("the same (67 bytes)\n"), out)   # background, says
                                                            # what it did too.)
        out = a.command("fetch beta") or ""
        check("fetch beta: /public's list", "hello.txt" in out and "67" in out, out)
        out = a.command("fetch beta:/hello.txt copy.txt") or ""
        check("fetch beta:/hello.txt copy.txt", out == "fetch: 67 bytes into copy.txt\n", out)
        out = a.command("cmp hello.txt copy.txt") or ""
        check("...the same bytes, back", out == "the same (67 bytes)\n", out)
        out = a.command("fetch beta:/nothing.txt") or ""
        check("fetch: a file that isn't there, said", out.startswith("fetch: beta: "), out)
        out = a.command("fetch beta:/../hello.txt x.txt") or ""
        check("fetch: a path that goes up, refused", out.startswith("fetch: beta: "), out)
        a.command("echo LIST / > list.txt")
        out = a.command("nc beta 7778 < list.txt") or ""
        check("nc beta 7778: fileserve's LIST, by hand (step 173)",
              out.startswith("OK\n") and "hello.txt" in out, out)
        out = a.command("fetch delta:/hello.txt") or ""
        check("fetch: a machine that isn't there", out == "fetch: no machine called delta\n[exited with code 1]\n", out)

        # Step 174: on beta ...: a command run there.
        out = a.command("on beta hostname") or ""
        check("on: no password here, said (step 174)",
              out == "on: no password here: write the other machine's in /password\n"
              "[exited with code 1]\n", out)
        a.command("write /password open sesame")
        out = a.command("on beta hostname") or ""
        check("on: none on beta either: nobody may", out ==
              "on: beta: no password is set here: nobody may run commands\n[exited with code 1]\n", out)
        b.command("write /password open sesame")
        out = a.command("on beta hostname")
        check("on beta hostname: run there, its output here", out == "beta\n", out)
        out = a.command("on beta ls /public") or ""
        check("on beta ls /public: what alpha sent it", "hello.txt" in out and "67" in out, out)
        out = a.command("on beta ls /public | wc -l") or ""
        check("on beta ls /public | wc -l: beta's lines, counted here",
              re.fullmatch(r"\s*\d+\n", out), out)
        out = a.command("on beta nothing-like-this") or ""
        check("on beta: a command beta hasn't, said by beta's sh", "nothing-like-this" in out, out)
        a.command("write /password guess")
        start = time.time()
        out = a.command("on beta hostname") or ""
        check("on: a wrong password, refused, after a second",
              out == "on: beta: wrong password\n[exited with code 1]\n" and time.time() - start >= 1, out)
        a.command("write /password open sesame")
        out = a.command("on delta hostname") or ""
        check("on delta: no such machine", out == "on: no machine called delta\n[exited with code 1]\n", out)
        out = a.command("on beta") or ""
        check("on beta: no command, how to use it",
              out == "Usage: on <machine or all> <command>, for example: on beta ls\n[exited with code 2]\n", out)

        # Step 176: the third machine.
        out = a.command("ping gamma 1")
        check("ping gamma: the third machine (step 176)", re.fullmatch(
            r"reply from 10\.0\.2\.13: seq 1, .*\n1 sent, 1 received\n", out or ""), out)
        out = c.command("fileserve &") or ""
        check("fileserve: in the background on gamma too", "[started in the background" in out, out)
        if "sharing /public" not in out:
            c.expect(rb"sharing /public")
        c.command("write /password open sesame")
        out = a.command("on all hostname") or ""
        check("on all hostname: each of the others, by name",
              out == "== beta ==\nbeta\n== gamma ==\ngamma\n", out)

        # Step 175: a folder sent, and the folders in it.
        a.command("mkdir pics")
        a.command("write pics/a.txt one")
        a.command("mkdir pics/old")
        a.command("write pics/old/b.txt two")
        out = a.command("send pics beta") or ""
        check("send pics beta: a folder, and all it holds (step 175)",
              out == "send: 2 files to beta:/pics\n", out)
        out = b.command("cat /public/pics/old/b.txt") or ""
        check("...beta's /public/pics/old/b.txt, two folders down",     # (After
              out.rstrip().split("\n")[-1] == "two", out)       # fileserve's lines.)
        out = a.command("send pics beta") or ""
        check("send pics beta again: the folder's there already, said",
              out.startswith("send: beta: "), out)

        a.command("mkdir /zz")          # (For step 175's drop.)
        a.command("write /zz/note.txt dropped")

        # Step 163: Files on alpha: Up from / is the Network, beta in it;
        # beta's /public, a file pasted there, a file opened from there.
        sans, bold = read_hob_font(SANS), read_hob_font(SANS_BOLD)
        start = len(a.out)
        a.type_text("desk")
        a.press("ret")
        wait_pixel(a, 5, 5, D_DESKTOP)
        open_program(a, "Files")
        a.type_text("c")                # "cat", chosen; its path, copied.
        a.press("ctrl", "c")
        a.press("backspace")            # Up, from /: the Network.
        check("files: up from /, the Network: beta and gamma in it",
              until(lambda: text_shown(a, bold, 187, 76, "Files - //", D_WHITE)
                    and files_row(a, sans, 0, "beta") and files_row(a, sans, 1, "gamma"), 10))
        a.press("home")
        a.press("ret")
        check("files: beta's /public: what alpha sent it, its folder first",
              until(lambda: text_shown(a, bold, 187, 76, "Files - //beta", D_WHITE)
                    and files_row(a, sans, 0, "pics") and files_row(a, sans, 1, "hello.txt"), 10))
        a.press("delete")
        check("files: no Delete on another machine",
              until(lambda: files_status(a, sans, "On another machine: only Open, Paste and New Folder"), 5))
        a.press("ctrl", "v")
        check("files: Paste: cat sent to beta",
              until(lambda: files_status(a, sans, "Sent cat to beta")
                    and files_row(a, sans, 1, "cat", D_WHITE), 10))     # (chosen)
        a.click(200, 103)               # File, New Folder: on beta (175).
        time.sleep(0.3)
        a.click(240, 148)
        check("files: New Folder, on beta: made there (step 175)",
              until(lambda: files_status(a, sans, "Made new-folder on beta"), 10))
        a.press("end")                  # hello.txt: fetched, opened.
        a.press("ret")
        check("files: a file of beta's, fetched into /downloads, in the Editor",
              until(lambda: editor_status(a, sans, "Opened /downloads/hello.txt", None), 15))
        a.press("alt", "f4")            # The Editor, then Files, closed.
        time.sleep(0.5)
        a.press("alt", "f4")
        time.sleep(0.5)
        open_program(a, "Files")        # A file dragged onto beta, in the
        a.press("z")                    # Network (step 175): from /zz, in
        a.press("ret")                  # a Files moved down...
        until(lambda: text_shown(a, bold, 187, 76, "Files - /zz", D_WHITE), 5)
        a.drag([(400, 76), (400, 300), (400, 76 + 510 - 70)])
        open_program(a, "Files")        # ...to another, on the Network.
        a.press("backspace")
        until(lambda: text_shown(a, bold, 187, 76, "Files - //", D_WHITE)
              and files_row(a, sans, 0, "beta"), 10)
        carry(a, [drop_row(0), (drop_row(0)[0] + 30, 450), (252, 177)])
        check("files: a file dropped on beta, in the Network: sent to its /public (step 175)",
              until(lambda: files_status(a, sans, "Sent note.txt to beta"), 10))
        a.press("alt", "f4")
        time.sleep(0.5)
        a.press("alt", "f4")
        time.sleep(0.5)
        leave_desk(a, start)
        out = b.command("cmp cat /public/cat") or ""
        check("...beta's /public/cat is alpha's", re.search(r"the same \(\d+ bytes\)\n$", out), out)
        out = a.command("cmp hello.txt /downloads/hello.txt") or ""
        check("...alpha's /downloads/hello.txt is beta's", re.search(r"the same \(\d+ bytes\)\n$", out), out)
        out = b.command("ls /public") or ""
        check("...beta's /public/new-folder (step 175)", "new-folder" in out, out)
        out = b.command("cat /public/note.txt") or ""
        check("...and the note.txt dropped on it", out.rstrip().split("\n")[-1] == "dropped", out)

        # Step 164: Sketch, shared: alpha shares its page, beta joins.
        start_a = len(a.out)
        a.type_text("sketch -share")
        a.press("ret")
        wait_pixel(a, 5, 5, BAR)
        start_b = len(b.out)
        b.type_text("sketch alpha")
        b.press("ret")
        check("shared sketch: alpha shares, beta joins: both pages",
              wait_pixel(a, 5, 5, BAR) and wait_pixel(b, 5, 5, BAR))
        time.sleep(1.5)                 # (beta finds alpha, connects.)
        held(b, "right", 0.4)           # beta draws: blue, to the right.
        check("shared sketch: beta's line, on alpha's page",
              wait_pixel(a, PEN_X + 30, PEN_Y + 3, BLUE))
        a.press("spc")                  # alpha: red, to the left.
        held(a, "left", 0.4)
        check("shared sketch: alpha's line, red, on beta's page",
              wait_pixel(b, PEN_X - 30, PEN_Y + 3, RED))
        b.press("c")
        check("shared sketch: C on beta clears alpha's page too",
              wait_pixel(a, PEN_X + 30, PEN_Y + 3, PAPER)
              and wait_pixel(a, PEN_X - 30, PEN_Y + 3, PAPER))
        b.press("esc")
        b.wait_prompt(start_b)
        a.press("esc")
        a.wait_prompt(start_a)
        out = a.command("echo back")
        check("shared sketch: Esc on both, the shells again", out == "back\n", out)
    finally:
        for m in machines:
            m.stop()
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} two-machine tests failed")
    print("All the two-machine tests passed")


main()
