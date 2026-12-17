#!/usr/bin/env python3
"""net.py - test the network (steps 39 to 42), in hobby_os.

    python3 tests/net.py            (make test runs it too)

Two networks:

- QEMU's user-mode network, the one "make run" gives: hobby_os asks for
  the router's MAC address (arp 10.0.2.2), and the DNS server's, and
  pings them. Then programs use UDP (step 41): host asks a DNS server made
  here, on this computer (which QEMU's router stands for, as 10.0.2.2);
  udp talks to an echo server made here, and is one, which we reach
  through a port QEMU forwards. And TCP (step 42): get fetches pages from
  a web server made here, and serve serves its disk to us.
- a network made here: QEMU sends each frame the card sends to a UDP
  socket of ours, and gives the card each datagram we send it (-netdev
  dgram). So this script plays the other computers, and sees every frame:
  it asks hobby_os who has 10.0.2.15, checks the answer, and answers
  hobby_os's own questions about 10.0.2.8. It pings hobby_os, with good
  packets and damaged ones, and answers its pings, through a router too.
  It sends UDP datagrams to udp -l, damaged ones too, and answers udp's.
  It plays TCP's other end, a segment at a time, for get and for serve:
  it loses segments, sends them out of order, and keeps its window small.

And (step 46) logging in: remote, login and sh, on QEMU's network, through
a port it forwards, as you would with nc. And (step 89) chat: five
connections from here at once, and chat's own console.
"""

import functools
import http.server
import os
import random
import re
import shutil
import socket
import struct
import select
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from types import SimpleNamespace

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS                 # tools/machine.py

HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")
INDEX_HTML = os.path.join(ROOT, "disk", "index.html")
PROGRAMS = [os.path.join(ROOT, "build", "user", p)
            for p in ("host", "udp", "get", "serve", "remote", "login", "sh", "ps", "spin", "adduser", "whoami", "pwd", "echo", "rm",
                      "cat", "wc", "nc", "chat", "dhcp")]
FIN, SYN, RST, PSH, ACK = 1, 2, 4, 8, 16       # TCP's flags
OUR_MAC = bytes.fromhex("525400123456")         # QEMU's card, by default
OTHER_MAC = bytes.fromhex("525400123457")       # another one (step 126)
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


def udp_pseudo(sender, to, length, protocol=17):
    return ip(sender) + ip(to) + struct.pack(">BBH", 0, protocol, length)


def tcp(sender, to, sport, dport, seq, ack, flags, window=8192, data=b"", options=b"",
        damage=False):
    """A TCP segment, with its checksum (damaged, if damage)."""
    size = 20 + len(options)
    h = struct.pack(">HHIIBBHHH", sport, dport, seq, ack, size // 4 << 4, flags, window, 0, 0)
    sum = checksum(udp_pseudo(sender, to, size + len(data), 6) + h + options + data) ^ damage
    return h[:16] + struct.pack(">H", sum) + h[18:] + options + data


def tcp_in(f):
    """A frame's TCP segment, if it holds one, as fields."""
    if f[12:14] != b"\x08\x00" or f[23] != 6:
        return None
    total = struct.unpack(">H", f[16:18])[0]
    seg = f[34:14 + total]
    sport, dport, seq, ack, size, flags, window = struct.unpack(">HHIIBBH", seg[:16])
    size = (size >> 4) * 4
    sender, to = socket.inet_ntoa(f[26:30]), socket.inet_ntoa(f[30:34])
    return SimpleNamespace(sender=sender, to=to, sport=sport, dport=dport, seq=seq, ack=ack,
                           flags=flags, window=window, options=seg[20:size], data=seg[size:],
                           ok=checksum(udp_pseudo(sender, to, len(seg), 6) + seg) == 0)


def udp_in(f):
    """A frame's UDP datagram, if it holds one: (from IP, to IP, datagram)."""
    if f[12:14] != b"\x08\x00" or f[23] != 17:
        return None
    total = struct.unpack(">H", f[16:18])[0]
    return socket.inet_ntoa(f[26:30]), socket.inet_ntoa(f[30:34]), f[34:14 + total]


def free_port(kind=socket.SOCK_DGRAM):
    s = socket.socket(socket.AF_INET, kind)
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
        """Wait for a frame for which test(frame) is true -> it, or None.
        The frames before it are dropped; the ones after it are kept."""
        end = time.time() + seconds
        while time.time() < end:
            frames = self.take()
            for i, f in enumerate(frames):
                if test(f):
                    with self.lock:
                        self.frames = frames[i + 1:] + self.frames
                    return f
            time.sleep(0.02)
        return None


def user_network(image, www):
    forwarded = free_port()             # The host's port, for hobby_os's 7,
    web = free_port(socket.SOCK_STREAM)         # and its web server's 80,
    login = free_port(socket.SOCK_STREAM)       # and remote's 23,
    talk = free_port(socket.SOCK_STREAM)        # and nc -l 7000's.
    m = Machine(image, netdev=f"user,id=net0,hostfwd=udp:127.0.0.1:{forwarded}-:7,"
                              f"hostfwd=tcp:127.0.0.1:{web}-:80,"
                              f"hostfwd=tcp:127.0.0.1:{login}-:23,"
                              f"hostfwd=tcp:127.0.0.1:{talk}-:7000")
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
              "Address  10.0.2.15, mask 255.255.255.0, gateway 10.0.2.2, DNS 10.0.2.3\n"
              "Frames   6 sent, 5 received (0 ignored)\n"
              "TCP      0 sent again (0 after duplicate ACKs), 0 kept after a hole\n"
              "ARP cache\n"
              "  10.0.2.2  52:55:0a:00:02:02\n"
              "  10.0.2.3  52:55:0a:00:02:03\n", out)
        out = m.command("ping 10.0.2.15 1")
        check("ping 10.0.2.15: ourselves, through the loopback (step 116)", re.fullmatch(
            r"reply from 10\.0\.2\.15: seq 1, ttl \d+, \d+\.\d\d\d ms\n1 sent, 1 received\n",
            out), out)
        for line, message in [("arp", "no address"), ("arp 10.0.2", "3 numbers"),
                              ("arp 10.0.2.256", "256"), ("arp 10.0.2.2x", "a letter")]:
            out = m.command(line)
            check(f"{line}: {message}",
                  out == "Usage: arp <address>, for example: arp 10.0.2.2\n", out)
        for line, message in [("ping", "no address"), ("ping 10.0.2.2 0", "0 times"),
                              ("ping 10.0.2.2 101", "101 times"), ("ping 10.0.2.2 x", "x times")]:
            out = m.command(line)
            check(f"{line}: {message}",
                  out == "Usage: ping <address or machine> [count], for example: ping 10.0.2.2\n", out)
        out = m.command("ping 10.0.2.99 1")
        check("ping 10.0.2.99: nobody to send it to",
              out == "seq 1: can't send it (no answer to ARP)\n1 sent, 0 received\n", out)
        user_udp(m, forwarded)
        user_tcp(m, web, www)
        user_outside(m)
        user_remote(m, login)
        user_nc(m, talk)
        user_chat(m, talk)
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
        m.expect(rb"exited with code 255\]\r\n")


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


def fetch(url, data=None):
    """GET (or POST data) -> (status, body)."""
    try:
        with urllib.request.urlopen(url, data=data, timeout=10) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()
    except OSError as e:
        return None, str(e)


