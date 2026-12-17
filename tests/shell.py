#!/usr/bin/env python3
"""shell.py - test the shell's command line, in hobby_os: redirection and
quotes (step 36), pipes (step 37), and the tools that go with them (step
38).

    python3 tests/shell.py          (make test runs it too)

This boots hobby_os with a disk holding wc and hello, compiles the
programs of tests/shell/ there, types command lines into the shell, and
checks what they print and the files they write:

- > a new file, >> at the end of one, < a file as the input, both at once;
- with the shell's own commands (ls, echo, help...) as well as programs;
- in the background (&);
- quotes;
- the mistakes, each with its message;
- pipes: from the shell's commands and from programs, of 2 to 4 commands,
  more than the pipe holds (16 KiB), with < and >, a reader that stops
  early, in the background, Ctrl-C and Ctrl-D;
- the tools: cat, grep, head, sort and tee, reading files and pipes;
- shared memory (step 98): mem counts the regions; one region for two
  holders of a key; freed when the last one ends, killed or not.
"""

import calendar
import datetime
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS, HOBC, STD      # tools/machine.py

PROGRAMS = [os.path.join(ROOT, "build", "user", p)
            for p in ("wc", "hello", "cat", "grep", "head", "sort", "uniq", "tee", "time",
                      "ls", "ln", "find", "df", "du", "mkdir", "rm", "mv", "echo", "pwd", "sh", "ps", "spin", "upper", "nice", "top", "dbg", "prof",
                      "date", "zone", "diff", "patch", "whoami", "adduser", "su", "chown", "chmod")]
HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")
SOURCES = os.path.join(ROOT, "tests", "shell")
CTRL_C, CTRL_D = "\x03", "\x04"

failed = 0


def check(name, ok, output=""):
    global failed
    if ok:
        print(f"ok   {name}")
    else:
        failed += 1
        print(f"FAIL {name}")
        if output:
            print("     got:\n" + "".join("     | " + l + "\n" for l in output.splitlines()))


