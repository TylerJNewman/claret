#!/usr/bin/env python3
import argparse, json, os, shutil, signal, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent / "goals"))
from claret_probe import CMD, Claret, build_probe, make_home

T = f"71.{os.getpid()}"
PLACES = "app\tRex\t/Applications/Rex.app\napp\tGhostty\t/Applications/Ghostty.app\nhost\th1\tdevbox\nhost\th2\tbuild-server\necho\ngit\n\n"


def names(s):
    return [r["name"] for r in s["rows"]]


def page(s):
    return max((t for t in s["text"] if not t.startswith(("Esc", "↑↓"))), key=len, default="")


def wait_for(c, want, secs=8):
    end = time.time() + secs
    s = c.do()
    while time.time() < end and not want(s):
        s = c.do(wait=0.05)
    return s


def ask(c, text):
    c.fresh()
    return c.do("type", text=text)


def confirming(s):
    return "Run this command?" in s["text"]


def go(c):
    s = c.key("return")
    if confirming(s):
        time.sleep(0.5)
        s = c.key("return")
    return s


def run(c, text, want, secs=8):
    ask(c, text)
    go(c)
    return wait_for(c, lambda s: want in "\n".join(s["text"]), secs)


def alive(mark):
    return subprocess.run(["pgrep", "-f", mark], capture_output=True).stdout.split()


def gone(mark, secs=4):
    end = time.time() + secs
    while time.time() < end and alive(mark):
        time.sleep(0.05)
    return not alive(mark)


def started(mark, secs=8):
    end = time.time() + secs
    while time.time() < end and not alive(mark):
        time.sleep(0.05)
    return bool(alive(mark))


def finding(c, home, shot):
    res = {}
    s = ask(c, "echo hello")
    shot("recognized")
    res["find: a command is offered, and typing it runs nothing"] = "Run echo hello" in names(s) and s["did"] == []
    res["find: a tool the shell's own startup file adds is found"] = "Run clarettool now" in names(ask(c, "clarettool now"))
    res["find: a typo, a longer word or other letters give no run row"] = not any(n.startswith("Run ") for q in ["ecko hello", "echoo", "ECHO hi", "clarettoo", "gti status"] for n in names(ask(c, q)))
    res["find: a file that is not a program is not a command"] = "Run notatool" not in names(ask(c, "notatool"))
    s = ask(c, "open")
    res["find: a bare word keeps its other results first"] = names(s)[-1] == "Run open" and (len(names(s)) == 1 or not names(s)[0].startswith("Run "))
    s = ask(c, "sort notes")
    res["find: a file with those words stays above the command"] = names(s) == ["Sort Notes.txt", "Run sort notes"]
    s = ask(c, "$ sort notes")
    res["find: a dollar sign puts the command first"] = names(s)[0] == "Run sort notes"
    ask(c, f"$ touch {home}/made")
    time.sleep(0.5)
    res["find: a command does not run before Return"] = not (home / "made").exists()
    c.fresh()
    c.do("news", name="terminal", text=PLACES)
    s = c.do("type", text="$ git status")
    shot("places")
    res["places: each terminal app and saved host is a row, and this Mac is first"] = names(s)[:5] == ["Run git status", "Open in Rex", "Open in Ghostty", "Run on devbox", "Run on build-server"] and s["selected"] == 0
    return res