def raw_get(port, path):
    """GET path as is (urllib would clean it up) -> (status, body)."""
    with socket.create_connection(("127.0.0.1", port), timeout=10) as c:
        c.sendall(b"GET " + path + b" HTTP/1.0\r\n\r\n")
        answer = b""
        while chunk := c.recv(4096):
            answer += chunk
    head, _, body = answer.partition(b"\r\n\r\n")
    return int(head.split()[1]) if head else None, body


def user_tcp(m, web, www):
    """Step 42: get and serve, on QEMU's network."""
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0),
                                             functools.partial(Quiet, directory=www))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    at = f"10.0.2.2:{server.server_address[1]}"
    small = open(os.path.join(www, "small.txt")).read()
    big = open(os.path.join(www, "big.txt")).read()
    out = m.command(f"get http://{at}/small.txt")
    check("get http://10.0.2.2:<port>/small.txt: a page from this computer", out == small, out)
    out = m.command(f"get {at}/big.txt")
    check(f"get .../big.txt: {len(big)} bytes, in many segments", out == big,
          (out or "")[-300:])
    out = m.command(f"get -h {at}/nope.txt")
    check("get -h .../nope.txt: the headers too, and the status, 404",
          (out or "").startswith("HTTP/1.0 404 ") and "\r\nContent-Type: text/html" in out
          and out.endswith("</html>\nget: 10.0.2.2: 404 File not found\n[exited with code 1]\n"),
          out)
    out = m.command(f"get 10.0.2.2:{free_port(socket.SOCK_STREAM)}/")
    check("get, where nobody listens: connection refused",
          out == "get: 10.0.2.2: connection refused\n[exited with code 1]\n", out)
    for line in ["get", "get http://", "get 10.0.2.2:0/", "get 10.0.2.2:x/", "get a b"]:
        out = m.command(line)
        check(f"{line}: usage", out == "Usage: get [-h] <url>, for example: get example.com\n"
              "[exited with code 2]\n", out)

    m.send("serve\r")
    out = m.expect(rb"Serving the files here on port 80\r\n")
    url = f"http://127.0.0.1:{web}"
    answers = [fetch(url + "/"), fetch(url + "/hello.txt"), fetch(url + "/big.txt"),
               fetch(url + "/nope.txt"), raw_get(web, b"/../hello.txt"),
               fetch(url + "/hello.txt", data=b"x=1")]
    check("serve: index.html, hello.txt, big.txt, through a forwarded port",
          out is not None and answers[:3] == [(200, open(INDEX_HTML, "rb").read()),
                                              (200, open(HELLO_TXT, "rb").read()),
                                              (200, big.encode())],
          [(a, b[:60]) for a, b in answers[:3]])
    check("...a file it doesn't have: 404", answers[3][0] == 404, answers[3])
    check("...a path with ..: 400", answers[4][0] == 400, answers[4])
    check("...a POST: 405", answers[5][0] == 405, answers[5])
    slow = socket.create_connection(("127.0.0.1", web), timeout=10)
    slow.sendall(b"GET /hel")                   # Half a request: its serve
    time.sleep(0.5)                             # waits for the rest...
    other = fetch(url + "/hello.txt")
    slow.sendall(b"lo.txt HTTP/1.0\r\n\r\n")
    answer = b""
    while chunk := slow.recv(4096):
        answer += chunk
    slow.close()
    check("...a slow browser doesn't hold the others up: a serve per connection (step 43)",
          other == (200, open(HELLO_TXT, "rb").read())
          and answer.endswith(open(HELLO_TXT, "rb").read()), (other, answer[:60]))
    log = m.expect(rb"POST /hello.txt 405 Method Not Allowed\r\n")
    check("...what it printed, a line per request", log is not None and
          f"GET / 200 ({os.path.getsize(INDEX_HTML)} bytes)\r\n"
          f"GET /hello.txt 200 ({os.path.getsize(HELLO_TXT)} bytes)\r\n"
          f"GET /big.txt 200 ({len(big)} bytes)\r\n"
          "GET /nope.txt 404 Not Found\r\n" in log, log)
    m.expect(rb"GET /hello.txt 200 \(\d+ bytes\)\r\nGET /hello.txt 200 \(\d+ bytes\)\r\n")
    m.send("\x03")
    m.wait_prompt(0)
    out = m.command("serve > log.txt &")
    pid = re.search(r"pid (\d+)", out or "")
    out = m.command("serve")
    check("two servers on port 80: no",
          out == "serve: that port is taken\n[exited with code 1]\n", out)
    out = m.command("net")
    check("net: the sockets", "Sockets\n  TCP 10.0.2.15:80 LISTEN\n" in (out or ""), out)
    if pid:
        m.command("kill " + pid.group(1))
        m.expect(rb"exited with code 255\]\r\n")


def user_nc(m, talk):
    """Step 79: nc, a TCP connection typed into and printed."""
    def server(serve):
        """A TCP server on this computer (10.0.2.2 to hobby_os), on a
        thread: serve(connection), for each -> its port."""
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        s.bind(("127.0.0.1", 0))
        s.listen()
        def loop():
            while True:
                c, _ = s.accept()
                with c:
                    serve(c)
        threading.Thread(target=loop, daemon=True).start()
        return s.getsockname()[1]

    def greet(c):
        c.sendall(b"hello from the host\n")
    def shout(c):                       # Each line back in capitals, until
        c.settimeout(1.5)               # "quit", or 1.5 s of silence.
        got = b""
        try:
            while True:
                chunk = c.recv(4096)
                if not chunk:           # Their FIN (step 86): they're done,
                    c.sendall(b"BYE, YOU'RE DONE\n")    # but still read.
                    return
                got += chunk
                while b"\n" in got:
                    line, got = got.split(b"\n", 1)
                    if line == b"quit":
                        raise socket.timeout
                    c.sendall(line.upper() + b"\n")
        except socket.timeout:
            c.sendall(b"BYE\n")

    def later(c):                       # A line, another a second later.
        c.sendall(b"first\n")
        time.sleep(1)
        c.sendall(b"second\n")

    greeter, shouter, waiter = server(greet), server(shout), server(later)
    out = m.command(f"nc 10.0.2.2 {greeter}")
    check("nc 10.0.2.2: what the other end sends, until it closes",
          out == "hello from the host\n", out)
    m.send(f"nc 10.0.2.2 {shouter}\r")
    m.send("hello\r")
    shown = m.expect(rb"HELLO\r\n")
    m.send("quit\r")
    rest = m.wait_prompt(0)
    check("...typing: each line sent, and the answers printed",
          shown is not None and rest is not None and b"BYE\r\n" in rest
          and b"exited" not in rest, (shown, rest))
    m.send(f"nc 10.0.2.2 {waiter}\r")      # Step 85: poll. What arrives is
    first = m.expect(rb"first\r\n")         # printed while a line is half
    m.send("abc")                           # typed...
    second = m.expect(rb"second\r\n")
    rest = m.wait_prompt(0)
    m.send("cat\r")                         # ...and when nc ends, the half
    m.send("ok\r")                          # line is gone: the next program
    m.send("\x04")                          # that reads the keyboard starts
    out = m.wait_prompt(0)                  # afresh.
    check("...what arrives is printed while we type, and a line left half "
          "typed isn't the next program's", first is not None and second is not None
          and rest is not None and out is not None and b"ok\r\nok\r\n" in out
          and b"abc" not in out, (first, second, rest, out))
    out = m.command(f"nc 10.0.2.2 {shouter} < lines.txt")
    check("...from a file: at its end, nc says it's done (shutdown: FIN), and prints "
          "until the other end closes", out == "HELLO\nUDP\nBYE, YOU'RE DONE\n", out)
    m.send(f"nc 10.0.2.2 {shouter}\r")
    m.send("hi\r")
    shown = m.expect(rb"HI\r\n")
    m.send("\x04")                          # Ctrl-D: the same, typed.
    rest = m.wait_prompt(0)
    check("...Ctrl-D: the other end is told, and its answer printed",
          shown is not None and rest is not None and b"BYE, YOU'RE DONE\r\n" in rest
          and b"exited" not in rest, (shown, rest))
    out = m.command(f"nc 10.0.2.2 {free_port(socket.SOCK_STREAM)}")
    check("...where nobody listens: connection refused",
          out == "nc: 10.0.2.2: connection refused\n[exited with code 1]\n", out)
    for line in ["nc", "nc 10.0.2.2", "nc 10.0.2.2 0", "nc -l", "nc -l 70000", "nc a 1 2"]:
        out = m.command(line)
        check(f"{line}: usage", out == "Usage: nc <address> <port>, or nc -l <port>\n"
              "[exited with code 2]\n", out)

    m.send("nc -l 7000\r")
    out = m.expect(rb"Listening on port 7000\r\n")
    them = socket.create_connection(("127.0.0.1", talk), timeout=10)
    them.sendall(b"ping\n")
    shown = m.expect(rb"ping\r\n")
    m.send("pong\r")
    back = receive(them, b"\n")
    them.close()
    rest = m.wait_prompt(0)
    check("nc -l 7000: a connection from this computer, through a forwarded port, "
          "both ways", out is not None and shown is not None and back == "pong\n"
          and rest is not None and b"exited" not in rest, (out, shown, back, rest))
    m.send("nc -l 7000\r")
    out = m.expect(rb"Listening on port 7000\r\n")
    them = socket.create_connection(("127.0.0.1", talk), timeout=10)
    them.sendall(b"ping\n")
    shown = m.expect(rb"ping\r\n")
    m.send("\x03")
    rest = m.wait_prompt(0)
    them.settimeout(5)
    try:
        gone = them.recv(100)           # b"": closed (FIN)
    except ConnectionResetError:
        gone = b""                      # closed too (RST)
    except socket.timeout:
        gone = None
    them.close()
    check("...again (the port was given back), and Ctrl-C: nc stopped, "
          "the connection closed", out is not None and shown is not None
          and rest is not None and gone == b"", (out, shown, rest, gone))


