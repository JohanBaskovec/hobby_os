#!/usr/bin/env python3
"""net.py - test the network (steps 39 and 40), in hobby_os.

    python3 tests/net.py            (make test runs it too)

Two networks:

- QEMU's user-mode network, the one "make run" gives: hobby_os asks for
  the router's MAC address (arp 10.0.2.2), and the DNS server's, and
  pings them.
- a network made here: QEMU sends each frame the card sends to a UDP
  socket of ours, and gives the card each datagram we send it (-netdev
  dgram). So this script plays the other computers, and sees every frame:
  it asks hobby_os who has 10.0.2.15, checks the answer, and answers
  hobby_os's own questions about 10.0.2.8. It pings hobby_os, with good
  packets and damaged ones, and answers its pings, through a router too.
"""

import os
import re
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS                 # tools/machine.py

HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")
OUR_MAC = bytes.fromhex("525400123456")         # QEMU's card, by default
BROADCAST = b"\xff" * 6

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


def ip(text):
    return socket.inet_aton(text)


def mac_text(mac):
    return ":".join(f"{b:02x}" for b in mac)


def arp(operation, sender_mac, sender_ip, target_mac, target_ip):
    return struct.pack(">HHBBH", 1, 0x0800, 6, 4, operation) + sender_mac + ip(sender_ip) \
        + target_mac + ip(target_ip)


def frame(to, sender, type, data):
    return to + sender + struct.pack(">H", type) + data


def checksum(b):
    if len(b) % 2:
        b += b"\0"
    total = sum(struct.unpack(f">{len(b) // 2}H", b))
    while total >> 16:
        total = (total & 0xffff) + (total >> 16)
    return ~total & 0xffff


def ip_packet(sender, to, protocol, data, ttl=64, flags=0x4000, damage=False):
    header = struct.pack(">BBHHHBBH4s4s", 0x45, 0, 20 + len(data), 7, flags, ttl, protocol, 0,
                         ip(sender), ip(to))
    sum = checksum(header) ^ (1 if damage else 0)
    return header[:10] + struct.pack(">H", sum) + header[12:] + data


def icmp(type, id, seq, data, damage=False):
    m = struct.pack(">BBHHH", type, 0, 0, id, seq) + data
    sum = checksum(m) ^ (1 if damage else 0)
    return m[:2] + struct.pack(">H", sum) + m[4:]


class FakeNetwork:
    """The other end of the card: a UDP socket. A thread keeps every frame
    hobby_os sends, and answers its ARP questions about `answers`' IPs."""

    def __init__(self):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.port = self.sock.getsockname()[1]
        free = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        free.bind(("127.0.0.1", 0))
        self.qemu_port = free.getsockname()[1]          # (Free: QEMU's.)
        free.close()
        self.frames = []
        self.answers = {}               # IP (text) -> MAC (bytes)
        self.pings = {}                 # IP (text) -> the TTL of its replies
        self.lock = threading.Lock()
        threading.Thread(target=self.listen, daemon=True).start()

    def netdev(self):
        return (f"dgram,id=net0,local.type=inet,local.host=127.0.0.1,"
                f"local.port={self.qemu_port},remote.type=inet,remote.host=127.0.0.1,"
                f"remote.port={self.port}")

    def listen(self):
        while True:
            f, _ = self.sock.recvfrom(2048)
            with self.lock:
                self.frames.append(f)
            if f[12:14] == b"\x08\x06" and f[20:22] == b"\x00\x01":    # A question:
                asked = socket.inet_ntoa(f[38:42])                  # ours?
                if asked in self.answers:
                    mac = self.answers[asked]
                    self.send(frame(f[6:12], mac, 0x0806,
                                    arp(2, mac, asked, f[22:28], socket.inet_ntoa(f[28:32]))))
            if f[12:14] == b"\x08\x00" and f[23] == 1 and f[34] == 8:    # A ping:
                to = socket.inet_ntoa(f[30:34])                       # answer?
                if to in self.pings:
                    m = f[34:]
                    self.send(frame(f[6:12], f[0:6], 0x0800,
                                    ip_packet(to, socket.inet_ntoa(f[26:30]), 1,
                                              icmp(0, *struct.unpack(">HH", m[4:8]), m[8:]),
                                              ttl=self.pings[to])))

    def send(self, f):
        self.sock.sendto(f, ("127.0.0.1", self.qemu_port))

    def take(self):
        """The frames received since the last take."""
        with self.lock:
            frames, self.frames = self.frames, []
        return frames

    def wait(self, test, seconds=2):
        """Wait for a frame for which test(frame) is true -> it, or None."""
        end = time.time() + seconds
        while time.time() < end:
            for f in self.take():
                if test(f):
                    return f
            time.sleep(0.02)
        return None