def main():
    tmp = tempfile.mkdtemp(prefix="hobby_shell_")
    try:
        image = os.path.join(tmp, "disk.img")
        sources = sorted(os.path.join(SOURCES, f) for f in os.listdir(SOURCES)
                         if f.endswith(".hob"))
        subprocess.check_call([sys.executable, MKFS, "--new", image, HELLO_TXT, HOBC, STD]
                              + PROGRAMS + sources, stdout=subprocess.DEVNULL)
        m = Machine(image)
        for source in sources:
            name = os.path.basename(source)
            out = m.command("hobc " + name)
            if not (out or "").startswith("hobc: wrote "):
                check("compile " + name, False, out or "")

        def run(line, expected, name):
            out = m.command(line)
            check(name, out == expected, repr(out))

        # Step 36: redirection, with the shell's own commands...
        run("ls > list.txt", "", "ls > list.txt: nothing on the screen")
        listed = m.command("cat list.txt")
        check("...it's in the file (which ls saw, new and empty)",
              "  hello.txt  " in listed and "  list.txt                0 bytes" in listed, listed)
        out = m.command("wc list.txt")
        check("...each line ending with \\n, not \\r\\n",
              out.startswith(f"{listed.count(chr(10))} lines, ") and
              out.endswith(f" words, {len(listed)} bytes\n"), out)
        run("echo one > a.txt", "", "echo > a file")
        run("echo two >> a.txt", "", "echo >> the same file")
        run("cat a.txt", "one\ntwo\n", ">> writes at the end")
        run("echo new > a.txt", "", "> again")
        run("cat a.txt", "new\n", "> starts the file again, empty")
        run("echo first >> b.txt", "", ">> a file that isn't there")
        run("cat b.txt", "first\n", "...creates it")
        m.command("help > help.txt")
        run("cat help.txt", m.command("help"), "a longer output, on two blocks")

        # Step 70: a trap in the kernel, handled in Hob (src/traps.hob).
        out = m.command("ebreak")
        check("ebreak: the trap handler says so, and goes on past it",
              re.fullmatch(r"  -> Trap! Breakpoint \(ebreak\) at 0x[0-9a-f]{16}\n"
                           r"  -> Moving sepc past it and returning with sret.\n", out or "")
              is not None, repr(out))
        run("echo still here", "still here\n", "...and the shell goes on")

        # ...and with programs.
        run("wc < hello.txt", "1 lines, 10 words, 67 bytes\n", "wc < a file: its input")
        run("wc hello.txt", "1 lines, 10 words, 67 bytes\n", "wc with a name: the same")
        run("wc < hello.txt > count.txt", "", "< and > at once")
        run("cat count.txt", "1 lines, 10 words, 67 bytes\n", "...the output")
        run("hello >> count.txt", "", "a program's output, >>")
        run("cat count.txt", "1 lines, 10 words, 67 bytes\nHello from Hob!\n", "...at the end")
        run(">x.txt wc<hello.txt", "", "anywhere on the line, spaces or not")
        run("cat x.txt", "1 lines, 10 words, 67 bytes\n", "...the output")

        # In the background.
        out = m.command("wc < hello.txt > bg.txt &")
        check("in the background", out.startswith("[started in the background: pid "), out)
        done = m.expect(rb"exited with code 0\]\r\n")
        check("...it ends", done is not None, m.out.decode(errors="replace"))
        run("cat bg.txt", "1 lines, 10 words, 67 bytes\n", "...its output")

        # Quotes.
        run("echo 'a  <b> | c & d'", "a  <b> | c & d\n", "'quotes': signs and spaces as they are")
        run('echo "it\'s"', "it's\n", '"double quotes"')
        run("echo a'b c'd   e", "ab cd e\n", "quotes in a word; one space between words")
        run("echo 'out put' > 'my file'", "", "quoted file names")
        run("cat < 'my file'", "out put\n", "...the file")

        # The mistakes.
        run("wc < nothere.txt", "nothere.txt: No such file or folder.\n", "< a missing file")
        run("ls >", "a file name is missing after < or >\n", "> and no name")
        run("ls > | wc", "a file name is missing after < or >\n", "> and a sign")
        run("echo a > b > c", "one > per command\n", "two >")
        run("wc < a < b", "one < per command\n", "two <")
        run("echo a & b", "& goes at the end of the line\n", "& in the middle")
        run("> x.txt", "< and > need a command\n", "> without a command")
        run("echo 'abc", "a quote is missing its end\n", "a quote not closed")
        run("ls < hello.txt", "The shell's own commands don't read an input: < is for programs.\n",
            "< with the shell's commands")
        run("nothere > y.txt", "Unknown command or program: nothere. Type 'help' to see the commands.\n",
            "> with an unknown program")
        out = m.command("ls")
        check("...the file was made all the same, like Unix", "  y.txt  " in out, out)
        run("wc < hello.txt > nofolder/z.txt", "nofolder/z.txt: No such file or folder.\n",
            "> into a missing folder")

        # Step 37: pipes.
        m.command("help > help.txt")
        out = m.command("help | wc")
        run("wc help.txt", out, "the shell's command | a program")
        run("hello | wc", "1 lines, 3 words, 16 bytes\n", "a program | a program")
        run("count 10000 | wc", "count: done\n10000 lines, 10000 words, 48894 bytes\n",
            "48,894 bytes through a pipe of 16 KiB: the writer waits for the reader")
        run("count 3 | wc | wc", "count: done\n1 lines, 6 words, 26 bytes\n", "three commands")
        run("count 3|wc|wc|wc", "count: done\n1 lines, 6 words, 27 bytes\n",
            "four commands, without spaces")
        run("count 1 | wc | wc | wc | wc", "too many commands in a pipe (4 at most)\n",
            "five commands")
        run("wc < hello.txt | wc > c.txt", "", "< for the first command, > for the last")
        run("cat c.txt", "1 lines, 6 words, 28 bytes\n", "...the output")
        run("count 100000 | hello", "Hello from Hob!\n",
            "the reader ends first: the writer is stopped (no \"count: done\")")
        out = m.command("hello | ls")
        check("a program | the shell's command, which reads nothing", "  hello.txt  " in out, out)
        run("count 5 | nothere | wc",
            "Unknown command or program: nothere. Type 'help' to see the commands.\n"
            "0 lines, 0 words, 0 bytes\n", "a missing program in the middle")
        run("hello | wc | hello", "Hello from Hob!\n",
            "the last one's exit code, and it's 0")
        run("hello | count x", "Usage: count <n>\n[exited with code 1]\n",
            "the last one's exit code")
        run("wc |", "| needs a command on each side\n", "| at the end")
        run("| wc", "| needs a command on each side\n", "| at the start")
        run("hello || wc", "| needs a command on each side\n", "||")
        run("hello > x.txt | wc", "in a pipe, > goes with the last command\n", "> in the middle")
        run("hello | wc < x.txt", "in a pipe, < goes with the first command\n", "< in the middle")

        out = m.command("count 10 | wc > bg2.txt &")
        check("a pipe in the background",
              re.fullmatch(r"\[started in the background: pid \d+ \d+\]\n", out), out)
        done = m.expect(rb"wc \(pid \d+\) exited with code 0\]\r\n")
        check("...both end", done is not None and "count (pid" in done, done or m.out.decode())
        run("cat bg2.txt", "10 lines, 10 words, 21 bytes\n", "...its output")

        m.send("count 100000000 | wc\r")
        time.sleep(1)
        m.send(CTRL_C)
        out = m.wait_prompt(0)
        check("Ctrl-C stops all of a pipe", out is not None and
              out.endswith(b"^C\r\n[exited with code 255]\r\n"), repr(out))
        out = m.command("ps")
        check("...none is left", out.count("\n") == 2, out)
        m.send("wc | wc\r")
        m.expect(rb"wc \| wc\r\n")
        m.send("one two\r")
        m.expect(rb"one two\r\n")
        m.send(CTRL_D)
        out = m.wait_prompt(0)
        check("the keyboard, for the first one; Ctrl-D: the end",
              out == b"1 lines, 6 words, 26 bytes\r\n", repr(out))

        # Step 38: the tools. (count's "count: done" goes to the console,
        # whenever count ends: left out.)
        def tool(line, expected, name):
            out = m.command(line)
            out = None if out is None else out.replace("count: done\n", "")
            check(name, out == expected, repr(out))

        hello = open(HELLO_TXT).read()
        tool("cat hello.txt hello.txt", hello * 2, "cat: two files")
        tool("cat nothere hello.txt",
             "cat: nothere: no such file or folder\n" + hello + "[exited with code 1]\n",
             "cat: a missing file, and the next one")
        tool("hello | cat", "Hello from Hob!\n", "cat: its input")
        tool("count 10000 | cat | cat | wc", "10000 lines, 10000 words, 48894 bytes\n",
             "cat: 48,894 bytes, through 3 pipes")
        m.send("cat\r")
        m.expect(rb"cat\r\n")
        m.send("typed\r")
        m.send(CTRL_D)
        out = m.wait_prompt(0)
        check("cat: the keyboard, up to Ctrl-D", out == b"typed\r\ntyped\r\n", repr(out))

        tool("count 20 | grep 1", "".join(f"{i}\n" for i in range(1, 21) if "1" in str(i)),
             "grep: the lines with it")
        tool("count 20 | grep -v 1", "".join(f"{i}\n" for i in range(1, 21) if "1" not in str(i)),
             "grep -v: the lines without it")
        tool("grep disk hello.txt", hello, "grep: in a file")
        tool("grep zzz hello.txt", "[exited with code 1]\n", "grep: none: exit code 1")
        tool("grep", "Usage: grep [-v] <text> [file]\n[exited with code 2]\n", "grep: no text")
        tool("grep a nothere", "grep: nothere: no such file or folder\n[exited with code 2]\n",
             "grep: a missing file")

        tool("count 100 | head -3", "1\n2\n3\n", "head -3")
        tool("count 100 | head | wc", "10 lines, 10 words, 21 bytes\n", "head: 10 lines")
        tool("head -1 hello.txt", hello, "head: a file")
        start = time.time()
        out = m.command("count 100000000 | head -2")
        check("head ends: count is stopped at once (no \"count: done\")",
              out == "1\n2\n" and time.time() - start < 10, repr(out))
        tool("head -x", "Usage: head [-<lines>] [file]\n[exited with code 2]\n", "head: -x")

        m.command("echo pear > fruit.txt")
        m.command("echo apple >> fruit.txt")
        m.command("echo fig >> fruit.txt")
        m.command("echo Zucchini >> fruit.txt")
        tool("sort fruit.txt", "Zucchini\napple\nfig\npear\n", "sort: by the bytes (Z < a)")
        tool("sort -r fruit.txt", "pear\nfig\napple\nZucchini\n", "sort -r")
        tool("cat fruit.txt | sort | head -2", "Zucchini\napple\n", "sort: its input")
        tool("count 12 | sort | head -4", "1\n10\n11\n12\n", "sort: \"10\" before \"2\"")
        tool("count 10000 | sort -r | head -3", "9999\n9998\n9997\n", "sort: 10,000 lines")
        tool("hello | sort", "Hello from Hob!\n", "sort: one line")
        tool("sort < nothere", "nothere: No such file or folder.\n", "sort: a missing file")
        for i, line in enumerate(["10 ten", "-1.5 minus", "7 cats", "2.5 half", "none",
                                  "7 dogs", "9 nine"]):
            m.command(f"echo {line} {'>' if i == 0 else '>>'} n.txt")
        tool("sort -n n.txt", "-1.5 minus\nnone\n2.5 half\n7 cats\n7 dogs\n9 nine\n10 ten\n",
             "sort -n: by the numbers (none: 0), the same ones in the order they came")
        tool("sort -n -r n.txt", "10 ten\n9 nine\n7 cats\n7 dogs\n2.5 half\nnone\n-1.5 minus\n",
             "sort -n -r: the same ones still in the order they came")
        tool("count 10000 | sort -n -r | head -3", "10000\n9999\n9998\n", "sort -n: 10,000 lines")
        tool("sort -c fruit.txt", "sort: not in order\n[exited with code 1]\n",
             "sort -c: not in order")
        tool("sort fruit.txt | sort -c", "", "sort -c: in order")
        tool("sort -x", "Usage: sort [-r] [-n] [-c] [-k field] [file]\n[exited with code 2]\n",
             "sort: -x")

        # Step 90: sort -k, uniq, wc -l.
        for i, line in enumerate(["bob 7", "alice 12", "carol 7", "dave 3"]):
            m.command(f"echo {line} {'>' if i == 0 else '>>'} s.txt")
        tool("sort -k 2 s.txt", "alice 12\ndave 3\nbob 7\ncarol 7\n",
             "sort -k 2: by the second word on, as bytes (\"12\" < \"3\")")
        tool("sort -n -k 2 s.txt", "dave 3\nbob 7\ncarol 7\nalice 12\n",
             "sort -n -k 2: by its number")
        tool("sort -n -r -k2 s.txt", "alice 12\nbob 7\ncarol 7\ndave 3\n", "sort -n -r -k2")
        tool("sort -k 3 s.txt", "bob 7\nalice 12\ncarol 7\ndave 3\n",
             "sort -k 3: no third word, all the same: the order they came in")
        for bad in ["-k", "-k 0", "-k x", "-k0"]:
            tool(f"sort {bad} s.txt", "Usage: sort [-r] [-n] [-c] [-k field] [file]\n"
                 "[exited with code 2]\n", f"sort {bad}: usage")
        for i, line in enumerate(["a", "a", "b", "a", "c", "c", "c"]):
            m.command(f"echo {line} {'>' if i == 0 else '>>'} u.txt")
        tool("uniq u.txt", "a\nb\na\nc\n", "uniq: a line the same as the one before, once")
        tool("uniq -c u.txt", "      2 a\n      1 b\n      1 a\n      3 c\n",
             "uniq -c: how many times")
        tool("uniq -d u.txt", "a\nc\n", "uniq -d: only the repeated ones")
        tool("uniq -u u.txt", "b\na\n", "uniq -u: only the single ones")
        tool("sort u.txt | uniq -c | sort -n -r", "      3 a\n      3 c\n      1 b\n",
             "sort | uniq -c | sort -n -r: the most frequent first")
        tool("cat u.txt | uniq", "a\nb\na\nc\n", "uniq: its input")
        tool("uniq -x", "Usage: uniq [-c] [-d] [-u] [file]\n[exited with code 2]\n", "uniq: -x")
        tool("uniq nothere", "uniq: nothere: no such file or folder\n[exited with code 2]\n",
             "uniq: a missing file")
        tool("wc -l hello.txt", "1\n", "wc -l: just the number")
        tool("count 12 | wc -l", "12\n", "wc -l: its input")
        tool("wc -c -l -w hello.txt", "1 10 67\n", "wc -c -l -w: lines, words, bytes")
        tool("wc -c < hello.txt", "67\n", "wc -c")
        tool("count 1000 | uniq | wc -l", "1000\n", "count | uniq | wc -l")
        tool("wc -x", "Usage: wc [-l] [-w] [-c] [file]\n[exited with code 2]\n", "wc: -x")

        tool("count 3 | tee t.txt | wc", "3 lines, 3 words, 6 bytes\n", "tee: on to the next one...")
        tool("cat t.txt", "1\n2\n3\n", "...and into the file")
        tool("hello | tee -a t.txt", "Hello from Hob!\n", "tee -a")
        tool("cat t.txt", "1\n2\n3\nHello from Hob!\n", "...at the end of the file")
        tool("tee", "Usage: tee [-a] <file>\n[exited with code 2]\n", "tee: no file")

        tool("cat fruit.txt | grep p | sort | head -1", "apple\n", "four tools")

        # Step 43: programs start programs.
        out = m.command("time hello")
        check("time hello: its output, then how long",
              re.fullmatch(r"Hello from Hob!\ntime: \d+\.\d{3} s\n", out or ""), repr(out))
        out = m.command("time count 3 > c.txt")
        check("time count 3 > c.txt: time's line stays out of the file (count's too)",
              re.fullmatch(r"count: done\ntime: \d+\.\d{3} s\n", out or ""), repr(out))
        tool("cat c.txt", "1\n2\n3\n", "...count's output is in it")
        out = m.command("time grep zzz hello.txt")
        check("time grep zzz: the command's exit code",
              re.fullmatch(r"time: \d+\.\d{3} s\n\[exited with code 1\]\n", out or ""),
              repr(out))
        tool("time nope", "time: nope: no such file or folder\n[exited with code 1]\n",
             "time nope")
        tool("time", "Usage: time <command>, for example: time hobc primes.hob\n"
             "[exited with code 2]\n", "time: no command")
        # Step 149: nice, a command nicer to the others; the exit code its.
        tool("nice 5 grep disk hello.txt", "Hello! This file was copied onto hobby_os's disk by tools/mkfs.py.\n",
             "nice 5 grep: its output")
        tool("nice 9 grep zzz hello.txt", "[exited with code 1]\n", "nice: the command's exit code")
        tool("nice 12 hello", "Usage: nice <0 to 9> <command>, or nice -p <PID> <0 to 9>\n"
             "[exited with code 2]\n", "nice 12: not 0 to 9")
        tool("nice -p 999 3", "nice: 999: not a program of ours\n[exited with code 1]\n",
             "nice -p: a process that isn't ours")
        m.send("time cat\r")
        m.expect(rb"time cat\r\n")
        m.send("typed\r")
        m.expect(rb"typed\r\ntyped\r\n")
        m.send(CTRL_C)
        out = m.wait_prompt(0)
        check("time cat, Ctrl-C: both stop (one group)", out is not None, repr(out))
        out = m.command("ps")         # (Step 48: "hart 2", the hart running it.)
        check("...nothing left running", re.fullmatch(
            r"  PID  STATE      MEMORY  NAME\n    0  hart \d         0K  shell \(kernel\)\n", out or ""), repr(out))

        # Step 44: folders, from programs. The kernel's shell has an ls, a
        # mkdir, an rm and an echo of its own: "/ls" is the program.
        def line(name, what):                   # one line of ls
            return f"  {name:<24}{what}\n"
        tool("/mkdir box box/in", "", "mkdir: two folders")
        tool("/mkdir box", "mkdir: box: that name is taken\n[exited with code 1]\n",
             "mkdir: a name that's taken")
        tool("/mkdir nope/in", "mkdir: nope/in: no such file or folder\n"
             "[exited with code 1]\n", "mkdir: in a folder that isn't there")
        tool("/mkdir", "Usage: mkdir <folder>...\n[exited with code 2]\n", "mkdir: no folder")
        tool("/echo hi   there > box/b.txt", "",       # (The shell splits the
             "echo, into a file")                       # words: "hi there".)
        tool("/echo a > box/a.txt", "", "echo, into another")
        tool("/ls box", line("a.txt", "2 bytes") + line("b.txt", "9 bytes")
             + line("in/", "folder") + "2 files, 1 folder\n", "ls: sorted, and counted")
        tool("/ls box/b.txt", line("b.txt", "9 bytes"), "ls: a file")
        tool("/ls box/in box/a.txt", "box/in:\n0 files, 0 folders\nbox/a.txt:\n"
             + line("a.txt", "2 bytes"), "ls: two of them")
        tool("/ls nope", "ls: nope: no such file or folder\n[exited with code 1]\n",
             "ls: what isn't there")
        tool("/ls | grep hello.txt", line("hello.txt", "67 bytes"), "ls | grep")

        # Step 138: ls -l, when each was changed (UTC). hello.txt: when the
        # file mkfs.py copied was; what's made now: now (QEMU's clock is
        # this computer's).
        def minute(t):
            return datetime.datetime.fromtimestamp(
                t, datetime.timezone.utc).strftime("%Y-%m-%d %H:%M")

        def long_line(name, what, when):
            return f"  {name:<24}{what:<16}  {when}  rw  root\n"

        def near_now(text):                     # (Within 3 minutes.)
            t = datetime.datetime.strptime(text, "%Y-%m-%d %H:%M").replace(
                tzinfo=datetime.timezone.utc).timestamp()
            return abs(t - time.time()) < 180

        copied = minute(os.path.getmtime(HELLO_TXT))
        tool("/ls -l hello.txt", long_line("hello.txt", "67 bytes", copied),
             "ls -l: a file mkfs.py copied: when the file it copied was changed")
        out = m.command("/ls -l box") or ""
        times = re.findall(r"^  \S+ +\S+(?: bytes)? +(\S+ \S+)  rw  root$", out, re.M)
        check("ls -l: files written now, a folder made now: now",
              len(times) == 3 and all(near_now(t) for t in times), out)
        check("...in a column", out.splitlines()[0] == long_line("a.txt", "2 bytes", times[0])[:-1]
              if times else False, out)
        tool("/mv hello.txt box/moved.txt", "", "mv hello.txt into box")
        tool("/ls -l box/moved.txt", long_line("moved.txt", "67 bytes", copied),
             "...its time stays: moved isn't changed")
        tool("/mv box/moved.txt hello.txt", "", "...and back")

        # Step 167: the time here. zone +05:30 (no summer time there):
        # date and ls -l, 5 hours 30 after UTC; kept in /zone.txt.
        out = m.command("/zone +05:30") or ""
        check("zone +05:30: said, with the time here", re.fullmatch(
            r"\+05:30: \w{3} \d{4}-\d\d-\d\d \d\d:\d\d:\d\d UTC\+05:30\n", out), out)
        tool("cat /zone.txt", "+05:30\n", "...kept in /zone.txt")
        out = m.command("/date") or ""
        try:
            shown = calendar.timegm(time.strptime(out, "%a %Y-%m-%d %H:%M:%S UTC+05:30\n"))
        except ValueError:
            shown = 0
        check("date: the time here, and its zone", abs(shown - 19800 - time.time()) < 10, out)
        tool("/ls -l hello.txt", long_line("hello.txt", "67 bytes",
                                            minute(os.path.getmtime(HELLO_TXT) + 19800)),
             "ls -l: when it was changed, here")
        out = m.command("/zone -05:00 us") or ""
        check("zone -05:00 us: summer time or not, as the date says", re.fullmatch(
            r"-05:00 us: .* UTC-0[45]:00\n", out), out)
        tool("/zone +1", "usage: zone [+HH:MM [eu | us] | utc]\n[exited with code 1]\n",
             "zone: what isn't a zone")
        out = m.command("/zone utc") or ""
        check("zone utc: back to UTC", re.fullmatch(r"UTC: .* UTC\n", out), out)
        tool("cat /zone.txt", "cat: /zone.txt: no such file or folder\n[exited with code 1]\n",
             "...no /zone.txt")
        tool("/pwd", "/\n", "pwd: the root")
        m.command("cd box/in")
        tool("/pwd", "/box/in\n", "pwd: where the shell is")
        tool("/ls ..", line("a.txt", "2 bytes") + line("b.txt", "9 bytes")
             + line("in/", "folder") + "2 files, 1 folder\n", "ls ..")
        tool("/rm ../a.txt", "", "rm: a path from here")
        m.command("cd /")
        tool("/rm box", "rm: box: the folder isn't empty\n[exited with code 1]\n",
             "rm: a folder that isn't empty")
        tool("/rm box/b.txt box/in box", "", "rm: a file, then the folders")
        tool("/ls box", "ls: box: no such file or folder\n[exited with code 1]\n",
             "...all gone")
        tool("/rm", "Usage: rm <file>...\n[exited with code 2]\n", "rm: no file")

        # Step 110: mv, with the system call rename. Only the entry moves.
        tool("/mkdir box box/in", "", "mv: (two folders)")
        tool("/echo moved > mva.txt", "", "mv: (a file)")
        tool("/mv mva.txt mvb.txt", "", "mv: a new name")
        tool("cat mvb.txt", "moved\n", "...the same file")
        tool("/ls mva.txt", "ls: mva.txt: no such file or folder\n[exited with code 1]\n",
             "...and not under its old name")
        tool("/mv mvb.txt box", "", "mv: into a folder")
        tool("/ls box", line("in/", "folder") + line("mvb.txt", "6 bytes")
             + "1 file, 1 folder\n", "...it's there")
        tool("/mv box/mvb.txt box/in/mvc.txt", "", "mv: to another folder, another name")
        tool("/mv box box2", "", "mv: a folder")
        tool("cat box2/in/mvc.txt", "moved\n", "...with all it holds")
        tool("/echo x > mvd.txt", "", "mv: (another file)")
        tool("/mv mvd.txt box2/in/mvc.txt",
             "mv: mvd.txt: that name is taken\n[exited with code 1]\n",
             "mv: a name that's taken: refused, not replaced")
        tool("/mv box2 box2/in/deeper",
             "mv: box2: a folder can't go into itself\n[exited with code 1]\n",
             "mv: a folder into itself")
        tool("/mv nope x", "mv: nope: no such file or folder\n[exited with code 1]\n",
             "mv: what isn't there")
        tool("/mv mvd.txt ./mvd.txt", "", "mv: onto itself: nothing to do")
        tool("/mv mvd.txt", "Usage: mv <from> <to>\n[exited with code 2]\n", "mv: one name")
        tool("/rm mvd.txt box2/in/mvc.txt box2/in box2", "", "mv: (all gone)")

        # Step 45: sh, a shell that's a program.
        run("sh", "", "sh starts: its prompt")
        tool("hello", "Hello from Hob!\n", "sh: a program")
        tool("cat hello.txt | grep disk | wc", "1 lines, 10 words, 67 bytes\n", "sh: a pipe of three")
        tool("echo hi there | upper", "Type something and I'll shout it back. An empty line "
             "quits.\nHI THERE\n[exited with code 1]\n",
             "sh: getc reads a pipe (step 112), to its end")
        tool("count 5 | sort -r | head -2 > s.txt", "", "sh: a pipe into a file")
        tool("cat < s.txt", "5\n4\n", "sh: < a file")
        tool("hello >> s.txt", "", "sh: >>")
        tool("cat s.txt", "5\n4\nHello from Hob!\n", "...at its end")
        tool("count 10000 | cat | cat | cat | cat | wc", "10000 lines, 10000 words, 48894 bytes\n",
             "sh: 6 programs, 5 pipes")
        tool("echo 'a | b'   \"c > d\"", "a | b c > d\n", "sh: quotes")
        tool("nope", "sh: nope: no such program\n", "sh: no such program")
        tool("hello | nope", "sh: nope: no such program\n", "sh: no such program, in a pipe")
        tool("cat < nope", "sh: nope: no such file or folder\n", "sh: < a file that isn't there")
        tool("grep zzz hello.txt", "[exited with code 1]\n", "sh: an exit code")
        tool("hello |", "sh: | needs a command on each side\n", "sh: a mistake")
        tool("hello & x", "sh: & goes at the end of the line\n", "sh: another")
        tool("echo 'x", "sh: a quote is missing its end\n", "sh: and another")
        tool("cd nope", "sh: cd: nope: no such file or folder\n", "sh: cd nope")
        tool("mkdir sub", "", "sh: mkdir, a program")
        tool("cd sub", "", "sh: cd")
        check("...the prompt says where", m.prompt == "sh:/sub> ", m.prompt)
        tool("pwd", "/sub\n", "...and a program starts there")
        tool("cd", "", "sh: cd, back to the root")
        check("...the prompt", m.prompt == "sh> ", m.prompt)
        tool("rm sub", "", "sh: rm")

        m.send("cat\r")                         # Ctrl-C stops the program,
        m.expect(rb"cat\r\n")                    # not sh.
        m.send("typed\r")
        m.expect(rb"typed\r\ntyped\r\n")
        m.send(CTRL_C)
        out = m.wait_prompt(0)
        check("sh: Ctrl-C stops cat, not sh", out == b"^C\r\n[exited with code 255]\r\n"
              and m.prompt == "sh> ", repr(out))
        m.send("count 100000000 | cat | wc\r")
        time.sleep(1)
        m.send(CTRL_C)
        out = m.wait_prompt(0)
        check("sh: Ctrl-C stops a whole pipe", out is not None and b"^C" in out, repr(out))
        m.send("hel")                           # At the prompt: the line is
        m.send(CTRL_C)                          # dropped.
        out = m.wait_prompt(0)
        check("sh: Ctrl-C at the prompt", out == b"hel^C\r\n" and m.prompt == "sh> ", repr(out))
        tool("hello", "Hello from Hob!\n", "...and sh goes on")

        # Step 181: sh edits the line itself, and keeps the lines typed.
        UP, DOWN, LEFT, HOME, END, DELETE = ("\x1b[A", "\x1b[B", "\x1b[D", "\x1b[H", "\x1b[F",
                                             "\x1b[3~")
        tool("echo first", "first\n", "sh: (a line, kept)")
        tool("echo second", "second\n", "sh: (another)")
        tool(UP + UP, "first\n", "sh: Up, Up: the line before the last, again")
        tool(UP + LEFT * 5 + "X", "Xfirst\n", "sh: Up, Left, a letter typed in the middle")
        tool("echo " + HOME + DELETE * 5 + "hello" + END, "Hello from Hob!\n",
             "sh: Home, Delete, End")
        tool("echo draft" + UP + UP + DOWN + DOWN, "draft\n",
             "sh: Up, then Down: back to the line being typed")
        tool("echo hxllo" + LEFT * 3 + "\x7f" + "e", "hello\n", "sh: Backspace in the middle")
        tool("   ", "", "sh: (an empty line: not kept)")
        out = m.command("history")
        check("sh: history, the lines kept, numbered",
              out is not None and out.endswith("  echo first\n" + "".join(
                  f"{n:5}  {l}\n" for n, l in enumerate(
                      ["echo Xfirst", "hello", "echo draft", "echo hello", "history"],
                      start=int(out.split("\n")[-7].split()[0]) + 1))), repr(out))

        # Step 182: Tab completes a name.
        TAB = "\t"
        tool("hel" + TAB, "Hello from Hob!\n",
             "sh: Tab, a program: hello (not hello.txt, a dot: not a program)")
        tool("cat hello.t" + TAB, open(HELLO_TXT).read(), "sh: Tab, a file: hello.txt")
        tool("mkdir tabdir", "", "sh: (a folder)")
        tool("echo inside > tabdir/inside.txt", "", "sh: (a file in it)")
        tool("echo one > tab1.txt", "", "sh: (two files)")
        tool("echo two > tab2.txt", "", "sh: (...)")
        tool("cat tabd" + TAB + TAB, "inside\n", "sh: Tab, a folder: its /; Tab again, in it")
        m.send("cat ta" + TAB)                  # "tab" is all they have in
        m.send(TAB)                             # common: Tab again lists
        out = m.expect(rb"tab2.txt  \r\nsh> cat tab")  # them, in the folder's
        # order (as ls lists them), then the line again.
        check("sh: Tab, several: what they have in common; again, their names",
              out is not None and out.endswith("cat tab\r\ntabdir/  tab1.txt  tab2.txt  \r\nsh> cat tab"),
              repr(out))
        tool("2" + TAB, "two\n", "sh: ...and the line goes on")
        tool("rm tab1.txt tab2.txt tabdir/inside.txt tabdir", "", "sh: (all gone)")

        # Step 183: * and ?, the names that match.
        tool("mkdir wild", "", "sh: (a folder for patterns)")
        for name in ("b.txt", "a.txt", "c.hob"):
            tool(f"echo {name} > wild/{name}", "", f"sh: (wild/{name})")
        tool("echo wild/*", "wild/a.txt wild/b.txt wild/c.hob\n", "sh: *, every name, in order")
        tool("echo wild/*.txt", "wild/a.txt wild/b.txt\n", "sh: *.txt")
        tool("echo wild/?.hob", "wild/c.hob\n", "sh: ?, one character")
        tool("echo wild/*a*", "wild/a.txt\n", "sh: * on both sides")
        tool("echo 'wild/*' \"wild/?.hob\"", "wild/* wild/?.hob\n", "sh: in quotes, as they are")
        tool("echo wild/*.zzz", "wild/*.zzz\n", "sh: a pattern nothing matches, as it is")
        tool("cat wild/*.txt", "a.txt\nb.txt\n", "sh: cat wild/*.txt, both")
        tool("cd wild", "", "sh: (in the folder)")
        tool("echo *.t?t", "a.txt b.txt\n", "sh: in the current folder")
        tool("cd", "", "sh: (back)")
        long_names = [f"wild/a_rather_long_name_{i}.txt" for i in range(8)]
        for name in long_names:
            tool(f"echo x > {name}", "", "sh: (a long name)")
        tool("echo wild/a_*", " ".join(long_names) + "\n",
             f"sh: {len(' '.join(long_names))} characters of arguments (more than 127)")
        tool("rm wild/*", "", "sh: rm wild/*")
        tool("rm wild", "", "sh: ...it was all of them")

        # Step 184: variables, $?, &&, || and ;.
        tool("name=world", "", "sh: a variable set")
        tool("echo hello $name!", "hello world!\n", "sh: $name, its value")
        tool("echo '$name' \"$name\"", "$name world\n", "sh: not in ' ', but in \" \"")
        tool("echo [$nope]", "[]\n", "sh: a variable that isn't: nothing")
        tool("greeting='hello there'", "", "sh: a value with a space, in quotes")
        tool("echo $greeting, $name", "hello there, world\n", "sh: ...two of them")
        tool("set", "name=world\ngreeting=hello there\n", "sh: set lists them")
        tool("unset name", "", "sh: unset")
        tool("echo [$name]", "[]\n", "sh: ...gone")
        tool("grep zzz hello.txt; echo $?", "[exited with code 1]\n1\n", "sh: ;, and $?")
        tool("echo $?", "0\n", "sh: $? after echo: 0")
        tool("hello && echo yes", "Hello from Hob!\nyes\n", "sh: &&, after a success")
        tool("grep zzz hello.txt && echo yes", "[exited with code 1]\n",
             "sh: &&, after a failure: not run")
        tool("grep zzz hello.txt || echo no", "[exited with code 1]\nno\n", "sh: ||, after a failure")
        tool("hello || echo no", "Hello from Hob!\n", "sh: ||, after a success: not run")
        tool("cd nope || echo no; echo end", "sh: cd: nope: no such file or folder\nno\nend\n",
             "sh: || and ;, and sh's own commands' codes")
        tool("dir=sub3 && mkdir $dir && cd $dir && pwd", "/sub3\n",
             "sh: a variable set, then used by the next part")
        tool("cd; rm sub3", "", "sh: (back, and gone)")
        tool("echo a && ", "sh: && and || need a command on each side\n", "sh: && at the end")
        tool("echo 'a && b; c'", "a && b; c\n", "sh: in quotes, they're text")
        out = m.command("sh -c 'grep zzz hello.txt || echo $?'")
        check("sh -c: a line of several commands", out == "[exited with code 1]\n1\n", repr(out))

        # Step 189: symbolic links.
        tool("mkdir lk; echo hello > lk/a.txt", "", "ln: (a folder, a file in it)")
        tool("ln -s a.txt lk/b", "", "ln: a link, from its own folder")
        tool("cat lk/b", "hello\n", "ln: cat through a link")
        tool("ls lk", "  a.txt                   6 bytes\n  b -> a.txt              link\n"
             "2 files, 0 folders\n", "ln: ls shows where it points")
        tool("ls lk/b", "  b -> a.txt              link\n", "ln: ls of the link alone")
        tool("ln -s /lk lk2; cat lk2/b", "hello\n", "ln: a link to a folder, then a link in it")
        tool("cd lk2; pwd; cd /", "/lk\n", "ln: cd through a link: where it points")
        tool("echo more >> lk/b; cat lk/a.txt", "hello\nmore\n", "ln: writing through a link")
        tool("ln -s a.txt lk/b", "ln: lk/b: that name is taken\n[exited with code 1]\n",
             "ln: the name taken: nothing replaced")
        tool("ln -s nowhere lk/c; cat lk/c",
             "cat: lk/c: no such file or folder\n[exited with code 1]\n",
             "ln: a link to nothing")
        tool("ls lk/c", "  c -> nowhere            link\n", "ln: ...ls still shows it")
        tool("ln -s y lk/x; ln -s x lk/y; cat lk/x",
             "cat: lk/x: too many links (a loop?)\n[exited with code 1]\n",
             "ln: two links to each other: refused, not forever")
        tool("mv lk/b lk/d; cat lk/d", "hello\nmore\n", "ln: mv moves the link")
        tool("rm lk/d lk/c lk/x lk/y lk2; cat lk/a.txt", "hello\nmore\n",
             "ln: rm deletes the links, not what they point to")
        tool("ln a b", "Usage: ln -s <where it points> <link>\n[exited with code 2]\n",
             "ln: no hard links")
        tool("rm lk/a.txt lk", "", "ln: (gone)")

        # Step 190: find.
        tool("mkdir ft; mkdir ft/sub; echo a > ft/one.txt; echo b > ft/sub/two.txt; "
             "echo c > ft/sub/three.hob; ln -s sub ft/s", "", "find: (a tree, with a link)")
        tool("find ft", "ft/one.txt\nft/s\nft/sub\nft/sub/three.hob\nft/sub/two.txt\n",
             "find: everything, by name, a folder's contents after it")
        tool("find ft -name '*.txt'", "ft/one.txt\nft/sub/two.txt\n", "find: -name, a pattern")
        tool("find ft -type d", "ft/sub\n", "find: -type d, the folders")
        tool("find ft -type l", "ft/s\n", "find: -type l: the link (not followed into)")
        tool("find ft/sub /ft -name 't*' -type f",
             "ft/sub/three.hob\nft/sub/two.txt\n/ft/sub/three.hob\n/ft/sub/two.txt\n",
             "find: two folders, -name and -type")
        tool("find nope", "find: nope: no such file or folder\n[exited with code 1]\n",
             "find: a folder that isn't there")
        tool("find -x", "Usage: find [folder...] [-name pattern] [-type f|d|l]\n"
             "[exited with code 2]\n", "find: what it takes")
        tool("echo ft/*.txt", "ft/one.txt\n", "sh: wildcards, with std's name_matches now")
        tool("rm ft/s ft/sub/two.txt ft/sub/three.hob ft/sub ft/one.txt ft", "", "find: (gone)")

        # Step 191: df and du.
        out = m.command("df")
        check("df: the disk, in K", out is not None and re.fullmatch(
            r"    size        used        free   use\n +\d+ K +\d+ K +\d+ K +\d+%\n", out), repr(out))
        def used():
            out = m.command("df -b")
            found = out and re.fullmatch(r"    size      used      free   use\n +(\d+) +(\d+) +(\d+) +\d+%\n", out)
            if not found:
                return None
            size, taken, free = (int(x) for x in found.groups())
            return taken if size == taken + free else None
        before = used()
        tool("count 1000 > dfa.txt", "", "df: (a file of 3893 bytes: 8 blocks)")
        after = used()
        check("df -b: 8 more blocks used", before is not None and after == before + 8,
              repr((before, after)))
        tool("rm dfa.txt", "", "df: (gone)")
        check("df -b: 8 blocks free again", used() == before, "")
        tool("mkdir dt; mkdir dt/sub; echo hello > dt/a.txt; count 1000 > dt/sub/n.txt", "",
             "du: (a folder, a file, a folder in it, a file of 8 blocks in that)")
        tool("du dt", "       5 K  dt/sub\n       6 K  dt\n",
             "du: each folder, after the folders in it")
        tool("du -b dt", "       9  dt/sub\n      11  dt\n",
             "du -b: blocks: 8 + 1 (sub's entries), then 1 + 1 (dt's) + sub's")
        tool("du -s dt dt/sub", "       6 K  dt\n       5 K  dt/sub\n", "du -s: totals only")
        tool("du nope", "du: nope: no such file or folder\n[exited with code 1]\n",
             "du: a folder that isn't there")
        tool("rm dt/sub/n.txt dt/sub dt/a.txt dt", "", "du: (gone)")

        # Step 197: scripts.
        tool("echo 'echo hello $1 and $2  # a greeting' > greet.sh", "", "scripts: (a line)")
        tool("echo 'echo $# arguments: $@, from $0' >> greet.sh", "", "scripts: (another)")
        tool("echo '# all a comment' >> greet.sh; echo 'grep zzz hello.txt' >> greet.sh", "",
             "scripts: (a comment, a command that fails)")
        tool("echo 'echo after: $?' >> greet.sh", "", "scripts: (and $?)")
        tool("sh greet.sh ada grace",
             "hello ada and grace\n2 arguments: ada grace, from greet.sh\nafter: 1\n",
             "scripts: sh greet.sh, $1, $2, $#, $@, $0, a comment, $? (no notice)")
        tool("greet.sh one; echo $?", "hello one and\n1 arguments: one, from greet.sh\n"
             "after: 1\n0\n", "scripts: a name ending in .sh, run by sh; its exit code")
        tool("greet.sh x | wc", "3 lines, 10 words, 51 bytes\n", "scripts: in a pipe")
        tool("echo [$1] [$#]", "[] [0]\n", "scripts: typed, no arguments")
        tool("echo a#b # c", "a#b\n", "scripts: # in a word, a character; after a space, a comment")
        tool("echo 'exit 3' > three.sh; three.sh", "[exited with code 3]\n",
             "scripts: exit, the script's code")
        tool("echo 'echo \"x' > bad.sh; sh bad.sh",
             "sh: bad.sh:1: a quote is missing its end\n[exited with code 2]\n",
             "scripts: a mistake, with the script's name and the line")
        tool("sh nope.sh", "sh: nope.sh: no such file or folder\n[exited with code 1]\n",
             "scripts: a script that isn't there")
        tool("rm greet.sh three.sh bad.sh", "", "scripts: (gone)")

        # Step 198: if, else and end; test.
        for line in ["if test -e $1", "    echo $1 is there", "elif test $# -gt 1",
                     "    echo no $1, but $# arguments", "    if [ $2 = deep ]",
                     "        echo deep inside", "    end", "else", "    echo nothing", "end",
                     "echo after: $?"]:
            tool(f"echo '{line}' >> t.sh", "", "if: (a script's line)")
        tool("t.sh hello.txt", "hello.txt is there\nafter: 0\n", "if: the first branch")
        tool("t.sh nope deep", "no nope, but 2 arguments\ndeep inside\nafter: 0\n",
             "if: elif, and an if inside it")
        tool("t.sh nope", "nothing\nafter: 0\n", "if: else")
        tool("test 3 -lt 5; echo $?; test 5 -lt 3; echo $?", "0\n1\n",
             "test: numbers, yes (0) and no (1), without a notice")
        tool("test 3 -lt x; echo $?", "sh: test: -lt compares numbers\n2\n",
             "test: not a number: 2")
        tool("[ -d / ]; echo $?; [ -f / ]; echo $?; [ -f hello.txt ]; echo $?", "0\n1\n0\n",
             "test: [ ], a folder, a file")
        tool("test ! -e nope; echo $?", "0\n", "test: !, the other way round")
        tool("test -z $nothing; echo $?; test -n $nothing; echo $?", "0\n1\n",
             "test: -z and -n of an empty variable")
        tool("test a = a; echo $?; test a != a; echo $?", "0\n1\n", "test: = and !=")
        tool("[ a = a ; echo $?", "sh: [: the ] is missing\n2\n", "test: [ without its ]")
        start = len(m.out)
        m.send("if grep -v zzz hello.txt\r")
        m.expect(rb"\r\n> ")
        m.send("echo grep worked\r")
        m.expect(rb"\r\n> ")
        m.send("end\r")
        out = m.wait_prompt(start)
        check("if: typed, the lines up to its end asked for, then run", out is not None and
              out.endswith(b"end\r\n" + open(HELLO_TXT, "rb").read().replace(b"\n", b"\r\n")
                           + b"grep worked\r\n"), repr(out))
        tool("end", "sh: end without its if, while or for\n", "if: end, without an if")
        tool("echo 'if true' > u.sh; u.sh",
             "sh: u.sh:1: if without its end\n[exited with code 2]\n", "if: without its end")
        tool("rm t.sh u.sh", "", "if: (gone)")

        # Step 199: while and for; break and continue; $(( )).
        tool("echo $((1 + 2 * 3)) $(( (1 + 2) * 3 )) $((7 / 2)) $((7 % 2)) $((-3 + 1))",
             "7 9 3 1 -2\n", "$(( )): * before +, ( ), / and %, a minus")
        tool("n=5; echo $((n * 2)) $(($n + 1)) $((nothing + 1))", "10 6 1\n",
             "$(( )): variables, with or without $; an empty one is 0")
        tool("echo $((1 / 0))", "sh: division by zero\n", "$(( )): division by zero")
        tool("echo $((2 * (3 + 1))", "sh: $(( is missing its ))\n", "$(( )): without its ))")
        for line in ["i=0", "while test $i -lt 3", "echo i is $i", "i=$((i + 1))", "end",
                     "for f in a b c d", "if test $f = b", "continue", "end",
                     "if [ $f = d ]", "break", "end", "echo f is $f", "end"]:
            tool(f"echo '{line}' >> w.sh", "", "loops: (a script's line)")
        tool("w.sh", "i is 0\ni is 1\ni is 2\nf is a\nf is c\n",
             "loops: while, for, continue and break")
        tool("true; echo $?; false; echo $?", "0\n1\n", "true and false")
        tool("break", "sh: break outside a loop\n", "break, outside a loop")
        start = len(m.out)
        m.send("for w in one two\r")
        m.expect(rb"\r\n> ")
        m.send("echo word $w\r")
        m.expect(rb"\r\n> ")
        m.send("end\r")
        out = m.wait_prompt(start)
        check("for: typed", out is not None and out.endswith(b"end\r\nword one\r\nword two\r\n"),
              repr(out))
        tool("echo 'for 1x in a' > b.sh; echo end >> b.sh; b.sh",
             "sh: b.sh:1: for: not a name: 1x\n[exited with code 2]\n", "for: not a name")
        start = len(m.out)
        m.send("while true\r")
        m.expect(rb"\r\n> ")
        m.send(CTRL_C)
        out = m.wait_prompt(start)
        check("Ctrl-C at > drops the block", out == b"^C\r\n", repr(out))
        start = len(m.out)
        m.send("while true\r")
        m.expect(rb"\r\n> ")
        m.send("nap 50\r")
        m.expect(rb"\r\n> ")
        m.send("end\r")
        time.sleep(1)
        m.send(CTRL_C)
        out = m.wait_prompt(start)
        check("Ctrl-C stops the program, and the loop", out is not None and
              out.endswith(b"[exited with code 255]\r\n"), repr(out))
        tool("rm w.sh b.sh", "", "loops: (gone)")

        # Step 200: jobs, wait and fg.
        m.command("nap 2000 &")
        m.command("nap 60000 &")
        tool("jobs", "[1] running  nap 2000\n[2] running  nap 60000\n", "jobs: two, running")
        tool("wait 1", "", "wait 1: until it's done")
        tool("jobs", "[2] running  nap 60000\n", "jobs: the other one, still running")
        start = len(m.out)
        m.send("fg\r")
        m.expect(rb"fg\r\nnap 60000\r\n")
        time.sleep(0.5)
        m.send(CTRL_C)
        out = m.wait_prompt(0)
        check("fg: the job has the keyboard: Ctrl-C stops it", out == b"^C\r\n", repr(out))
        tool("jobs", "", "fg: then it's gone from the list")
        tool("echo back", "back\n", "fg: the keyboard is sh's again")
        tool("fg", "sh: fg: no jobs\n", "fg: no jobs")
        tool("wait 3", "sh: wait: 3: no such job\n", "wait: no such job")
        m.command("nap 100 &")
        time.sleep(0.5)
        tool("jobs", "[1] done     nap 100\n", "jobs: done, said once...")
        tool("jobs", "", "...then forgotten")
        started = re.match(r"\[started in the background: pid (\d+)\]", m.command("nap 60000 &") or "")
        start = len(m.out)
        m.send("wait\r")
        time.sleep(0.5)
        m.send(CTRL_C)
        out = m.wait_prompt(start)
        check("wait: Ctrl-C stops waiting", out == b"wait\r\n^C\r\n", repr(out))
        tool("jobs", "[1] running  nap 60000\n", "...the job goes on")
        tool(f"kill {started.group(1) if started else 0}", "", "...kill it")
        tool("wait", "", "wait: none left")

        # Step 201: diff.
        for words, name in (("milk eggs tea apples bread butter jam rice oil salt", "a.txt"),
                            ("milk bread tea apples bread butter jam rice oil salt pepper", "b.txt")):
            m.command("rm " + name)
            for w in words.split():
                m.command(f"echo {w} >> {name}")
        tool("diff a.txt b.txt", "--- a.txt\n+++ b.txt\n@@ -1,5 +1,5 @@\n milk\n-eggs\n+bread\n"
             " tea\n apples\n bread\n@@ -8,3 +8,4 @@\n rice\n oil\n salt\n+pepper\n"
             "[exited with code 1]\n", "diff: two hunks, 3 lines around each change")
        tool("diff a.txt a.txt; echo $?", "0\n", "diff: the same, nothing to say: 0")
        tool("diff -q a.txt b.txt", "a.txt and b.txt differ\n[exited with code 1]\n", "diff -q")
        tool("diff a.txt nope.txt", "diff: nope.txt: no such file or folder\n[exited with code 2]\n",
             "diff: a file that isn't there: 2")
        tool("echo one > c.txt; diff c.txt a.txt | head -4", "--- c.txt\n+++ a.txt\n@@ -1 +1,10 @@\n-one\n",
             "diff: \"-1\": one line, without its count")
        tool("grep zzz c.txt > e.txt; diff e.txt c.txt", "[exited with code 1]\n--- e.txt\n+++ c.txt\n"
             "@@ -0,0 +1 @@\n+one\n[exited with code 1]\n", "diff: from an empty file, \"-0,0\"")
        tool("rm c.txt e.txt", "", "diff: (gone)")

        # Step 202: patch, with a.txt and b.txt of step 201.
        tool("diff a.txt b.txt > ab.diff; cat a.txt > w.txt; patch w.txt ab.diff",
             "[exited with code 1]\npatch: w.txt: 2 hunks\n", "patch: a diff's hunks, made")
        tool("diff w.txt b.txt; echo $?", "0\n", "patch: ...the file is the other one now")
        tool("patch w.txt ab.diff", "patch: w.txt: hunk 1 is made already (-R undoes it)\n"
             "[exited with code 1]\n", "patch: twice: made already")
        tool("patch -R w.txt ab.diff; diff w.txt a.txt; echo $?", "patch: w.txt: 2 hunks\n0\n",
             "patch -R: undone")
        tool("echo new > w2.txt; echo lines >> w2.txt; cat a.txt >> w2.txt; patch w2.txt ab.diff",
             "hunk 1: 2 lines further on\npatch: w2.txt: 2 hunks\n",
             "patch: lines added above: the hunks found further on")
        tool("head -3 w2.txt; grep pepper w2.txt", "new\nlines\nmilk\npepper\n",
             "patch: ...and made there")
        tool("echo other > x.txt; patch x.txt ab.diff; cat x.txt",
             "patch: x.txt: hunk 1 doesn't fit: the lines it changes aren't there\n"
             "[exited with code 1]\nother\n", "patch: a hunk that doesn't fit: nothing written")
        tool("patch ab.diff; diff a.txt b.txt; echo $?", "patch: a.txt: 2 hunks\n0\n",
             "patch: the file named by ---")
        tool("patch nope.diff", "patch: nope.diff: no such file or folder\n[exited with code 2]\n",
             "patch: no such diff")
        tool("patch x.txt", "patch: x.txt: not a diff (diff makes them)\n[exited with code 2]\n",
             "patch: not a diff")
        tool("rm a.txt b.txt ab.diff w.txt w2.txt x.txt", "", "patch: (gone)")

        # Step 205: users. Nobody's in /users yet: we're root all the same.
        tool("whoami", "root\n", "whoami: root, with no /users")
        start = len(m.out)
        m.send("adduser ada\r")
        time.sleep(0.5)
        m.send("secret\r")
        time.sleep(0.3)
        m.send("secret\r")
        out = m.wait_prompt(start)
        check("adduser: the password asked twice, not shown",
              out == b"adduser ada\r\nPassword for ada: \r\nAgain: \r\n"
                     b"ada is user 1, at home in /home/ada\r\n", repr(out))
        def fnv(h, data):
            for b in data:
                h = ((h ^ b) * 1099511628211) & (2**64 - 1)
            return h
        h = fnv(0xcbf29ce484222325, b"ada:secret")
        for _ in range(20000):
            h = fnv(fnv(h, h.to_bytes(8, "little")), b"secret")
        tool("cat /users", f"root:0:!\nada:1:{h:016x}\n",
             "adduser: /users, root's line first, then ada's hash (not her password)")
        out = m.command("ls /home") or ""
        check("adduser: her home", re.match(r"  ada/ +folder\n", out), repr(out))
        start = len(m.out)
        m.send("adduser bob\r")
        time.sleep(0.5)
        m.send("one\r")
        time.sleep(0.3)
        m.send("two\r")
        out = m.wait_prompt(start)
        check("adduser: two passwords that aren't the same: no user",
              out.endswith(b"adduser: the two aren't the same (or there's none): no user added\r\n"
                           b"[exited with code 1]\r\n"), repr(out))
        tool("adduser ada", "adduser: ada is a user already\n[exited with code 1]\n", "adduser: twice")
        tool("adduser 2x", "adduser: a name is letters, digits and _, from a letter, 16 at most\n"
             "[exited with code 2]\n", "adduser: a bad name")
        tool("su nobody", "su: nobody: no such user\n[exited with code 1]\n", "su: no such user")
        tool("su ada", "", "su ada: a shell of hers")
        tool("whoami", "ada\n", "...whoami: ada")
        tool("echo x > /home/ada/x.txt; whoami | cat", "ada\n", "...the programs she starts are hers")
        tool("adduser bob", "adduser: only root adds users\n[exited with code 1]\n",
             "...ada can't add users")
        tool("su root", "su: only root can be someone else (log in as them)\n[exited with code 1]\n",
             "...nor become root")
        tool("exit", "", "...exit: back to root's shell")
        tool("whoami", "root\n", "...root again")
        # Step 206: owners. What root makes is root's; what ada makes, hers.
        def owners(path):                       # ls -l's last column
            return [l.split()[-1] for l in (m.command("ls -l " + path) or "").splitlines() if l.startswith("  ")]
        m.command("echo hi > r.txt")
        check("owners: root's file", owners("r.txt") == ["root"], repr(owners("r.txt")))
        tool("su ada", "", "owners: as ada...")
        m.command("echo hers > /home/ada/h.txt; mkdir /home/ada/d")
        check("...her file and folder are hers", len(owners("/home/ada")) >= 2 and set(owners("/home/ada")) == {"ada"},
              repr(owners("/home/ada")))
        tool("chown ada r.txt", "chown: r.txt: not allowed\n[exited with code 1]\n",
             "...she can't take root's")
        tool("exit", "", "...(root again)")
        check("owners: adduser gave her her home", owners("/home") == ["ada"], repr(owners("/home")))
        m.command("chown ada r.txt")
        check("chown ada: hers now", owners("r.txt") == ["ada"], repr(owners("r.txt")))
        m.command("chown 7 r.txt; mv r.txt r2.txt")
        check("chown 7: a number, not in /users; moved, still 7's", owners("r2.txt") == ["7"],
              repr(owners("r2.txt")))
        m.command("echo again > r2.txt")
        check("owners: written again by root, still 7's", owners("r2.txt") == ["7"], repr(owners("r2.txt")))
        tool("chown bob r2.txt", "chown: bob: no such user\n[exited with code 1]\n", "chown: no such user")
        tool("chown root /", "chown: /: bad name\n[exited with code 1]\n", "chown: not the root folder")
        tool("rm r2.txt /home/ada/h.txt /home/ada/d", "", "owners: (gone)")
        # Step 207: permissions. bob, another user, and what ada lets him do.
        start = len(m.out)
        m.send("adduser bob\r")
        time.sleep(0.5)
        m.send("pw\r")
        time.sleep(0.3)
        m.send("pw\r")
        m.wait_prompt(start)
        def rights(path):                       # ls -l's: what others may
            return [l.split()[-2] for l in (m.command("ls -l " + path) or "").splitlines() if l.startswith("  ")]
        check("permissions: her home, others can't change it", rights("/home") == ["r-", "r-"],
              repr(rights("/home")))
        tool("su ada", "", "permissions: as ada...")
        m.command("echo dear diary > /home/ada/diary.txt; echo for all > /home/ada/all.txt")
        tool("chmod -r /home/ada/diary.txt; chmod -w /home/ada/all.txt", "", "...chmod -r, chmod -w")
        check("...ls -l: -w, r-", rights("/home/ada/diary.txt /home/ada/all.txt") == ["-w", "r-"],
              repr(rights("/home/ada")))
        tool("cat /home/ada/diary.txt", "dear diary\n", "...she reads hers")
        tool("exit", "", "...(root)")
        tool("su bob", "", "permissions: as bob...")
        tool("cat /home/ada/diary.txt", "cat: /home/ada/diary.txt: not allowed\n[exited with code 1]\n",
             "...he can't read her diary")
        tool("cat /home/ada/all.txt", "for all\n", "...he reads what she lets him")
        tool("rm /home/ada/all.txt", "rm: /home/ada/all.txt: not allowed\n[exited with code 1]\n",
             "...he can't remove it: her home says no")
        tool("mv /home/ada/all.txt mine.txt", "mv: /home/ada/all.txt: not allowed\n[exited with code 1]\n",
             "...nor take it away")
        tool("mkdir /home/ada/b", "mkdir: /home/ada/b: not allowed\n[exited with code 1]\n",
             "...nor make a folder there")
        tool("chmod +r /home/ada/diary.txt", "chmod: /home/ada/diary.txt: not allowed\n[exited with code 1]\n",
             "...nor chmod hers")
        tool("ls /home/bob", "0 files, 0 folders\n", "...his own home: his")
        tool("echo his > /home/bob/b.txt; cat /home/bob/b.txt", "his\n", "...he writes there")
        tool("exit", "", "permissions: (root again)")
        tool("cat /home/ada/diary.txt", "dear diary\n", "permissions: root reads anything")
        tool("chmod -rw /home/bob/b.txt", "", "...and says for anyone's")
        check("...--", rights("/home/bob/b.txt") == ["--"], repr(rights("/home/bob/b.txt")))
        tool("chmod x /home", "Usage: chmod -r|-w|-rw|+r|+w|+rw <path>...\n[exited with code 2]\n",
             "chmod: what?")
        tool("rm /home/ada/diary.txt /home/ada/all.txt /home/bob/b.txt /home/bob", "", "permissions: (gone)")
        tool("rm /home/ada/x.txt /home/ada /users", "", "users: (gone)")

        out = m.command("nap &")
        found = re.fullmatch(r"\[started in the background: pid (\d+)\]\n", out or "")
        check("sh: in the background", found, repr(out))
        nap = found.group(1) if found else "0"
        out = m.command("ps")
        found = re.fullmatch(r"  PID  PARENT  STATE      MEMORY  NAME\n"
                             r"    0       0  sleeping       0K  shell \(kernel\)\n"
                             r" +(\d+)       0  sleeping +\d+K  sh\n"
                             rf" +{nap} +\1  sleeping +\d+K  nap  \(background\)\n"
                             r" +\d+ +\1  running +(\d+)K  ps\n", out or "")
        check("ps: sh, nap, ps, with their parents", found, repr(out))
        # Step 73: a program's stack is mapped as it grows. ps has its file
        # (3 or 4 pages), the stack's top page, and a few more: not the
        # 64 pages of stack (256 KiB) it had at once until then.
        check("...ps's memory: a few pages, not 256 KiB of stack",
              found and int(found.group(2)) < 64, repr(out))
        tool(f"kill {nap}", "", "sh: kill")
        time.sleep(0.2)
        out = m.command("ps")
        check("...it's gone", out is not None and "nap" not in out, repr(out))
        tool(f"kill {nap}", f"sh: kill: {nap}: not a program of ours\n", "sh: kill it again")
        tool("kill 0", "sh: kill: 0: not a program of ours\n", "sh: kill the kernel's shell")
        tool("kill", "Usage: kill <pid>...\n", "sh: kill, no PID")

        tool("sh", "", "sh in sh")
        tool("exit 7", "[exited with code 7]\n", "...exit 7: the outer one tells")
        out = m.command("exit")
        check("exit: back to the kernel's shell", out == "" and m.prompt == "hobby> ", repr(out))
        tool("sh", "", "sh again")
        m.send(CTRL_D)
        out = m.wait_prompt(0)
        check("Ctrl-D: the end of sh's input", out == b"\r\n" and m.prompt == "hobby> ", repr(out))

        # Step 75: copies of a program share the pages of its file. ps
        # counts a page shared by 3 copies as a third, for each.
        def spins(count):             # (A spin just started may not show
            for _ in range(20):       # yet: ps again. Running: "hart 2".)
                out = m.command("ps") or ""
                found = [int(k) for k in re.findall(
                    r"^ +\d+  (?:hart \d|\S+) +(\d+)K  spin  \(background\)$", out, re.M)]
                if len(found) == count:
                    break
                time.sleep(0.2)
            return found, out
        pids = []
        for i in range(3):
            found = re.match(r"\[started in the background: pid (\d+)\]",
                             m.command(f"spin > spin{i}.txt &") or "")
            pids.append(found.group(1) if found else "?")
            if i == 0:
                time.sleep(0.3)
                alone, out1 = spins(1)
        time.sleep(0.3)
        three, out3 = spins(3)
        check("3 spins share their file's pages: each has less memory than one alone",
              len(alone) == 1 and len(three) == 3 and all(k < alone[0] for k in three),
              out1 + out3)
        for pid in pids:
            m.command(f"kill {pid}")
        alone = r"  PID  STATE      MEMORY  NAME\n    0  hart \d         0K  shell \(kernel\)\n"
        for _ in range(20):           # (Their "[exited with code 255]" may
            time.sleep(0.2)           # come in the middle of an output.)
            out = m.command("ps")     # (Step 48: "hart 2", the hart running it.)
            if re.fullmatch(alone, out or ""):
                break
        check("...nothing left running", re.fullmatch(alone, out or ""), repr(out))

        # Step 150: top, every second: spin, the busiest, first; s, by PID.
        found = re.match(r"\[started in the background: pid (\d+)\]",
                         m.command("nice 4 spin > spin.txt &") or "")
        nice_pid = found.group(1) if found else "?"     # (Then spin, its child.)
        m.send("top\r")
        busiest = (rb"\[K\r\n\x1b\[7m  PID  NI   CPU  MEMORY  STATE     NAME +\x1b\[m\x1b\[K\r\n"
                   rb" +(\d+)   4 +(?:9\d|100)% +\d+K  running   spin\x1b\[K\r\n")
        out = m.expect(busiest)
        check("top: spin, nice 4, the busiest: first", out is not None, repr(m.out[-600:]))
        found = re.search(busiest, (out or "").encode(errors="replace"))
        spin_pid = found.group(1).decode() if found else "?"
        m.send("s")
        out = m.expect(rb"\x1b\[m\x1b\[K\r\n +0   0 +\S+ +0K  \S+ +shell \(kernel\)\x1b\[K\r\n")
        check("top: s, by PID: the kernel's shell first", out is not None, repr(m.out[-600:]))
        m.send("q")
        out = m.wait_prompt(0)
        check("top: q, the shell again", out is not None, repr(out))
        m.command(f"kill {spin_pid}")
        m.command(f"kill {nice_pid}")
        for _ in range(20):           # (Its "[exited with code 255]" may
            time.sleep(0.2)           # come in the middle of an output.)
            if re.fullmatch(alone, m.command("ps") or ""):
                break

        # Step 154: hobc -g, and dbg: a breakpoint, the next lines, a
        # variable, the stack, a frame up, out, and on to the end.
        out = m.command("hobc -g sums.hob") or ""
        check("hobc -g: the program, and sums.dbg",
              out.startswith("hobc: wrote sums (") and out.endswith("hobc: wrote sums.dbg\n"), out)
        dbg_text = m.command("cat sums.dbg") or ""
        check("...its files, functions, lines and variables",
              re.search(r"^f 0 sums\.hob$", dbg_text, re.M) is not None
              and re.search(r"^F \d+ \d+ 0 total$", dbg_text, re.M) is not None
              and re.search(r"^L \d+ 0 8$", dbg_text, re.M) is not None
              and re.search(r"^V \d+ \d+ -?\d+ \d+ \d+ i 8 sum i64$", dbg_text, re.M) is not None
              and re.search(r"^G \d+ 0 i 8 calls i64$", dbg_text, re.M) is not None, dbg_text[:600])

        def dbg(line, expected, name):
            m.send(line + "\r")
            out = m.expect(rb"\(dbg\) ")
            got = (out or "").replace("\r\n", "\n")
            if got.startswith(line + "\n"):
                got = got[len(line) + 1:]
            got = got[:-len("(dbg) ")] if got.endswith("(dbg) ") else got
            check(name, got == expected, repr(got))

        m.send("dbg sums\r")
        out = m.expect(rb"\(dbg\) ")
        check("dbg: sums, stopped at its start",
              out is not None and "sums is stopped at its start" in out, repr(out))
        dbg("b total", "breakpoint 1: total, sums.hob:8\n", "dbg: b total, its first line")
        dbg("b 20", "breakpoint 2: main, sums.hob:20\n", "dbg: b 20, a line")
        dbg("c", "breakpoint: total, sums.hob:8\n>    8      calls += 1;\n",
            "dbg: c, to the breakpoint in total")
        dbg("p n", "n = 3\n", "dbg: p n, a parameter")
        dbg("p calls", "calls = 0\n", "dbg: p calls, a global")
        dbg("n", "total, sums.hob:9\n>    9      sum: i64 = 0;\n", "dbg: n, the next line")
        dbg("n", "total, sums.hob:10\n>   10      for i: i64 in 1..n + 1 {\n", "dbg: n again")
        dbg("n", "total, sums.hob:11\n>   11          sum += i;\n", "dbg: n, into the loop")
        dbg("n", "total, sums.hob:10\n>   10      for i: i64 in 1..n + 1 {\n", "dbg: n, around")
        dbg("n", "total, sums.hob:11\n>   11          sum += i;\n", "dbg: n, and in again")
        dbg("p sum", "sum = 1\n", "dbg: p sum, a local, changed")
        dbg("p i", "i = 2\n", "dbg: p i, the loop's")
        dbg("bt", "> #0  total, sums.hob:11\n  #1  main, sums.hob:18\n", "dbg: bt, the stack")
        dbg("up", "#1  main, sums.hob:18\n>   18      first: i64 = total(3);\n", "dbg: up, to main")
        dbg("p name", 'name = "sums"\n', "dbg: p name, main's, a string")
        dbg("o", "main, sums.hob:18\n>   18      first: i64 = total(3);\n", "dbg: o, out of total")
        dbg("n", "main, sums.hob:19\n>   19      second: i64 = total(first);\n", "dbg: n, the next line of main")
        dbg("p first", "first = 6\n", "dbg: p first, total's result")
        dbg("d 1", "", "dbg: d 1, the breakpoint in total goes")
        dbg("c", "breakpoint: main, sums.hob:20\n>   20      print(name);\n",
            "dbg: c, over the second call, to line 20")
        dbg("p second", "second = 21\n", "dbg: p second")
        m.send("c\r")
        out = m.expect(rb"exit code 21\]\r\n")
        check("dbg: c, to the end: sums prints, exits", out is not None and "sums\r\n" in out, repr(out))
        out = m.wait_prompt(0)
        check("dbg: then the shell again", out is not None, repr(out))

        # Step 155: prof: busy's time, where it goes: work, from slow.
        out = m.command("hobc -g busy.hob") or ""
        check("prof: busy, compiled with -g", out.endswith("hobc: wrote busy.dbg\n"), out)
        out = m.command("prof busy") or ""
        rows = {f: (int(s), int(t)) for s, t, f in
                re.findall(r"^ +(\d+)% +(\d+)%  (\w+), busy\.hob:\d+$", out, re.M)}
        samples = re.search(r"^prof: (\d+) samples", out, re.M)
        check("prof: busy ran, said so, and ended",
              "busy: done\n" in out and re.search(r"\[the program ended, exit code \d\]", out)
              and samples and int(samples.group(1)) >= 20, out)
        check("prof: work first, nearly all of the samples in it",
              re.search(r"FUNCTION\n +\d+% +\d+%  work, busy\.hob:7\n", out)
              and rows.get("work", (0, 0))[0] >= 80, out)
        check("prof: slow's total above quick's, main's all",
              rows.get("slow", (0, 0))[1] > 2 * rows.get("quick", (0, 0))[1]
              and rows.get("main", (0, 0))[1] >= 95, out)
        check("prof: the busiest lines, work's first",
              re.search(r"the busiest lines:\n +\d+%  busy\.hob:(8|9)  ", out), out)

        # Step 98: shared memory, counted by mem, freed when nobody has it.
        def shared():
            found = re.search(r"Shared +(\d+) regions, (\d+) pages", m.command("mem") or "")
            return (int(found.group(1)), int(found.group(2))) if found else None
        run("hold 5 3 0", "", "hold: a region, for no time")
        check("...freed as it ended", shared() == (0, 0), repr(shared()))
        holders = []
        for _ in range(2):
            found = re.match(r"\[started in the background: pid (\d+)\]", m.command("hold 5 3 &") or "")
            holders.append(found.group(1) if found else "?")
        time.sleep(0.3)
        check("two holders of key 5: one region, 3 pages", shared() == (1, 3), repr(shared()))
        m.command(f"kill {holders[0]}")
        time.sleep(0.3)
        check("...one killed: it's still there", shared() == (1, 3), repr(shared()))
        m.command(f"kill {holders[1]}")
        time.sleep(0.3)
        check("...both: freed", shared() == (0, 0), repr(shared()))
        m.send("hold 6 2\r")
        time.sleep(0.5)
        m.send(CTRL_C)
        m.wait_prompt(0)
        check("Ctrl-C on a holder: freed too", shared() == (0, 0), repr(shared()))
        m.stop()
    finally:
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} shell tests failed")
    print("All the shell tests passed")


if __name__ == "__main__":
    main()