def user_chat(m, talk):
    """Step 89: chat, a server for several connections at once (poll)."""
    out = m.command("chat x")
    check("chat x: usage", out == "Usage: chat [port]\n[exited with code 2]\n", out)
    m.send("chat\r")
    out = m.expect(rb"Ctrl-D stops\.\r\n")
    check("chat: listening on port 7000", out is not None, out)
    help = "Commands: /nick name, /who, /quit\n"

    def joins():
        s = socket.create_connection(("127.0.0.1", talk), timeout=10)
        return s, receive(s, help.encode())

    def hears(name, s, expected, seconds=10):
        got = receive(s, expected.encode(), seconds) if expected else receive(s, b"\n", seconds)
        check(f"  ...{name}: {expected!r}", got == expected, got)

    a, got = joins()
    check("  a first one: welcome, guest1",
          got == "Welcome, guest1. Nobody else is here.\n" + help, got)
    b, got = joins()
    check("  a second one: guest2, told who's here",
          got == "Welcome, guest2. Here: guest1.\n" + help, got)
    hears("guest1 hears", a, "* guest2 joined\n")
    a.sendall(b"/nick alice\n")
    hears("/nick: guest1 hears", a, "* guest1 is now alice\n")
    hears("guest2 too", b, "* guest1 is now alice\n")
    b.sendall(b"hel")                   # A line in two pieces.
    time.sleep(0.3)
    b.sendall(b"lo\r\n")
    hears("a line in two pieces: alice hears it once", a, "guest2: hello\n")
    a.sendall(b"/who\n")
    hears("/who", a, "Here: guest2.\n")
    b.sendall(b"/nick alice\n")
    hears("/nick alice again", b, "That name is taken.\n")
    m.send("hi all\r")                  # Typed on chat's console.
    hears("the server's console: alice hears it", a, "server: hi all\n")
    hears("guest2 too", b, "server: hi all\n")
    hears("but not their own lines: guest2 heard nothing else", b, "", 0.5)

    c, got = joins()                    # 4: full.
    d, got = joins()
    check("  4 clients: the most", got == "Welcome, guest4. Here: alice, guest2, guest3.\n"
          + help, got)
    e = socket.create_connection(("127.0.0.1", talk), timeout=10)
    hears("a fifth one waits, connected", e, "", 1)
    hears("alice hears guest3 and guest4 join", a, "* guest3 joined\n* guest4 joined\n")
    hears("guest2 too", b, "* guest3 joined\n* guest4 joined\n")
    b.sendall(b"/quit\n")
    got = receive(b, b"never")          # Up to the end: closed.
    check("  /quit: bye, and the connection closes", got == "Bye.\n", got)
    got = receive(e, help.encode())
    check("  ...then the fifth one is let in",
          got == "Welcome, guest5. Here: alice, guest3, guest4.\n" + help, got)
    hears("alice hears it all", a, "* guest2 left\n* guest5 joined\n")
    c.close()                           # Gone without a word.
    hears("a connection closed: alice hears it", a, "* guest3 left\n")

    m.send("\x04")                      # Ctrl-D on chat's console.
    rest = m.wait_prompt(0)
    ends = [receive(s, b"never") for s in (a, d, e)]
    bye = "* The server is closing. Bye.\n"
    check("Ctrl-D: chat ends, everyone is told, every connection closed",
          rest is not None and b"exited" not in rest and ends == [
              bye, "* guest2 left\n* guest5 joined\n* guest3 left\n" + bye,
              "* guest3 left\n" + bye], (rest, ends))
    log = rest or b""
    check("...and its console showed it all", b"guest2: hello\r\n" in log
          and b"* guest1 is now alice\r\n" in log and b"* guest3 left\r\n" in log, log)
    for s in (a, b, c, d, e):
        s.close()


def receive(s, end, seconds=10):
    """What a socket receives, up to (and with) end, or up to its end."""
    s.settimeout(seconds)
    got = b""
    try:
        while end not in got:
            chunk = s.recv(4096)
            if not chunk:
                break
            got += chunk
    except socket.timeout:
        pass
    return got.decode(errors="replace")