def running(c, home, shot):
    res = {}
    s = run(c, "echo hello", "hello")
    shot("output")
    res["run: Return shows the output in Claret"] = page(s) == "hello\n" or "hello\n" in s["text"]
    s = c.key("esc")
    res["run: Esc goes back to what was typed"] = s["query"] == "echo hello"
    res["run: it runs in the home folder"] = f"{os.path.realpath(home)}\n" in run(c, "$ pwd -P", str(home.name))["text"]
    s = run(c, "$ echo out; echo err >&2; exit 3", "status 3")
    shot("failed")
    res["run: errors and the exit status are shown"] = "out\nerr\n\nFailed with exit status 3." in s["text"]
    res["run: a command that prints nothing says so"] = "It printed nothing." in "".join(run(c, "$ true", "printed nothing")["text"])
    res["run: quotes, semicolons and other alphabets arrive as typed"] = "it's; \"ok\" $HOME é 日本 🩸\n" in run(c, "$ echo \"it's; \\\"ok\\\" \\$HOME\" 'é 日本 🩸'", "🩸")["text"]
    began = time.time()
    s = run(c, "$ seq 1 400000", "400000", 20)
    end = wait_for(c, lambda s: page(s).endswith("400000\n"), 20)
    res["run: long output is cut to its end"] = page(end).startswith("Only the end is shown.") and page(end).endswith("\n400000\n") and len(page(end)) < 66000
    res["run: seconds for 400,000 lines"] = round(time.time() - began, 1)
    s = run(c, "$ printf '\\033[31mred\\033[0m \\377\\n'", "red")
    res["run: colors are left out and odd bytes do not hide the text"] = any(t.startswith("red ") for t in s["text"])
    ask(c, "$ kill -9 $$")
    go(c)
    s = wait_for(c, lambda s: "signal 9" in "".join(s["text"]))
    res["run: a command that was killed says so"] = "Ended by signal 9." in s["text"]
    return res


def stopping(c, home, shot):
    res = {}

    def left(name, command, mark, leave):
        ask(c, command)
        go(c)
        began = started(mark)
        leave()
        res[name] = began and gone(mark) or (False if began else "never started")

    esc = lambda: c.key("esc")
    left("stop: Esc stops the command", f"$ sleep {T}1", f"sleep {T}1", esc)
    left("stop: its child processes stop too", f"$ (sleep {T}2 & sleep {T}2) | cat", f"sleep {T}2", esc)
    left("stop: a command left in the background stops too", f"$ sleep {T}3 & echo started", f"sleep {T}3", esc)
    left("stop: one that ignores the polite signal is stopped anyway", f"$ trap '' TERM; sleep {T}4; sleep {T}4", f"sleep {T}4", esc)
    left("stop: jobs with process groups of their own stop too", f"$ perl -e 'setpgrp; exec qw(sleep {T}8)' & sleep {T}8", f"sleep {T}8", esc)
    left("stop: closing Claret's panel stops it", f"$ sleep {T}5", f"sleep {T}5", lambda: c.do("click_away"))
    left("stop: endless output stops", f"$ yes claret{T}", f"yes claret{T}", esc)
    left("stop: a second command replaces nothing of the first", f"$ sleep {T}6", f"sleep {T}6", lambda: run(c, "echo next", "next"))
    began = time.time()
    s = run(c, "$ read -r x; echo \"got[$x]\"; cat; echo end", "end")
    res["stop: a command that asks for input gets none, and ends"] = "got[]\nend\n" in s["text"] and time.time() - began < 3
    ask(c, f"$ sleep {T}7")
    go(c)
    began = started(f"sleep {T}7")
    c.close()
    res["stop: quitting Claret stops it"] = began and gone(f"sleep {T}7")
    return res


def killed(c, home, shot):
    res = {}
    ask(c, f"$ (trap '' TERM HUP PIPE; sleep {T}9) & while :; do echo {T}9; done")
    go(c)
    began = started(f"sleep {T}9")
    os.kill(c.p.pid, signal.SIGKILL)
    c.p.wait()
    res["kill: nothing outlives a Claret that was killed"] = began and gone(f"{T}9")
    return res


