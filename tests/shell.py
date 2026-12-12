#!/usr/bin/env python3
"""shell.py - test the shell's command line, in hobby_os: redirection and
quotes (step 36).

    python3 tests/shell.py          (make test runs it too)

This boots hobby_os with a disk holding wc and hello, types command lines
into the shell, and checks what they print and the files they write:

- > a new file, >> at the end of one, < a file as the input, both at once;
- with the shell's own commands (ls, echo, help...) as well as programs;
- in the background (&);
- quotes;
- the mistakes, each with its message.
"""

import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from machine import Machine, MKFS                 # tools/machine.py

PROGRAMS = [os.path.join(ROOT, "build", "user", p) for p in ("wc", "hello")]
HELLO_TXT = os.path.join(ROOT, "disk", "hello.txt")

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
        subprocess.check_call([sys.executable, MKFS, "--new", image, HELLO_TXT] + PROGRAMS,
                              stdout=subprocess.DEVNULL)
        hello = open(HELLO_TXT).read()
        m = Machine(image)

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
              out == f"5 lines, 31 words, {len(listed)} bytes\n", out)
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
        m.stop()
    finally:
        shutil.rmtree(tmp)
    if failed:
        sys.exit(f"{failed} shell tests failed")
    print("All the shell tests passed")


if __name__ == "__main__":
    main()