class Outside:
    """Step 127: a web server as servers outside are: HTTP/1.1, redirections,
    pages in chunks, Content-Length (and the connection left open after
    it), headers' names in lowercase. On this computer: hobby_os reaches it
    as 10.0.2.2, or www.outside.test (its /hosts)."""

    def __init__(self):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(8)
        self.port = self.sock.getsockname()[1]
        self.requests = []
        threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        while True:
            c, _ = self.sock.accept()
            threading.Thread(target=self.answer, args=(c,), daemon=True).start()

    def answer(self, c):
        request = b""
        while b"\r\n\r\n" not in request:
            got = c.recv(4096)
            if not got:
                c.close()
                return
            request += got
        self.requests.append(request)
        path = request.split()[1].decode()
        def send(status, headers, body=b"", stay=0.0):
            c.sendall(f"HTTP/1.1 {status}\r\n".encode() + b"".join(
                f"{k}: {v}\r\n".encode() for k, v in headers) + b"\r\n" + body)
            time.sleep(stay)            # (Open: Content-Length says the end.)
            c.close()
        here = f"http://www.outside.test:{self.port}"
        if path == "/new.txt":
            body = b"the new place\n"
            send("200 OK", [("Content-Type", "text/plain"), ("Content-Length", len(body))],
                 body, stay=5)
        elif path == "/old":
            send("301 Moved Permanently", [("Location", "/new.txt"), ("Content-Length", 0)])
        elif path == "/away":
            send("302 Found", [("location", here + "/chunked"), ("content-length", 0)])
        elif path == "/chunked":
            pieces = [b"Hello, ", b"from chunks", b"!\n"]
            body = b"".join(b"%x\r\n%s\r\n" % (len(p), p) for p in pieces[:2])
            body += b"%x;a=b\r\n%s\r\n0\r\n\r\n" % (len(pieces[2]), pieces[2])
            send("200 OK", [("content-type", "text/plain"), ("transfer-encoding", "chunked")],
                 body, stay=5)
        elif path == "/secure":
            send("301 Moved Permanently", [("Location", "https://www.outside.test/")])
        elif path == "/loop":
            send("302 Found", [("Location", "/loop")])
        elif path == "/short":
            send("200 OK", [("Content-Type", "text/plain"), ("Content-Length", 100)],
                 b"0123456789")
        else:
            send("404 Not Found", [("Content-Length", 10)], b"not here.\n")


def user_outside(m):
    """Step 127: get, from a server as servers outside are (Outside)."""
    web = Outside()
    at = f"10.0.2.2:{web.port}"
    start = time.time()
    out = m.command(f"get http://www.outside.test:{web.port}/new.txt")
    took = time.time() - start
    check("get http://www.outside.test:<port>/new.txt: a name from /hosts",
          out == "the new place\n", out)
    check("...Content-Length: the page's end, though the server doesn't close (5 s)",
          took < 4, took)
    check("...the request: HTTP/1.1, the Host with its port, Connection: close",
          web.requests[-1:] == [f"GET /new.txt HTTP/1.1\r\nHost: www.outside.test:{web.port}\r\n"
                                "User-Agent: hobby_os\r\nConnection: close\r\n\r\n".encode()],
          web.requests[-1:])
    out = m.command(f"get {at}/old")
    check("get .../old: 301, Location: /new.txt: followed", out == "the new place\n", out)
    out = m.command(f"get {at}/away")
    check("get .../away: 302, to another name, then a page in chunks",
          out == "Hello, from chunks!\n", out)
    out = m.command(f"get -h {at}/chunked")
    check("get -h .../chunked: lowercase headers, the chunks put together",
          out == "HTTP/1.1 200 OK\r\ncontent-type: text/plain\r\ntransfer-encoding: chunked"
                 "\r\n\r\nHello, from chunks!\n", out)
    out = m.command(f"get {at}/secure")
    check("get .../secure: sent to https://: we say we can't",
          out == "get: www.outside.test: https: hobby_os can't (it would need TLS)\n"
                 "[exited with code 1]\n", out)
    before = len(web.requests)
    out = m.command(f"get {at}/loop")
    check("get .../loop: sent to itself: 5 times, then we stop",
          out == "get: 10.0.2.2: sent elsewhere again and again\n[exited with code 1]\n"
          and len(web.requests) - before == 6, (out, len(web.requests) - before))
    out = m.command(f"get {at}/short")
    check("get .../short: Content-Length 100, 10 bytes: cut short",
          out == "0123456789get: 10.0.2.2: the page was cut short\n[exited with code 1]\n", out)
    out = m.command(f"get {at}/nothing")
    check("get .../nothing: its page, and 404",
          out == "not here.\nget: 10.0.2.2: 404 Not Found\n[exited with code 1]\n", out)