def user_network(image):
    m = Machine(image)
    try:
        check("the card, found at boot",
              "Network: virtio-net, 52:54:00:12:34:56, 10.0.2.15" in m.boot_text, m.boot_text)
        out = m.command("arp 10.0.2.2")
        check("arp 10.0.2.2: QEMU's router",
              re.fullmatch(r"10\.0\.2\.2 is at 52:55:0a:00:02:02 \(\d+ ms\)\n", out), out)
        out = m.command("arp 10.0.2.3")
        check("arp 10.0.2.3: its DNS server",
              re.fullmatch(r"10\.0\.2\.3 is at 52:55:0a:00:02:03 \(\d+ ms\)\n", out), out)
        out = m.command("arp 10.0.2.99")
        check("arp 10.0.2.99: nobody", out == "10.0.2.99: no answer\n", out)
        out = m.command("ping 10.0.2.2 2")
        check("ping 10.0.2.2: QEMU's router answers", re.fullmatch(
            r"(reply from 10\.0\.2\.2: seq [12], ttl 255, \d+\.\d\d\d ms\n){2}2 sent, 2 received\n",
            out), out)
        m.command("ping 10.0.2.3 1")
        out = m.command("net")
        check("net: the card, the addresses, the ARP cache", out ==
              "Card     52:54:00:12:34:56\n"
              "Address  10.0.2.15, mask 255.255.255.0, gateway 10.0.2.2\n"
              "Frames   6 sent, 5 received (0 ignored)\n"
              "ARP cache\n"
              "  10.0.2.2  52:55:0a:00:02:02\n"
              "  10.0.2.3  52:55:0a:00:02:03\n", out)
        for line, message in [("arp", "no address"), ("arp 10.0.2", "3 numbers"),
                              ("arp 10.0.2.256", "256"), ("arp 10.0.2.2x", "a letter")]:
            out = m.command(line)
            check(f"{line}: {message}",
                  out == "Usage: arp <address>, for example: arp 10.0.2.2\n", out)
        for line, message in [("ping", "no address"), ("ping 10.0.2.2 0", "0 times"),
                              ("ping 10.0.2.2 101", "101 times"), ("ping 10.0.2.2 x", "x times")]:
            out = m.command(line)
            check(f"{line}: {message}",
                  out == "Usage: ping <address> [count], for example: ping 10.0.2.2\n", out)
        out = m.command("ping 10.0.2.99 1")
        check("ping 10.0.2.99: nobody to send it to",
              out == "seq 1: can't send it (no answer to ARP)\n1 sent, 0 received\n", out)
    finally:
        m.stop()