def private(c, home, shot):
    word = f"madeup{os.getpid()}secret"
    clip = c.do()["pasteboard"]
    run(c, f"$ echo {word}; echo x >> {home}/count", word)
    left = {"pasteboard": c.do()["pasteboard"] != clip}
    s = c.key("esc")
    s = ask(c, f"echo {word}")
    c.key("return")
    c.key("return")
    time.sleep(1)
    ask(c, "$ ls")
    time.sleep(1.5)
    c.close()
    found = [str(f.relative_to(home)) for f in home.rglob("*") if f.is_file() and word.encode() in f.read_bytes()]
    return {"private: the command and its output are in no file Claret keeps": found == [], "private: running a command leaves the pasteboard alone": not left["pasteboard"],
            "private: files looked at": len([f for f in home.rglob("*") if f.is_file()]), "private: found in": found}


def twice(c, home, shot):
    res = {}
    ask(c, f"$ echo x >> {home}/count; sleep 1")
    c.key("return")
    time.sleep(0.5)
    c.key_now("return")
    c.key_now("return")
    time.sleep(2.5)
    c.do("open")
    time.sleep(1)
    res["twice: Return pressed twice quickly runs it once"] = (home / "count").read_text() == "x\n"
    ask(c, f"$ echo y >> {home}/again")
    go(c)
    time.sleep(1)
    c.do("click_away")
    c.do("open")
    time.sleep(1)
    res["twice: opening the panel again does not run it again"] = (home / "again").read_text() == "y\n"
    return res


def asking(c, home, shot):
    res = {}
    s = ask(c, "$ kill -l")
    shot("risky")
    res["ask: a command that asks has one row, and Command Return does nothing"] = [n for n in names(s) if "Run" in n or "Open in" in n] == ["Run kill -l"] and c.key("return", CMD)["visible"]
    s = c.key("return")
    shot("risky-check")
    res["ask: the first Return only asks"] = confirming(s) and not any("HUP" in t for t in s["text"]) and names(s)[0] == "Run kill -l"
    c.do("repeat", on=True)
    s = c.key("return")
    s = c.do(wait=0.4)
    c.do("repeat", on=False)
    res["ask: holding Return down is not a second Return"] = names(s)[:1] == ["Run kill -l"] and not any("HUP" in t for t in s["text"])
    before = names(s)
    c.do("news", name="terminal", text="app\tRex\t/Applications/Rex.app\nkill\nls\n\n")
    s = c.do(wait=0.4)
    res["ask: news that arrives does not change the question"] = confirming(s) and names(s) == before
    c.key("esc")
    c.do("key", code=18, mods=CMD, ch="1")
    c.do("repeat", on=True)
    c.do("key", code=18, mods=CMD, ch="1")
    s = c.do(wait=0.4)
    c.do("repeat", on=False)
    res["ask: holding Command 1 down is not a second Return"] = names(s)[:1] == ["Run kill -l"] and not any("HUP" in t for t in s["text"])
    c.key("esc")
    c.do("click", row=0)
    c.do("click", row=0, count=2)
    s = c.do(wait=0.4)
    res["ask: a double click is not a second Return"] = names(s)[:1] == ["Run kill -l"] and not any("HUP" in t for t in s["text"])
    res["ask: it says how to go back"] = any("Return to run" in t and "Esc to go back" in t for t in s["text"])
    time.sleep(0.5)
    s = c.do("type", text="ls")
    res["ask: typing there closes the question"] = not confirming(s) and s["query"] == "ls" and names(s)[-1] == "Run ls"
    c.key("return")
    time.sleep(0.6)
    res["ask: and Return no longer runs the first command"] = not any("HUP" in t for t in c.do()["text"])
    ask(c, "$ kill -l")
    c.key("return")
    s = c.key("esc")
    res["ask: Esc goes back without running it"] = s["query"] == "$ kill -l"
    c.key("return")
    time.sleep(0.5)
    c.key("return")
    s = wait_for(c, lambda s: any("HUP" in t for t in s["text"]))
    res["ask: the second Return runs it"] = any("HUP" in t for t in s["text"])
    return res