def user_remote(m, port):
    """Step 46: logging in from this computer: remote, login, sh."""
    out = m.command("remote")
    check("remote, with no password: no", out == "remote: no password: nobody could log in. "
          "Choose one first:\n    write /password <a password>\n[exited with code 1]\n", out)
    m.command("write /password open sesame")
    out = m.command("remote > remote.txt &")
    server = re.search(r"pid (\d+)", out or "")
    check("remote &", server, out)
    time.sleep(0.3)

    s = socket.create_connection(("127.0.0.1", port), timeout=10)
    out = receive(s, b"Password: ")
    check("remote: a connection, login asks", out == "Welcome to hobby_os!\nPassword: ", out)
    start = time.time()
    s.sendall(b"guess\n")
    out = receive(s, b"Password: ")
    check("...a wrong password: a second, and again",
          out == "Wrong password.\nPassword: " and time.time() - start >= 1, out)
    s.sendall(b"open sesame\r\n")              # (As telnet sends it.)
    out = receive(s, b"sh> ")
    check("...the right one: sh", out == "Type exit to leave.\nsh> ", out)
    for line, expected, name in [
            ("cat hello.txt | wc", "1 lines, 10 words, 67 bytes\n", "a pipe, over the network"),
            ("nope", "sh: nope: no such program\n", "sh's errors come here too"),
            ("cat nope", "cat: nope: no such file or folder\n[exited with code 1]\n",
             "and a program's"),
            ("cat < hello.txt > copy.txt", "", "files")]:
        s.sendall(line.encode() + b"\n")
        out = receive(s, b"sh> ")
        check(f"remote sh: {line}: {name}", out == expected + "sh> ", out)
    s.sendall(b"ps\n")
    out = receive(s, b"sh> ")
    # (sh may still be running: ps can start on another hart before sh is
    # waiting for it.)
    check("remote sh: ps: remote, then login, then sh, then ps", re.search(
        r" +(\d+)       0  sleeping +\d+K  remote  \(background\)\n"
        r" +(\d+) +\1  sleeping +\d+K  login  \(background\)\n"
        r" +(\d+) +\2  (?:sleeping|running ) +\d+K  sh\n"
        r" +\d+ +\3  running +\d+K  ps\nsh> $", out), out)

    two = socket.create_connection(("127.0.0.1", port), timeout=10)     # Another
    receive(two, b"Password: ")                                           # one,
    two.sendall(b"open sesame\n")                                       # meanwhile.
    receive(two, b"sh> ")
    two.sendall(b"cat copy.txt\n")
    out = receive(two, b"sh> ")
    check("a second login, meanwhile", out == open(HELLO_TXT).read() + "sh> ", out)
    two.sendall(b"exit\n")
    out = receive(two, b"Bye.\n") + receive(two, b"never")
    check("...exit: Bye, and the connection closes", out == "Bye.\n", out)
    two.close()

    s.sendall(b"spin\n")                       # It prints a dot a second,
    out = receive(s, b".")                      # forever...
    s.close()                                   # ...until nobody reads.
    end = time.time() + 10
    while True:
        out = m.command("ps")
        if "login" not in (out or "") or time.time() > end:
            break
        time.sleep(0.5)
    check("we go away during spin: spin, sh and login stop",
          re.fullmatch(r"  PID  STATE      MEMORY  NAME\n    0  hart \d         0K  shell \(kernel\)\n"
                       r" +\d+  sleeping +\d+K  remote  \(background\)\n", out or ""), out)

    three = socket.create_connection(("127.0.0.1", port), timeout=10)
    receive(three, b"Password: ")
    for _ in range(3):
        three.sendall(b"guess\n")
    out = receive(three, b"never", 10)
    check("three wrong passwords: the connection closes",
          out == "Wrong password.\nPassword: Wrong password.\nPassword: Wrong password.\n", out)
    three.close()

    # Step 208: logging in as a user of /users, with a name.
    start = len(m.out)
    m.send("adduser ada\r")
    time.sleep(0.5)
    m.send("secret\r")
    time.sleep(0.3)
    m.send("secret\r")
    out = m.wait_prompt(start)
    check("adduser ada, at the console", b"ada is user 1, at home in /home/ada" in out, repr(out))
    four = socket.create_connection(("127.0.0.1", port), timeout=10)
    out = receive(four, b"Login: ")
    check("login: someone in /users: a name first", out == "Welcome to hobby_os!\nLogin: ", out)
    four.sendall(b"ada\n")
    receive(four, b"Password: ")
    four.sendall(b"guess\n")
    out = receive(four, b"Login: ")
    check("...a wrong password: again, not saying which was wrong",
          out == "Wrong name or password.\nLogin: ", out)
    four.sendall(b"ada\n")
    receive(four, b"Password: ")
    four.sendall(b"secret\r\n")
    out = receive(four, b"sh:/home/ada> ")
    check("...the right one: her shell, in her home",
          out == "Welcome, ada.\nType exit to leave.\nsh:/home/ada> ", out)
    for line, expected, name in [
            ("whoami", "ada\n", "whoami: ada"),
            ("pwd", "/home/ada\n", "in her home"),
            ("echo hers > notes.txt; cat notes.txt", "hers\n", "her files"),
            ("cat /hello.txt | wc", "1 lines, 10 words, 67 bytes\n", "she reads what's open to all"),
            ("rm /password", "rm: /password: not allowed\n[exited with code 1]\n",
             "but she can't change the root folder")]:
        four.sendall(line.encode() + b"\n")
        out = receive(four, b"sh:/home/ada> ")
        check(f"login as ada: {line}: {name}", out == expected + "sh:/home/ada> ", out)
    four.sendall(b"exit\n")
    out = receive(four, b"Bye.\n") + receive(four, b"never")
    check("...exit: Bye", out == "Bye.\n", out)
    four.close()

    five = socket.create_connection(("127.0.0.1", port), timeout=10)
    receive(five, b"Login: ")
    five.sendall(b"root\nopen sesame\n")
    out = receive(five, b"sh> ")
    check("login: root, with the machine's password",
          out == "Password: Welcome, root.\nType exit to leave.\nsh> ", out)
    five.sendall(b"whoami\n")
    out = receive(five, b"sh> ")
    check("...root's shell", out == "root\nsh> ", out)
    five.sendall(b"rm /home/ada/notes.txt /home/ada /users\n")
    out = receive(five, b"sh> ")
    check("...root may anything (no more users)", out == "sh> ", out)
    five.sendall(b"exit\n")
    receive(five, b"never")
    five.close()

    six = socket.create_connection(("127.0.0.1", port), timeout=10)
    out = receive(six, b"Password: ")
    check("login: nobody in /users: the password only, as before",
          out == "Welcome to hobby_os!\nPassword: ", out)
    six.close()

    if server:
        m.command("kill " + server.group(1))
        m.expect(rb"exited with code 255\]\r\n")
    out = m.command("cat remote.txt")
    check("remote: a line per connection", re.fullmatch(
        r"Waiting for logins on port 23\n(remote: a connection: login, pid \d+\n){6}", out or ""),
        out)


def user_dhcp(image):
    """Step 125: dhcp, on a QEMU network of other addresses than its usual
    ones: 192.168.76.x, the router .2, the DNS server .3, us .9."""
    m = Machine(image, netdev="user,id=net0,net=192.168.76.0/24,dhcpstart=192.168.76.9")
    try:
        out = m.command("ping 192.168.76.2 1")
        check("dhcp: before, 10.0.2.15 can't reach 192.168.76.2",
              out == "seq 1: can't send it (no answer to ARP)\n1 sent, 0 received\n", out)
        out = m.command("dhcp")
        check("dhcp: QEMU's DHCP server gives us 192.168.76.9", out ==
              "dhcp: 192.168.76.9, mask 255.255.255.0, gateway 192.168.76.2, DNS 192.168.76.3 "
              "(from 192.168.76.2, for 86400 seconds)\n", out)
        out = m.command("ping 192.168.76.2 1")
        check("...and then 192.168.76.2 answers", re.fullmatch(
            r"reply from 192\.168\.76\.2: seq 1, ttl 255, \d+\.\d{3} ms\n1 sent, 1 received\n",
            out or ""), out)
        out = m.command("net")
        check("...and net shows the addresses", "Address  192.168.76.9, mask 255.255.255.0, "
              "gateway 192.168.76.2, DNS 192.168.76.3\n" in (out or ""), out)
    finally:
        m.stop()


def dhcp_in(f):
    """A frame's DHCP message to a server, if it holds one: (from IP, to
    IP, the message, its options as {code: bytes})."""
    got = udp_in(f)
    if not got or struct.unpack(">H", got[2][2:4])[0] != 67:
        return None
    message = got[2][8:]
    options, at = {}, 240
    while at < len(message) and message[at] != 255:
        if message[at] == 0:
            at += 1
            continue
        options[message[at]] = message[at + 2:at + 2 + message[at + 1]]
        at += 2 + message[at + 1]
    return got[0], got[1], message, options


def dhcp_answer(kind, xid, yiaddr, options, server="192.168.5.1", mac=OUR_MAC):
    """A server's DHCP message, in a frame to everyone."""
    m = struct.pack(">BBBBIHH4s4s4s4s", 2, 1, 6, 0, xid, 0, 0x8000, b"\0" * 4, ip(yiaddr),
                    b"\0" * 4, b"\0" * 4) + mac + b"\0" * 10 + b"\0" * 192
    m += struct.pack(">I", 0x63825363) + bytes([53, 1, kind]) + options + b"\xff"
    return frame(BROADCAST, bytes.fromhex("020000000001"), 0x0800,
                 ip_packet(server, "255.255.255.255", 17,
                           udp(server, "255.255.255.255", 67, 68, m)))


