#!/usr/bin/env python3
"""shell.py - test the shell's command line, in hobby_os: redirection and
quotes (step 36), pipes (step 37).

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
  early, in the background, Ctrl-C and Ctrl-D.
"""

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

PROGRAMS = [os.path.join(ROOT, "build", "user", p) for p in ("wc", "hello")]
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
        done = m.expect(rb"exited with code 0\]")
        check("...it ends", done is not None, m.out.decode(errors="replace"))
        run("cat bg.txt", "1 lines, 10 words, 67 bytes\n", "...its output")

        # Quotes.
        run("echo 'a  <b> | c & d'", "a  <b> | c & d\n", "'quotes': signs and spaces as they are")
        run('echo "it\'s"', "it's\n", '"double quotes"')
        run("echo a'b c'd   e", "ab cd e\n", "quotes in a word; one space between words")
        run("echo 'out put' > 'my file'", "", "quoted file names")
        run("cat 'my file'", "out put\n", "...the file")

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
        done = m.expect(rb"wc \(pid \d+\) exited with code 0\]")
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
        m.stop()
    finally:
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} shell tests failed")
    print("All the shell tests passed")


if __name__ == "__main__":
    main()