def our_network(image):
    net = FakeNetwork()
    m = Machine(image, netdev=net.netdev())
    try:
        them = bytes.fromhex("020000000007")
        net.take()
        net.send(frame(BROADCAST, them, 0x0806, arp(1, them, "10.0.2.7", b"\0" * 6, "10.0.2.15")))
        answer = net.wait(lambda f: f[12:14] == b"\x08\x06")
        check("it answers \"who has 10.0.2.15?\"", answer is not None and
              answer[:42] == frame(them, OUR_MAC, 0x0806,
                                   arp(2, OUR_MAC, "10.0.2.15", them, "10.0.2.7"))
              and len(answer) == 60, answer and answer.hex())
        net.send(frame(BROADCAST, them, 0x0806, arp(1, them, "10.0.2.7", b"\0" * 6, "10.0.2.16")))
        check("...and not \"who has 10.0.2.16?\"", net.wait(lambda f: True, 0.5) is None)

        net.send(frame(bytes.fromhex("020000000099"), them, 0x0806, b"x" * 28))
        net.send(frame(BROADCAST, them, 0x86dd, b"an IPv6 packet: not yet"))
        net.send(frame(BROADCAST, them, 0x0806, b"short"))
        time.sleep(0.3)
        out = m.command("net")
        check("frames for another card, of an unknown type, too short: ignored",
              "Frames   1 sent, 5 received (3 ignored)\n" in out, out)
        check("...and 10.0.2.7, which asked, is in the cache",
              "  10.0.2.7  02:00:00:00:00:07\n" in out, out)

        net.answers["10.0.2.8"] = bytes.fromhex("020000000008")
        net.take()
        out = m.command("arp 10.0.2.8")
        check("arp 10.0.2.8: asks, gets the answer",
              re.fullmatch(r"10\.0\.2\.8 is at 02:00:00:00:00:08 \(\d+ ms\)\n", out), out)
        asked = [f for f in net.take() if f[12:14] == b"\x08\x06"]
        check("...the question: to everyone, from us, about 10.0.2.8", len(asked) == 1 and
              asked[0][:42] == frame(BROADCAST, OUR_MAC, 0x0806,
                                     arp(1, OUR_MAC, "10.0.2.15", b"\0" * 6, "10.0.2.8")),
              [f.hex() for f in asked])
        start = time.time()
        out = m.command("arp 10.0.2.9")
        check("arp 10.0.2.9: no answer, after a second",
              out == "10.0.2.9: no answer\n" and 0.9 < time.time() - start < 5, out)

        # Step 40: IP and ping.
        data = bytes(range(40))
        def ping_us(what, **damage):
            net.take()
            packet = ip_packet("10.0.2.7", "10.0.2.15", 1, icmp(8, 0x1234, 5, data,
                               damage=damage.pop("icmp", False)), **damage)
            net.send(frame(OUR_MAC, them, 0x0800, packet))
            return net.wait(lambda f: f[12:14] == b"\x08\x00", 1)

        reply = ping_us("a good ping")
        expected = ip_packet("10.0.2.15", "10.0.2.7", 1, icmp(0, 0x1234, 5, data))
        check("it answers a ping: the same id, seq and data, from 10.0.2.15",
              reply is not None and reply[:14] == frame(them, OUR_MAC, 0x0800, b"")
              and reply[14:18] == expected[:4] and reply[20:24] == expected[6:10]
              and reply[26:] == expected[12:]
              and checksum(reply[14:34]) == 0, reply and reply.hex())
        check("...a damaged IP header: no answer", ping_us("", damage=True) is None)
        check("...a damaged ICMP message: no answer", ping_us("", icmp=True) is None)
        check("...a fragment: no answer", ping_us("", flags=0x2000) is None)
        net.take()
        net.send(frame(OUR_MAC, them, 0x0800,
                       ip_packet("10.0.2.7", "10.0.2.16", 1, icmp(8, 1, 1, data))))
        check("...a packet for 10.0.2.16: no answer", net.wait(lambda f: True, 0.5) is None)

        net.pings["10.0.2.8"] = 64
        net.take()
        out = m.command("ping 10.0.2.8 2")
        check("ping 10.0.2.8: two replies", re.fullmatch(
            r"reply from 10\.0\.2\.8: seq 1, ttl 64, \d+\.\d{3} ms\n"
            r"reply from 10\.0\.2\.8: seq 2, ttl 64, \d+\.\d{3} ms\n2 sent, 2 received\n", out), out)
        sent = [f for f in net.take() if f[12:14] == b"\x08\x00"]
        check("...its echo requests: good checksums, TTL 64, \"don't fragment\"",
              len(sent) == 2 and all(checksum(f[14:34]) == 0 and checksum(f[34:]) == 0
                                     and f[22] == 64 and f[20:22] == b"\x40\x00"
                                     and f[34] == 8 and len(f) == 14 + 20 + 64 for f in sent),
              [f.hex() for f in sent])

        router = bytes.fromhex("020000000002")
        net.answers["10.0.2.2"] = router
        net.pings["8.8.8.8"] = 57
        net.take()
        out = m.command("ping 8.8.8.8 1")
        check("ping 8.8.8.8: through the router",
              re.fullmatch(r"reply from 8\.8\.8\.8: seq 1, ttl 57, \d+\.\d{3} ms\n1 sent, "
                           r"1 received\n", out), out)
        sent = [f for f in net.take() if f[12:14] == b"\x08\x00"]
        check("...sent to the router's card, for 8.8.8.8",
              len(sent) == 1 and sent[0][:6] == router and sent[0][30:34] == ip("8.8.8.8"),
              [f.hex() for f in sent])
        out = m.command("ping 10.0.2.9 1")
        check("ping 10.0.2.9: no answer to ARP",
              out == "seq 1: can't send it (no answer to ARP)\n1 sent, 0 received\n", out)
        net.answers["10.0.2.9"] = bytes.fromhex("020000000009")
        out = m.command("ping 10.0.2.9 1")
        check("ping 10.0.2.9: no reply", out == "seq 1: no reply\n1 sent, 0 received\n", out)
    finally:
        m.stop()


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_net_")
    try:
        image = os.path.join(tmp, "disk.img")
        subprocess.check_call([sys.executable, MKFS, "--new", image, HELLO_TXT],
                              stdout=subprocess.DEVNULL)
        user_network(image)
        our_network(image)
    finally:
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} network tests failed")
    print("All the network tests passed")


if __name__ == "__main__":
    main()