def our_dhcp(m, net):
    """Step 125: dhcp, with this script as the DHCP server."""
    def option(code, value):
        return bytes([code, len(value)]) + value
    offer = (option(54, ip("192.168.5.1")) + option(1, ip("255.255.255.0"))
             + option(3, ip("192.168.5.1")) + option(6, ip("192.168.5.53"))
             + option(51, struct.pack(">I", 3600)))
    net.take()
    m.send("dhcp\r")
    f = net.wait(lambda f: (dhcp_in(f) or (0, 0, 0, {}))[3].get(53) == b"\1", 5)
    got = dhcp_in(f) if f else None
    check("dhcp: DISCOVER, from 0.0.0.0 port 68 to everyone, port 67", got is not None
          and f[:6] == BROADCAST and got[:2] == ("0.0.0.0", "255.255.255.255")
          and udp_in(f)[2][:2] == b"\0\x44", f and f.hex())
    if not got:
        return
    message, options = got[2], got[3]
    xid = struct.unpack(">I", message[4:8])[0]
    check("...a request, from our card's MAC, answers to everyone (flag 0x8000)",
          message[0] == 1 and message[28:34] == OUR_MAC and message[10:12] == b"\x80\0"
          and message[236:240] == b"\x63\x82\x53\x63", message.hex())
    check("...asking for the mask, the router, the DNS server", options.get(55) == b"\1\3\6",
          options)
    net.send(dhcp_answer(2, xid ^ 1, "192.168.5.99", offer))    # Not for us: another xid.
    net.send(dhcp_answer(2, xid, "192.168.5.20", offer))
    f = net.wait(lambda f: (dhcp_in(f) or (0, 0, 0, {}))[3].get(53) == b"\3", 5)
    got = dhcp_in(f) if f else None
    check("dhcp: REQUEST, of the offer with our xid: 192.168.5.20, from 192.168.5.1",
          got is not None and got[3].get(50) == ip("192.168.5.20")
          and got[3].get(54) == ip("192.168.5.1") and got[2][4:8] == struct.pack(">I", xid)
          and got[:2] == ("0.0.0.0", "255.255.255.255"), got and got[3])
    net.send(dhcp_answer(5, xid, "192.168.5.20", offer))
    out = (m.wait_prompt(0) or b"").decode().replace("\r\n", "\n")
    check("dhcp: ACK: it says what it took", out.endswith("\ndhcp: 192.168.5.20, mask "
          "255.255.255.0, gateway 192.168.5.1, DNS 192.168.5.53 (from 192.168.5.1, for 3600 "
          "seconds)\n"), out)
    them = bytes.fromhex("020000000007")
    net.take()
    net.send(frame(BROADCAST, them, 0x0806, arp(1, them, "192.168.5.7", b"\0" * 6,
                                                  "192.168.5.20")))
    answer = net.wait(lambda f: f[12:14] == b"\x08\x06")
    check("dhcp: then we're 192.168.5.20: we answer \"who has 192.168.5.20?\"",
          answer is not None and answer[28:32] == ip("192.168.5.20"), answer and answer.hex())

    net.answers["192.168.5.53"] = bytes.fromhex("020000000053")    # DNS: dhcp's.
    net.take()
    m.send("host example.test\r")
    f = net.wait(lambda f: (udp_in(f) or (0, 0))[1] == "192.168.5.53", 5)
    check("host asks the DNS server dhcp gave: 192.168.5.53",
          f is not None and udp_in(f)[2][2:4] == b"\0\x35", f and f.hex())
    m.wait_prompt(0)                # (No answer: it gives up.)

    net.take()                          # A server that says no.
    m.send("dhcp\r")
    f = net.wait(lambda f: (dhcp_in(f) or (0, 0, 0, {}))[3].get(53) == b"\1", 5)
    xid = struct.unpack(">I", dhcp_in(f)[2][4:8])[0] if f else 0
    net.send(dhcp_answer(2, xid, "192.168.5.20", offer))
    net.wait(lambda f: (dhcp_in(f) or (0, 0, 0, {}))[3].get(53) == b"\3", 5)
    net.send(dhcp_answer(6, xid, "0.0.0.0", option(54, ip("192.168.5.1"))))
    out = (m.wait_prompt(0) or b"").decode().replace("\r\n", "\n")
    check("dhcp: NAK: it keeps what it had", out.endswith("dhcp: the server said no: keeping "
          "192.168.5.20\n[exited with code 1]\n"), out)

    net.take()                          # Nobody answers: 3 times, then
    out = m.command("dhcp")             # it gives up.
    asked = [f for f in net.take() if (dhcp_in(f) or (0, 0, 0, {}))[3].get(53) == b"\1"]
    check("dhcp: no answer: 3 DISCOVERs, then it keeps what it had",
          out == "dhcp: no offer: keeping 192.168.5.20\n[exited with code 1]\n"
          and len(asked) == 3, (out, len(asked)))
    out = m.command("net")
    check("...the same addresses as before", "Address  192.168.5.20, mask 255.255.255.0, "
          "gateway 192.168.5.1, DNS 192.168.5.53\n" in (out or ""), out)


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
        our_tcp_client(m, net)
        our_tcp_server(m, net, them)
        our_tcp_losses(m, net, them)
        our_dhcp(m, net)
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


def our_tcp_client(m, net):
    """Step 42: get, against a server played here, a segment at a time."""
    peer, mac = "10.0.2.8", bytes.fromhex("020000000008")
    def from_us(test=lambda t: True, seconds=2):
        f = net.wait(lambda f: tcp_in(f) is not None and test(tcp_in(f)), seconds)
        return f and tcp_in(f)
    def send(t_seq, t_ack, flags, data=b"", window=30, sport=80, dport=None, options=b""):
        net.send(frame(OUR_MAC, mac, 0x0800, ip_packet(peer, "10.0.2.15", 6, tcp(
            peer, "10.0.2.15", sport, dport or syn.sport, t_seq, t_ack, flags, window, data,
            options))))
    net.take()
    m.send("get http://10.0.2.8/page\r")
    syn = from_us()
    check("get 10.0.2.8: SYN, to port 80, from 49152 or more, MSS 1460",
          syn is not None and syn.ok and syn.flags == SYN and syn.dport == 80
          and syn.sport >= 49152 and syn.options == b"\x02\x04\x05\xb4", syn)
    if syn is None:
        m.send("\x03")
        m.wait_prompt(0)
        return
    start = time.time()
    again = from_us(seconds=3)
    check("...no answer: SYN again, after a second",
          again is not None and again.flags == SYN and again.seq == syn.seq
          and again.sport == syn.sport and 0.8 < time.time() - start < 2.5, again)
    send(1000, syn.seq + 1, SYN | ACK)          # A window of 30 bytes, and
    ours = syn.seq + 1                          # no MSS: 536.
    ack = from_us()
    check("...SYN ACK: it acknowledges", ack is not None and ack.flags == ACK
          and (ack.seq, ack.ack) == (ours, 1001) and ack.data == b"", ack)
    request = b""
    segments = []
    lost = False
    while True:
        seg = from_us(lambda t: len(t.data) > 0 or t.flags & FIN)
        if seg is None or seg.flags & FIN:
            break
        segments.append(seg)
        if not lost:                    # The first one is "lost": it must
            lost = True                 # come again.
            start = time.time()
            continue
        if seg.seq == ours + len(request):
            request += seg.data
        send(1001, ours + len(request), ACK)
        if request.endswith(b"\r\n\r\n"):
            break
    expected = (b"GET /page HTTP/1.1\r\nHost: 10.0.2.8\r\nUser-Agent: hobby_os\r\n"
                b"Connection: close\r\n\r\n")     # (HTTP/1.1: step 127.)
    check("...the request, in segments of the window's 30 bytes",
          request == expected and all(len(t.data) <= 30 and t.ok and t.flags == ACK | PSH
                                      for t in segments), (request, segments[:3]))
    check("...the first one, unacknowledged, sent again",
          len(segments) > 1 and segments[1].seq == segments[0].seq
          and segments[1].data == segments[0].data, segments[:2])
    ours += len(request)
    one, two = b"HTTP/1.0 200 OK\r\n\r\nhello ", b"world\n"
    net.take()
    send(1001 + len(one), ours, ACK, two)      # Out of order: the second first.
    got = from_us()
    check("...data out of order: it acknowledges what it had", got is not None
          and got.ack == 1001, got)
    send(1001, ours, ACK, one)
    got = from_us()
    check("...the missing piece: all acknowledged (what came after it was kept: step 126)",
          got is not None and got.ack == 1001 + len(one) + len(two), got)
    send(1001 + len(one), ours, ACK | FIN, two)
    got = from_us(lambda t: t.ack == 1001 + len(one) + len(two) + 1)
    check("...the rest, and FIN: acknowledged", got is not None, got)
    fin = from_us(lambda t: t.flags & FIN)
    check("...get closes too: FIN", fin is not None and fin.seq == ours, fin)
    if fin:
        send(1002 + len(one) + len(two), ours + 1, ACK)
    out = m.wait_prompt(0)
    check("...and prints the page", out is not None and out.endswith(b"hello world\r\n"),
          out)
    out = m.command("net")
    check("...the socket is free", out is not None and "Sockets" not in out, out)

    net.take()
    m.send("get http://10.0.2.8:81/\r")
    syn = from_us()
    if syn:
        send(0, syn.seq + 1, RST | ACK, sport=81)
    out = m.wait_prompt(0)
    check("get 10.0.2.8:81: RST, connection refused",
          out is not None and b"get: 10.0.2.8: connection refused" in out, out)


