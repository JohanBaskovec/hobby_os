#!/usr/bin/env python3
"""net.py - test the network (steps 39 to 41), in hobby_os.

    python3 tests/net.py            (make test runs it too)

Two networks:

- QEMU's user-mode network, the one "make run" gives: hobby_os asks for
  the router's MAC address (arp 10.0.2.2), and the DNS server's, and
  pings them. Then programs use UDP (step 41): host asks a DNS server made
  here, on this computer (which QEMU's router stands for, as 10.0.2.2);
  udp talks to an echo server made here, and is one, which we reach
  through a port QEMU forwards.
- a network made here: QEMU sends each frame the card sends to a UDP
  socket of ours, and gives the card each datagram we send it (-netdev
  dgram). So this script plays the other computers, and sees every frame:
  it asks hobby_os who has 10.0.2.15, checks the answer, and answers
  hobby_os's own questions about 10.0.2.8. It pings hobby_os, with good
  packets and damaged ones, and answers its pings, through a router too.
  It sends UDP datagrams to udp -l, damaged ones too, and answers udp's.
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
PROGRAMS = [os.path.join(ROOT, "build", "user", p) for p in ("host", "udp")]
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


def udp(sender, to, sport, dport, data, sum=None):
    """A UDP datagram, with its checksum (or sum, to damage it)."""
    d = struct.pack(">HHHH", sport, dport, 8 + len(data), 0) + data
    if sum is None:
        sum = checksum(udp_pseudo(sender, to, len(d)) + d) or 0xffff
    return d[:6] + struct.pack(">H", sum) + d[8:]


def udp_pseudo(sender, to, length):
    return ip(sender) + ip(to) + struct.pack(">BBH", 0, 17, length)


def udp_in(f):
    """A frame's UDP datagram, if it holds one: (from IP, to IP, datagram)."""
    if f[12:14] != b"\x08\x00" or f[23] != 17:
        return None
    total = struct.unpack(">H", f[16:18])[0]
    return socket.inet_ntoa(f[26:30]), socket.inet_ntoa(f[30:34]), f[34:14 + total]


def free_port():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def dns_name(name):
    return b"".join(bytes([len(l)]) + l.encode() for l in name.split(".")) + b"\0"


class FakeDns:
    """A DNS server, on this computer: hobby_os reaches it as 10.0.2.2.
    It knows hobby.test, and www.hobby.test, another name for it; it
    doesn't answer lost.test's first question (UDP may lose it)."""

    def __init__(self):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.port = self.sock.getsockname()[1]
        self.questions = []
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            q, sender = self.sock.recvfrom(2048)
            self.questions.append(q)
            labels, at = [], 12
            while q[at]:
                labels.append(q[at + 1:at + 1 + q[at]].decode())
                at += 1 + q[at]
            name, question = ".".join(labels), q[12:at + 5]
            a = lambda address: b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 300, 4) + ip(address)
            if name == "hobby.test":
                answers = [a("10.1.2.3"), a("10.1.2.4")]
            elif name == "www.hobby.test":      # The CNAME's data: "hobby",
                answers = [b"\xc0\x0c" + struct.pack(">HHIH", 5, 1, 300, 2) + b"\xc0\x10",
                           b"\xc0\x10" + struct.pack(">HHIH", 1, 1, 300, 4) + ip("10.1.2.3")]
            elif name == "lost.test":           # in the question, onwards.
                if self.questions.count(q) == 1:
                    continue
                answers = [a("10.9.9.9")]
            else:
                answers = None
            flags = 0x8180 if answers is not None else 0x8183   # 3: no such name
            answers = answers or []
            self.sock.sendto(q[:2] + struct.pack(">HHHH", flags, 1, len(answers), 0)
                             + b"\0\0" + question + b"".join(answers), sender)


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
        self.echoes = set()             # (IP, port): UDP echo, in capitals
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

            got = udp_in(f)
            if got and (got[1], struct.unpack(">H", got[2][2:4])[0]) in self.echoes:
                sender, to, d = got
                self.send(frame(f[6:12], f[0:6], 0x0800, ip_packet(to, sender, 17, udp(
                    to, sender, *struct.unpack(">HH", d[2:4] + d[0:2]), d[8:].upper()))))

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
    forwarded = free_port()             # The host's port, for hobby_os's 7.
    m = Machine(image, netdev=f"user,id=net0,hostfwd=udp:127.0.0.1:{forwarded}-:7")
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
        user_udp(m, forwarded)
    finally:
        m.stop()


