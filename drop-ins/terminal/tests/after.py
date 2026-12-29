#!/usr/bin/env python3
import os, pty, re, select, signal, sys, time
from pathlib import Path

LINE = re.search(r'stringWithFormat:@"(trap[^;]*?)", command', (Path(__file__).resolve().parents[1] / "src/apps.m").read_text())[1].replace('\\"', '"').replace("\\n", "\n")


def left_with_a_shell(shell, command, typed):
    pid, fd = pty.fork()
    if pid == 0:
        signal.signal(signal.SIGINT, signal.SIG_DFL)
        os.environ.update(SHELL="/bin/bash", HOME="/private/tmp", BASH_SILENCE_DEPRECATION_WARNING="1")
        os.execv(shell, [shell, "-c", LINE.replace("%@", command)])
    out, asked, began = b"", 0.0, time.time()
    while time.time() - began < 8 and b"alive=4" not in out:
        if typed and b"ready" in out:
            time.sleep(0.2)
            os.write(fd, typed)
            typed = b""
        elif not typed and time.time() - asked > 1:
            asked = time.time()
            try:
                os.write(fd, b"echo alive=$((2+2))\n")
            except OSError:
                break
        if select.select([fd], [], [], 0.05)[0]:
            try:
                got = os.read(fd, 4096)
            except OSError:
                break
            if not got:
                break
            out += got
    os.kill(pid, signal.SIGKILL)
    os.close(fd)
    os.waitpid(pid, 0)
    return b"alive=4" in out, out


def main():
    ok = LINE.count("%@") == 1
    for shell in ("/bin/zsh", "/bin/bash", "/bin/sh"):
        for what, command, typed in (("ends", "echo ready", b""), ("fails", "false", b""), ("is stopped with Control C", "echo ready; sleep 60", b"\x03"),
                                     ("asked for input", "test -t 0 && echo ready && read x && test $x = yes && echo got=$x", b"yes\n")):
            alive, out = left_with_a_shell(shell, command, typed)
            good = alive and (what != "asked for input" or b"got=yes" in out)
            ok &= good
            print(f"{'ok' if good else 'FAILED'}: Rex's line in {shell} leaves a shell when the command {what}")
    sys.exit(not ok)


if __name__ == "__main__":
    main()