def our_tcp_server(m, net, them):
    """Step 42: serve, for a client played here."""
    client = "10.0.2.7"
    def send(seq, ack, flags, data=b"", port=80, window=50, options=b"", damage=False):
        net.send(frame(OUR_MAC, them, 0x0800, ip_packet(client, "10.0.2.15", 6, tcp(
            client, "10.0.2.15", 4000, port, seq, ack, flags, window, data, options,
            damage))))
    def from_us(test=lambda t: True, seconds=2):
        f = net.wait(lambda f: tcp_in(f) is not None and test(tcp_in(f)), seconds)
        return f and tcp_in(f)
    m.send("serve\r")
    m.expect(rb"port 80\r\n")
    net.take()
    send(5000, 0, SYN, port=81)
    got = from_us()
    check("serve: a SYN for port 81: RST", got is not None and got.flags == RST | ACK
          and got.ack == 5001 and got.sport == 81 and got.ok, got)
    net.take()
    send(5000, 0, SYN, options=b"\x02\x04\x03\xe8")    # MSS 1000
    synack = from_us()
    check("...for port 80: SYN ACK, MSS 1460, a 16384-byte window (step 126)",
          synack is not None and synack.flags == SYN | ACK and synack.ack == 5001
          and synack.options == b"\x02\x04\x05\xb4" and synack.window == 16384
          and synack.ok, synack)
    if synack is None:
        m.send("\x03")
        m.wait_prompt(0)
        return
    send(5000, 0, SYN, options=b"\x02\x04\x03\xe8")
    again = from_us()
    check("...the SYN again: the same SYN ACK", again is not None
          and (again.flags, again.seq) == (SYN | ACK, synack.seq), again)
    ours = synack.seq + 1
    request = b"GET /hello.txt HTTP/1.0\r\n\r\n"
    send(5001, ours, ACK, request, damage=True)
    check("...the request, damaged: nothing",       # (But SYN ACK: step 126's
          from_us(lambda t: not t.flags & SYN, seconds=0.5) is None)   # timer.)
    send(5001, ours, ACK, request)
    got = from_us(lambda t: t.ack == 5001 + len(request))
    check("...the request: acknowledged", got is not None, got)
    answer = b""
    sizes = []
    while True:
        seg = from_us(lambda t: len(t.data) > 0 or t.flags & FIN)
        if seg is None:
            break
        if seg.seq == ours + len(answer):
            answer += seg.data
            sizes.append(len(seg.data))
        if seg.flags & FIN:
            break
        send(5001 + len(request), ours + len(answer), ACK)
    expected = (b"HTTP/1.0 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\n"
                b"Server: hobby_os\r\n\r\n" + open(HELLO_TXT, "rb").read())
    check("...the answer: the headers and hello.txt, in segments of 50 bytes at most",
          answer == expected and max(sizes) <= 50, (answer, sizes))
    check("...and FIN", seg is not None and seg.flags & FIN, seg)
    if seg:
        send(5001 + len(request), seg.seq + len(seg.data) + 1, ACK | FIN)
        got = from_us(lambda t: t.ack == 5002 + len(request))
        check("...our FIN: acknowledged", got is not None, got)
    m.send("\x03")
    m.wait_prompt(0)


def our_tcp_losses(m, net, them):
    """Step 126: serve, for a client played here that loses segments."""
    client = "10.0.2.7"
    port = 4100
    def send(seq, ack, flags, data=b"", options=b""):
        net.send(frame(OUR_MAC, them, 0x0800, ip_packet(client, "10.0.2.15", 6, tcp(
            client, "10.0.2.15", port, 80, seq, ack, flags, 1000, data, options))))
    def from_us(test=lambda t: True, seconds=2):
        f = net.wait(lambda f: tcp_in(f) is not None and tcp_in(f).dport == port
                     and test(tcp_in(f)), seconds)
        return f and tcp_in(f)
    def data(seconds=2):
        return from_us(lambda t: len(t.data) > 0, seconds)
    def stop():
        m.send("\x03")
        m.wait_prompt(0)
    m.send("serve\r")
    m.expect(rb"port 80\r\n")

    # SYN ACK and FIN: no program waits for their ACK. The timer sends them
    # again.
    net.take()
    send(7000, 0, SYN)
    synack = from_us()
    start = time.time()
    again = from_us(lambda t: t.flags == SYN | ACK)
    check("serve: SYN ACK, not acknowledged: sent again, by the timer",
          synack is not None and again is not None and again.seq == synack.seq
          and 0.1 < time.time() - start < 1.5, (synack, again))
    if again is None:
        return stop()
    ours = synack.seq + 1
    request = b"GET /hello.txt HTTP/1.0\r\n\r\n"
    send(7001, ours, ACK, request)
    answer = b""
    while True:
        seg = from_us(lambda t: len(t.data) > 0 or t.flags & FIN)
        if seg is None or seg.flags & FIN:
            break
        if seg.seq == ours + len(answer):
            answer += seg.data
        send(7001 + len(request), ours + len(answer), ACK)
    start = time.time()
    again = seg and from_us(lambda t: t.flags & FIN)
    check("...the page, then FIN, not acknowledged: sent again, by the timer",
          answer.endswith(open(HELLO_TXT, "rb").read()) and again is not None
          and again.seq == seg.seq and 0.1 < time.time() - start < 1.5, (answer, seg, again))
    if again:
        send(7001 + len(request), seg.seq + 1, ACK | FIN)
        got = from_us(lambda t: t.ack == 7002 + len(request))
        check("...acknowledged, and our FIN: acknowledged", got is not None, got)

    # A bigger page, in segments of 100 bytes (our MSS), 10 at a time (our
    # window). Its round trip is timed: the wait for an ACK comes from it.
    port = 4101
    net.take()
    send(9000, 0, SYN, options=b"\x02\x04\x00\x64")
    synack = from_us()
    from_us(lambda t: t.flags == SYN | ACK)     # (Sent again: not timed.)
    ours = synack.seq + 1
    request = b"GET /big.txt HTTP/1.0\r\n\r\n"
    asked = 9001 + len(request)
    send(9001, ours, ACK, request)
    head = data()
    if head is None:
        return stop()
    time.sleep(0.12)                    # A round trip of 120 ms: it waits
    send(asked, head.seq + len(head.data), ACK)     # 3 times that.
    def window():
        got = []
        while len(got) < 10:
            seg = data(0.3)
            if seg is None:
                break
            got.append(seg)
        return got
    first = window()
    check("...then 10 segments of 100 bytes", len(first) == 10
          and all(len(t.data) == 100 for t in first), first[:2])
    if len(first) < 10:
        return stop()
    end = first[-1].seq + 100
    send(asked, first[0].seq, ACK)      # The first one "lost": the others
    send(asked, first[0].seq, ACK)      # arrive, and each one's ACK asks
    check("...the first one lost: 2 duplicate ACKs, nothing",   # for it.
          data(0.12) is None)
    send(asked, first[0].seq, ACK)
    got = data(0.2)
    check("...the third: it comes again, at once (fast retransmit)", got is not None
          and got.seq == first[0].seq and got.data == first[0].data, got)
    check("...alone", data(0.12) is None)
    send(asked, end, ACK)               # We had kept the 9 others.
    second = window()
    check("...all acknowledged: the next 10, nothing sent again",
          len(second) == 10 and second[0].seq == end, second[:2])
    if len(second) < 10:
        return stop()
    start = time.time()
    got = data(2)                       # None acknowledged: lost.
    check("...none acknowledged: the first one again, after 3 round trips",
          got is not None and got.seq == second[0].seq and 0.3 < time.time() - start < 2,
          (got, time.time() - start))
    check("...alone: the others may have arrived", data(0.2) is None)
    send(asked, second[-1].seq + 100, ACK)  # They had.
    got = data()
    check("...they had: the next one, nothing sent again", got is not None
          and got.seq == second[-1].seq + 100, got)
    send(asked, 0, RST)
    stop()
    out = m.command("net")
    counts = re.search(r"TCP      (\d+) sent again \((\d+) after duplicate ACKs\), "
                       r"(\d+) kept after a hole\n", out or "")
    check("net: segments sent again, after duplicate ACKs, kept after a hole",
          counts is not None and int(counts[1]) >= 4 and int(counts[2]) >= 1
          and int(counts[3]) >= 1, out)