def whole(c, home, shot):
    res = {}
    for width in (480, 680):
        (home / ".config/claret/config.tsv").write_text(f"hotkey\tnone\ncartridges\tterminal\nwidth\t{width}\n")
        time.sleep(1.5)
        for kind, fill in (("words", "echo a perfectly calm line; "), ("one word", "W"), ("other letters", "日本🩸")):
            tail = "; rm -rf /tmp/claret-no-such-folder"
            line = "$ echo "
            while len((line + fill + tail).encode()) <= 500:
                line += fill
            ask(c, line + tail)
            s = c.key("return")
            if kind == "words":
                shot(f"whole-{width}")
            res[f"whole: {kind}, {width} wide, is shown to its end before it runs"] = s["whole"] == "Run " + (line + tail)[2:] and s["whole_fits"] and s["rows"][0]["name"] == s["whole"]
            c.key("esc")
    ask(c, "$ kill -l")
    s = c.key("return")
    res["whole: a short command is not shown twice"] = s["whole"] == "" and names(s)[0] == "Run kill -l"
    c.key("esc")
    c.key("esc")
    res["whole: it is gone from other lists"] = ask(c, "echo hello")["whole"] == ""
    return res


def words(c, home, shot):
    res = {}
    ask(c, "tee zqx")
    s = c.key("return")
    time.sleep(0.6)
    shot("words")
    res["words: ordinary words that are also a command only ask"] = confirming(s) and names(s)[0] == "Run tee zqx" and not (home / "zqx").exists()
    ask(c, "clarettool now")
    s = c.key("return")
    res["words: a command nobody listed asks too"] = confirming(s)
    time.sleep(0.5)
    c.key("return")
    res["words: a second Return runs it"] = "tool ran" in "".join(wait_for(c, lambda s: "tool ran" in "".join(s["text"]))["text"])
    res["words: a well-known command runs with one Return"] = "plainly\n" in run(c, "echo plainly", "plainly\n")["text"]
    res["words: a variable keeps its dollar sign"] = not any("Run HOME" in n for n in names(ask(c, "$HOME/tools/clarettool x")))
    hidden = ["a\u00a0b", "a\u200bb", "a\u200db", "a\u3000b", "a\u05d0b", "a\u0627b", "a\ufeffb", "a\u2800b", "a\ufe0fb"]
    res["words: text with hidden or right-to-left letters is not offered"] = [q for q in hidden if any(n.startswith("Run ") for n in names(ask(c, "$ ls " + q)))] == []
    plain = ["é", "日本", "🩸", "👩‍👩‍👧", "❤️"]
    res["words: accents, Japanese and emoji are"] = [q for q in plain if names(ask(c, "$ ls " + q))[:1] != ["Run ls " + q]] == []
    return res


def reading(c, home, shot):
    res = {}
    ask(c, f"$ echo one; sleep {T}11; echo two")
    go(c)
    s = wait_for(c, lambda s: "one" in "".join(s["text"]))
    shot("still-running")
    s = c.key("return")
    time.sleep(0.5)
    res["page: Return does nothing while the command runs"] = s["visible"] and not any(d.startswith("copy_text") for d in s["did"]) and bool(alive(f"sleep {T}11"))
    c.key("esc")
    run(c, "$ echo done-now", "done-now")
    time.sleep(0.5)
    s = c.key("return")
    res["page: Return copies once it has ended"] = "copy_text:done-now\n" in s["did"] and not s["visible"]
    s = run(c, f"$ sleep {T}12 >/dev/null 2>&1 & echo hi", "hi")
    s = wait_for(c, lambda s: "background" in "".join(s["text"]), 3)
    res["page: it says that a background job was stopped"] = "background" in "".join(s["text"]) and gone(f"sleep {T}12")
    return res


