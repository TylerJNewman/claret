#!/usr/bin/env python3
import json, os, shutil, signal, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0, str(ROOT / "eval/goals"))
sys.path.insert(0, str(ROOT / "eval/cartridges"))
from claret_probe import CMD, Claret, build_probe, make_home
from drop_ins import names, reach

NAP = f"71.{os.getpid()}"


def until(true, secs=8):
    end = time.time() + secs
    while not (got := true()) and time.time() < end:
        time.sleep(0.05)
    return got


def pids(*how):
    return subprocess.run(["pgrep", *how], capture_output=True, text=True).stdout.split()


def program(c):
    return pids("-P", str(c.p.pid), "-x", "run")


def napping(which):
    return pids("-f", f"^sleep {NAP}{which}$")


def jobs(c, home, shots):
    res = {}

    def shot(name):
        if shots:
            c.do("shot", path=str((shots / f"{name}.png").resolve()))

    def settled(done, secs=8):
        s = c.do()
        end = time.time() + secs
        while not done(s) and time.time() < end:
            s = c.do(wait=0.1)
        return s

    def says(text):
        return lambda s: any(text in t for t in s["text"])

    def typed(command):
        c.fresh()
        c.do("type", text=f"$ {command}")
        return settled(lambda s: names(s)[:1] == [f"Run {command}"])

    def asked(command):
        typed(command)
        s = c.key("return")
        time.sleep(0.6)
        return s

    def opened():
        path = home / "opened"
        until(path.exists, 3)
        got = path.read_text() if path.exists() else ""
        path.unlink(missing_ok=True)
        return got

    def switch():
        c.fresh()
        c.do("type", text="cartridges")
        c.key("return")
        reach(c, "Terminal")
        return c.key("return")

    s = switch()
    res["on: Claret warns first, and nothing of it runs"] = names(s) == ["Keep Terminal Off", "Turn On Terminal"] and program(c) == []
    c.key("down")
    c.key("return")

    s = typed("echo hello")
    shot("rows")
    res["rows: this Mac first, then each app and saved computer"] = names(s)[:4] == ["Run echo hello", "Open in Rex", "Open in Ghostty", "Run on devbox"] and s["selected"] == 0
    c.key("return")
    s = settled(says("hello\n"))
    shot("output")
    res["read-only: one Return shows the output"] = "hello\n" in s["text"]
    time.sleep(0.5)
    s = c.key("return")
    res["read-only: Return then copies it"] = s["did"] == ["copy_text:hello\n"] and not s["visible"]

    typed("echo hello")
    c.key("return")
    s = settled(says("hello\n"))
    until(lambda: says("⌘Return for Rex  ·  ↑↓ to scroll  ·  Return to copy  ·  Esc to go back")(c.do()), 3)
    s = c.do()
    res["pop out: the page says it, and has a fixed-width font"] = says("⌘Return for Rex  ·  ↑↓ to scroll  ·  Return to copy  ·  Esc to go back")(s) and "Mono" in s["page_font"]
    s = c.key("return", CMD)
    res["pop out: Command Return on the page opens the same command in the app"] = opened() == "Rex||echo hello\n" and not s["visible"]
    log = home / "log"
    log.write_text("began\n")
    follow = lambda: pids("-f", f"^tail -f {log}$")
    typed(f"tail -f {log}")
    c.key("return")
    s = settled(says("began\n"))
    shot("following")
    began = bool(until(follow)) and says("⌘Return for Rex  ·  ↑↓ to scroll  ·  Esc or click away to stop")(s)
    s = c.key("return", CMD)
    res["pop out: a command that never ends is stopped here and opened there"] = began and opened() == f"Rex||tail -f {log}\n" and not s["visible"] and until(lambda: not follow())

    s = asked("touch made")
    shot("question")
    res["asked: one Return shows the exact command and runs nothing"] = "Do this?" in s["text"] and s["whole"] == "touch made" and s["whole_fits"] and names(s) == ["Run touch made", "Open in Rex", "Open in Ghostty", "Run on devbox"] and not (home / "made").exists()
    c.key("esc")
    time.sleep(0.5)
    res["asked: Esc goes back and runs nothing"] = c.do()["query"] == "$ touch made" and not (home / "made").exists()
    asked("touch made")
    c.key("return")
    s = settled(says("It printed nothing."))
    res["asked: a second Return runs it"] = says("It printed nothing.")(s) and (home / "made").exists()

    s = settled(says("⌘Return to choose again"))
    c.key("return", CMD)
    time.sleep(0.6)
    s = c.do()
    res["pop out: after a question, it asks again and opens nothing"] = "Do this?" in s["text"] and s["whole"] == "touch made" and names(s)[0] == "Run touch made" and opened() == ""
    c.key("return", CMD)
    res["pop out: and opens it on the second answer"] = opened() == "Rex||touch made\n"

    typed("echo away")
    s = c.key("return", CMD)
    res["elsewhere: Command Return opens it in the first app"] = opened() == "Rex||echo away\n" and not s["visible"]
    typed("echo away")
    reach(c, "Run on devbox")
    c.key("return")
    res["elsewhere: a saved computer's row opens it there"] = opened() == "Rex|h1|echo away\n"
    asked("touch away")
    asking_only = not (home / "opened").exists()
    c.key("return", CMD)
    res["elsewhere: Command Return on the question opens it, and only then"] = asking_only and opened() == "Rex||touch away\n" and not (home / "away").exists()
    typed("echo broken")
    c.key("return", CMD)
    s = settled(says("Rex did not open that command."))
    shot("failed")
    res["elsewhere: Claret says when an app did not open it"] = s["visible"] and says("Rex did not open that command.")(s)

    def working(which):
        asked(f"echo began; sleep {NAP}{which}")
        c.key("return")
        return settled(says("began\n")), bool(until(lambda: napping(which)))

    s, began = working(1)
    shot("busy")
    s = c.key("return")
    res["busy: Return waits while the command runs"] = began and s["visible"] and says("began\n")(s) and not s["did"] and bool(napping(1))
    c.key("return", CMD)
    res["busy: nor does Command Return do anything to a command that was asked about"] = began and says("began\n")(c.do()) and bool(napping(1)) and opened() == ""
    c.key("esc")
    res["busy: Esc stops the command"] = began and until(lambda: not napping(1))
    _, began = working(2)
    c.do("click_away")
    res["busy: clicking away stops the command"] = began and until(lambda: not napping(2))

    before = program(c)
    switch()
    res["off: the program ends"] = len(before) == 1 and until(lambda: program(c) == [])
    c.fresh()
    s = c.do("type", text="$ echo hello", wait=1)
    res["off: and commands are not offered"] = not any(n.startswith("Run ") for n in names(s))

    switch()
    c.key("down")
    c.key("return")
    _, began = working(3)
    os.kill(c.p.pid, signal.SIGKILL)
    c.p.wait()
    res["killed: nothing outlives a Claret that was killed"] = began and until(lambda: not napping(3))
    return res


def main():
    shots = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    if shots:
        shots.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="claret-term", dir="/private/tmp"))
    try:
        build_probe(tmp / "probe.dylib")
        home = tmp / "home"
        make_home(home, [["Documents/Notes.txt", 1]])
        subprocess.run(["bash", str(HERE.parent / "build.sh"), str(home / ".config/claret/cartridges/terminal")], check=True, stdout=sys.stderr,
                       env={**os.environ, "TERMINAL_APPS_SOURCE": str(HERE / "stand_in_apps.m")})
        c = Claret(tmp / "probe.dylib", home, "hotkey\tnone\n")
        try:
            res = jobs(c, home, shots)
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v is not True for v in res.values()))


if __name__ == "__main__":
    main()