class LossyRelay:
    """Step 126: a network between two hobby_os, here, that loses TCP
    frames: each one, with probability `loss`. And a DHCP server: the card
    ...:56 gets 10.0.2.15, ...:57 10.0.2.16."""

    def __init__(self, loss, seed):
        self.loss, self.random = loss, random.Random(seed)
        self.socks, self.qemu = [], []
        for _ in range(2):
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.bind(("127.0.0.1", 0))
            self.socks.append(s)
            free = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            free.bind(("127.0.0.1", 0))
            self.qemu.append(free.getsockname()[1])
            free.close()
        self.dropped = self.passed = 0
        threading.Thread(target=self.run, daemon=True).start()

    def netdev(self, i):
        return (f"dgram,id=net0,local.type=inet,local.host=127.0.0.1,"
                f"local.port={self.qemu[i]},remote.type=inet,remote.host=127.0.0.1,"
                f"remote.port={self.socks[i].getsockname()[1]}")

    def run(self):
        while True:
            ready, _, _ = select.select(self.socks, [], [])
            for s in ready:
                i = self.socks.index(s)
                f, _ = s.recvfrom(2048)
                if dhcp_in(f):
                    self.dhcp(i, f)
                elif tcp_in(f) and self.random.random() < self.loss:
                    self.dropped += 1
                else:
                    self.passed += 1
                    self.socks[1 - i].sendto(f, ("127.0.0.1", self.qemu[1 - i]))

    def dhcp(self, i, f):
        message, options = dhcp_in(f)[2:]
        kind = {b"\1": 2, b"\3": 5}.get(options.get(53))     # DISCOVER, REQUEST
        if kind:
            mac = message[28:34]
            xid = struct.unpack(">I", message[4:8])[0]
            yours = {OUR_MAC: "10.0.2.15", OTHER_MAC: "10.0.2.16"}[mac]
            given = (bytes([54, 4]) + ip("10.0.2.2") + bytes([1, 4]) + ip("255.255.255.0")
                     + bytes([3, 4]) + ip("10.0.2.2"))
            self.socks[i].sendto(dhcp_answer(kind, xid, yours, given, "10.0.2.2", mac),
                                 ("127.0.0.1", self.qemu[i]))


def lossy_pair(tmp):
    """Step 126: a file, from serve on one hobby_os to get on another,
    through LossyRelay: 1 TCP frame in 10 lost. It arrives whole."""
    data = os.path.join(tmp, "random.bin")
    with open(data, "wb") as f:
        f.write(bytes(random.Random(1).randrange(256) for _ in range(100000)))
    images = []
    for name in ("a.img", "b.img"):
        images.append(os.path.join(tmp, name))
        subprocess.check_call([sys.executable, MKFS, "--new", images[-1], data,
                               os.path.join(ROOT, "build", "user", "cmp")] + PROGRAMS,
                              stdout=subprocess.DEVNULL)
    relay = LossyRelay(0.1, 7)
    a = Machine(images[0], netdev=relay.netdev(0))
    b = Machine(images[1], netdev=relay.netdev(1),
                qemu_args=["-global", "virtio-net-device.mac=" + OTHER_MAC.hex(":")])
    try:
        a.command("dhcp")
        out = b.command("dhcp")
        check("lossy: dhcp gives the second machine 10.0.2.16",
              (out or "").startswith("dhcp: 10.0.2.16,"), out)
        b.command("serve &")
        start = time.time()
        out = a.command("get http://10.0.2.16/random.bin > random.got")
        took = time.time() - start
        out = (out or "") + a.command("cmp random.got random.bin")
        check(f"...get: 100000 bytes through a network that lost {relay.dropped} TCP frames "
              f"of {relay.dropped + relay.passed}, whole, in {took:.1f} s",
              out == "the same (100000 bytes)\n" and relay.dropped > 0, out)
        out = b.command("net")
        counts = re.search(r"TCP      (\d+) sent again", out or "")
        check("...serve's side sent segments again", counts is not None
              and int(counts[1]) > 0, out)
    finally:
        a.stop()
        b.stop()


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_net_")
    try:
        image = os.path.join(tmp, "disk.img")
        www = os.path.join(tmp, "www")         # This computer's web server's
        os.mkdir(www)                           # pages.
        with open(os.path.join(www, "small.txt"), "w") as f:
            f.write("hello, over TCP\n")
        with open(os.path.join(www, "big.txt"), "w") as f:
            f.write("".join(f"line {i}: {'abcdefghij' * (i % 9)}\n" for i in range(2000)))
        hosts = os.path.join(tmp, "hosts")     # Names, without DNS (step 127).
        with open(hosts, "w") as f:
            f.write("# address  names\n10.0.2.2   www.outside.test outside\n")
        lines = os.path.join(tmp, "lines.txt")
        with open(lines, "w") as f:
            f.write("hello\nudp\n")
        subprocess.check_call([sys.executable, MKFS, "--new", image, HELLO_TXT, lines, INDEX_HTML, hosts,
                               os.path.join(www, "big.txt")] + PROGRAMS,
                              stdout=subprocess.DEVNULL)
        user_network(image, www)
        user_dhcp(image)
        our_network(image)
        lossy_pair(tmp)
    finally:
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} network tests failed")
    print("All the network tests passed")


if __name__ == "__main__":
    main()