def again(c, home, shot):
    res = {}

    def reopened():
        c.do("click_away")
        s = c.do("open")
        return s["query"]

    ask(c, "git status x")
    res["again: a line that was not run comes back"] = reopened() == "git status x"
    run(c, "$ echo ran-one", "ran-one")
    res["again: a command that ran does not come back"] = reopened() == ""
    run(c, "$ echo ran-two", "ran-two")
    c.key("esc")
    res["again: nor after Esc"] = reopened() == ""
    ask(c, "$ kill -l")
    c.key("return")
    time.sleep(0.5)
    c.key("return")
    wait_for(c, lambda s: any("HUP" in t for t in s["text"]))
    res["again: nor after a second Return"] = reopened() == ""
    run(c, "$ echo ran-three", "ran-three")
    c.key("esc")
    c.do("type", text="$ echo ran-four")
    res["again: a line typed since does"] = reopened() == "$ echo ran-four"
    return res


def hurry(c, home, shot):
    res = {}
    ran = lambda s: any("HUP" in t for t in s["text"])

    def quick(name, *second):
        ask(c, "$ kill -l")
        c.key_now("return")
        time.sleep(0.05)
        c._send(*second)
        time.sleep(0.6)
        s = c.do()
        res[f"hurry: {name} right after the first Return does not run it"] = confirming(s) and not ran(s)

    quick("Return", "key", {"code": 36, "mods": 0, "ch": "\r"})
    quick("Command 1", "key", {"code": 18, "mods": CMD, "ch": "1"})
    c._send("news", {"name": "terminal", "text": "app\tNowhere\t/Applications/Nowhere.app\n\n"})
    quick("Command Return", "key", {"code": 36, "mods": CMD, "ch": "\r"})
    quick("a click", "click", {"row": 0, "count": 1})
    ask(c, "$ kill -l")
    c._send("burst", {"n": 3})
    time.sleep(0.6)
    s = c.do()
    res["hurry: three Returns at the same moment do not run it"] = confirming(s) and not ran(s)
    c.key("return")
    res["hurry: a Return after a moment does"] = ran(wait_for(c, ran))
    ask(c, "$ kill -l")
    c.do("click", row=0)
    for count in (1, 2, 1):
        time.sleep(0.6)
        c.do("click", row=0, count=count)
    c.do("key", code=18, mods=CMD, ch="1")
    s = c.do(wait=0.4)
    res["clicks: neither a click nor Command 1 ever answers the question"] = confirming(s) and not ran(s)
    c.key("return")
    res["clicks: Return still does"] = ran(wait_for(c, ran, 3))
    ask(c, "$ pwd")
    s = c.do("click", row=0)
    res["clicks: a click runs a command that only reads"] = any(home.name in t for t in wait_for(c, lambda s: any(home.name in t for t in s["text"]), 3)["text"])
    return res


def hosts(c, home, shot):
    res = {}
    c.fresh()
    c.do("news", name="terminal", text="app\tGhostty\t/Applications/Ghostty.app\nhost\th1\tdevbox\necho\n\n")
    s = c.do("type", text="$ echo hello")
    res["hosts: without Rex no host is offered"] = names(s)[:2] == ["Run echo hello", "Open in Ghostty"] and not any("devbox" in n for n in names(s))
    c.fresh()
    c.key("esc")
    s = c.do("start", wait=1, name="terminal", requests=["Ghostty\th1\techo hello"])
    res["hosts: a host with any other app is refused, and says why"] = any("only opens in Rex" in t for t in s["text"])
    return res


def switching(c, home, shot):
    ask(c, f"$ touch {home}/late")
    c.key("return")
    time.sleep(0.5)
    (home / ".config/claret/config.tsv").write_text("hotkey\tnone\n")
    c.key("return")
    time.sleep(1)
    refused = not (home / "late").exists()
    (home / ".config/claret/config.tsv").write_text("hotkey\tnone\ncartridges\tterminal\n")
    time.sleep(2.5)
    ask(c, f"$ echo up; sleep {T}13")
    go(c)
    began = started(f"sleep {T}13")
    (home / ".config/claret/config.tsv").write_text("hotkey\tnone\n")
    ended = gone(f"sleep {T}13")
    s = c.do()
    return {"off: a question still open when it is turned off runs nothing": refused, "off: turning it off in the config file stops the command": began and ended, "off: and the page says so": "turned off" in "".join(s["text"])}