def user_udp(m, forwarded):
    """Step 41: host and udp, on QEMU's network."""
    dns = FakeDns()
    server = f" 10.0.2.2 {dns.port}"
    out = m.command("host hobby.test" + server)
    check("host hobby.test: its two addresses", out ==
          "hobby.test has address 10.1.2.3\nhobby.test has address 10.1.2.4\n", out)
    q = dns.questions[-1:]
    check("...the question: id, recursion desired, 1 question, the name, type A",
          q == [struct.pack(">HHHHHH", 0x4842, 0x0100, 1, 0, 0, 0) + dns_name("hobby.test")
                + struct.pack(">HH", 1, 1)], q)
    out = m.command("host www.hobby.test" + server)
    check("host www.hobby.test: another name (pointers in the names)", out ==
          "www.hobby.test is another name for hobby.test\n"
          "hobby.test has address 10.1.2.3\n", out)
    start = time.time()
    out = m.command("host lost.test" + server)
    check("host lost.test: the first question lost, it asks again",
          out == "lost.test has address 10.9.9.9\n" and time.time() - start > 1.5, out)
    out = m.command("host nope.test" + server)
    check("host nope.test: no such name",
          out == "host: nope.test: no such name\n[exited with code 1]\n", out)
    for line in ["host", "host a..b", "host hobby.test 10.0.2", "host hobby.test 10.0.2.2 0",
                 "host " + "x" * 64 + ".test"]:
        out = m.command(line)
        check(f"{line[:30]}: usage", out ==
              "Usage: host <name> [server [port]], for example: host example.com\n"
              "[exited with code 2]\n", out)

    echo = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)     # An echo server
    echo.bind(("127.0.0.1", 0))                                 # that answers
    def serve():                                                # in capitals.
        while True:
            d, sender = echo.recvfrom(2048)
            echo.sendto(d.upper(), sender)
    threading.Thread(target=serve, daemon=True).start()
    out = m.command(f"udp 10.0.2.2 {echo.getsockname()[1]} < lines.txt")
    check("udp 10.0.2.2: a datagram per line, and the answers", out == "HELLO\nUDP\n", out)
    start = time.time()
    out = m.command(f"udp 10.0.2.2 {free_port()} < lines.txt")
    check("...to a port where nobody listens: no answers, 2 s each",
          out == "(no answer)\n(no answer)\n" and 3.5 < time.time() - start < 10, out)
    for line in ["udp", "udp 10.0.2.2", "udp 10.0.2.2 0", "udp -l", "udp -l 70000"]:
        out = m.command(line)
        check(f"{line}: usage", out == "Usage: udp <address> <port>, or udp -l <port>\n"
              "[exited with code 2]\n", out)

    them = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    them.settimeout(3)
    for attempt in ["udp -l 7: an echo server, reached through a forwarded port",
                    "...again: the port was given back when it stopped"]:
        m.send("udp -l 7\r")
        out = m.expect(rb"Listening on port 7\r\n")
        them.sendto(b"hello, hobby", ("127.0.0.1", forwarded))
        try:
            back = them.recvfrom(2048)[0]
        except socket.timeout:
            back = None
        shown = m.expect(rb"hello, hobby\r\n")
        check(attempt, out is not None and back == b"hello, hobby" and shown is not None, back)
        m.send("\x03")
        m.wait_prompt(0)
    out = m.command("udp -l 7 > log.txt &")
    pid = re.search(r"pid (\d+)", out or "")
    out = m.command("udp -l 7")
    check("two listening on port 7: no",
          out == "udp: that port is taken\n[exited with code 1]\n", out)
    if pid:
        m.command("kill " + pid.group(1))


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
        our_udp(m, net, them)
    finally:
        m.stop()


def our_udp(m, net, them):
    """Step 41: UDP datagrams, made here, to udp -l and from udp."""
    m.send("udp -l 7\r")
    m.expect(rb"Listening on port 7\r\n")
    def to_us(data=b"hi", port=7, bad_length=False, **kwargs):
        net.take()
        d = udp("10.0.2.7", "10.0.2.15", 5000, port, data, **kwargs)
        if bad_length:
            d = d[:4] + struct.pack(">H", 100) + d[6:]
        net.send(frame(OUR_MAC, them, 0x0800, ip_packet("10.0.2.7", "10.0.2.15", 17, d)))
        f = net.wait(lambda f: udp_in(f) is not None, 1)
        return f and udp_in(f)
    back = to_us()
    check("udp -l 7: it sends a datagram back, ports swapped, a good checksum",
          back is not None and back[:2] == ("10.0.2.15", "10.0.2.7")
          and back[2][:6] == struct.pack(">HHH", 7, 5000, 10) and back[2][8:] == b"hi"
          and checksum(udp_pseudo("10.0.2.15", "10.0.2.7", 10) + back[2]) == 0,
          back)
    check("...a damaged datagram: nothing", to_us(sum=0x1234) is None)
    check("...too short for its length: nothing", to_us(bad_length=True) is None)
    check("...to port 8, where nobody listens: nothing", to_us(port=8) is None)
    back = to_us(data=b"no checksum", sum=0)
    check("...checksum 0, \"none\": it's taken", back is not None
          and back[2][8:] == b"no checksum", back)
    shown = m.expect(rb"hi\r\nno checksum\r\n")
    check("...it printed the two it took", shown is not None, m.out)
    m.send("\x03")
    m.wait_prompt(0)

    net.echoes.add(("10.0.2.8", 7777))
    net.take()
    out = m.command("udp 10.0.2.8 7777 < lines.txt")
    check("udp 10.0.2.8 7777: two lines, two answers", out == "HELLO\nUDP\n", out)
    sent = [udp_in(f) for f in net.take() if udp_in(f)]
    ok = len(sent) == 2
    for (sender, to, d), line in zip(sent, [b"hello\n", b"udp\n"]):
        sport, dport, length = struct.unpack(">HHH", d[:6])
        ok = ok and (sender, to, dport, length, d[8:]) == ("10.0.2.15", "10.0.2.8", 7777,
                                                           8 + len(line), line) \
            and sport >= 49152 and checksum(udp_pseudo(sender, to, length) + d) == 0
    check("...from a port of ours, 49152 or more: good datagrams", ok, sent)
    out = m.command("udp 10.0.2.8 7778 < lines.txt")
    check("...to 10.0.2.8 7778, no echo: no answer", out == "(no answer)\n(no answer)\n", out)


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_net_")
    try:
        image = os.path.join(tmp, "disk.img")
        lines = os.path.join(tmp, "lines.txt")
        with open(lines, "w") as f:
            f.write("hello\nudp\n")
        subprocess.check_call([sys.executable, MKFS, "--new", image, HELLO_TXT, lines]
                              + PROGRAMS, stdout=subprocess.DEVNULL)
        user_network(image)
        our_network(image)
    finally:
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} network tests failed")
    print("All the network tests passed")


if __name__ == "__main__":
    main()