def path(c, home, shot):
    res = {}
    starts = lambda: len((home / "starts").read_text().split())
    said = lambda: page(run(c, "$ echo PATH=$PATH", "PATH="))
    res["path: a failed startup file's output is not taken for the PATH"] = "claret-wrong" not in said() and "/usr/bin" in said()
    for _ in range(3):
        ask(c, "$ x")
    res["path: a broken setup is not started at every open"] = starts() == 1
    (home / "fixed").write_text("")
    time.sleep(31)
    c.fresh()
    time.sleep(1.5)
    res["path: it is tried again later"] = starts() == 2 and "/tools" in said()
    c.fresh()
    time.sleep(1)
    res["path: and then kept"] = starts() == 2
    (home / ".zshrc").write_text(f"echo /tmp/claret-wrong-late; sleep {T}14\n")
    c.do("start", name="terminal", requests=["off", ""])
    time.sleep(6.5)
    res["path: one that takes too long is not used either"] = "claret-wrong" not in said() and gone(f"sleep {T}14")
    (home / ".zshrc").write_text('export PATH="$HOME/newer:$PATH"\n')
    c.do("start", name="terminal", requests=["off", ""])
    time.sleep(1.5)
    res["path: turning it off and on reads it again"] = "/newer" in said()
    return res


def early(c, home, shot):
    s = run(c, "$ clarettool", "ran", 6)
    return {"early: a command typed before the PATH is known waits for it": "tool ran" in "".join(s["text"])}


STARTUP = {
    "path": 'echo x >> "$HOME/starts"\n[ -f "$HOME/fixed" ] || { echo /tmp/claret-wrong-path; exit 3; }\nexport PATH="$HOME/tools:$PATH"\n',
    "early": 'sleep 4\nexport PATH="$HOME/tools:$PATH"\n',
}
PARTS = {"words": words, "reading": reading, "again": again, "hurry": hurry, "hosts": hosts, "switching": switching, "path": path, "early": early, "whole": whole, "finding": finding, "running": running, "stopping": stopping, "asking": asking, "killed": killed, "private": private, "twice": twice}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("part", choices=PARTS)
    ap.add_argument("--shots", type=Path)
    a = ap.parse_args()
    tmp = Path(tempfile.mkdtemp(prefix="claret-term", dir="/private/tmp"))
    home = tmp / "home"
    make_home(home, [["Documents/Sort Notes.txt", 1], ["tools/clarettool", 1], ["tools/notatool", 1]])
    (home / "tools/clarettool").chmod(0o755)
    (home / "tools/clarettool").write_text("#!/bin/sh\necho tool ran\n")
    (home / ".zshrc").write_text(STARTUP.get(a.part, 'echo welcome\nexport PATH="$HOME/tools:$PATH"\n'))
    (home / ".bash_profile").write_text('export PATH="$HOME/tools:$PATH"\n')
    build_probe(tmp / "probe.dylib")
    if a.shots:
        a.shots.mkdir(parents=True, exist_ok=True)
    c = Claret(tmp / "probe.dylib", home, "hotkey\tnone\ncartridges\tterminal\n", {"CFFIXED_USER_HOME": str(home)})
    try:
        c.do("open")
        time.sleep(2)
        res = PARTS[a.part](c, home, lambda name: c.do("shot", path=str((a.shots / f"{name}.png").resolve())) if a.shots else None)
    finally:
        c.close()
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v in (False, "never started") for v in res.values()))


if __name__ == "__main__":
    main()
