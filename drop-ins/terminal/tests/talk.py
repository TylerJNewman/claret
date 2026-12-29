#!/usr/bin/env python3
import json, os, queue, shutil, signal, subprocess, sys, tempfile, threading, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
OPEN_FILES = "for i in 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do /bin/test -e /dev/fd/$i && echo open $i; done; echo end"
PROMISED = {"HOME", "TMPDIR", "PATH", "LANG", "PYTHONDONTWRITEBYTECODE", "PYTHONUNBUFFERED"}


class Terminal:
    def __init__(self, folder, home, tmp):
        env = {"HOME": str(home), "TMPDIR": str(tmp), "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONUNBUFFERED": "1"}
        assert set(env) == PROMISED
        self.errors = open(tmp / "errors", "ab")
        self.p = subprocess.Popen(["./run"], cwd=folder, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.errors, start_new_session=True)
        self.lines = queue.Queue()
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.p.stdout:
            self.lines.put(json.loads(line))

    def send(self, *events):
        self.p.stdin.write(b"".join(json.dumps(e, ensure_ascii=False).encode() + b"\n" for e in events))
        self.p.stdin.flush()

    def until(self, wanted, secs=15):
        end = time.time() + secs
        while (left := end - time.time()) > 0:
            try:
                line = self.lines.get(timeout=left)
            except queue.Empty:
                break
            if wanted(line):
                return line
        return None

    def quiet(self, secs=0.4):
        time.sleep(secs)
        got = []
        while not self.lines.empty():
            got.append(self.lines.get())
        return got

    def typed(self, query, wanted=lambda rows: True, secs=15):
        self.send({"event": "typed", "query": query, "now": 0})
        got = self.until(lambda a: a.get("query") == query and wanted(a["rows"]), secs)
        return got and got["rows"]

    def page(self, command):
        self.send({"event": "page", "request": command})
        return self.until(lambda a: a.get("request") == command and not a.get("busy"))

    def kill(self):
        if self.p.poll() is None:
            self.p.kill()
        self.p.wait()
        self.errors.close()


def alive(pids):
    out = subprocess.run(["ps", "-o", "pid=,stat=", "-p", ",".join(map(str, pids))], capture_output=True, text=True).stdout
    return [line for line in out.splitlines() if "Z" not in line.split()[1]]


def gone(pids, secs=4):
    end = time.time() + secs
    while alive(pids) and time.time() < end:
        time.sleep(0.05)
    return not alive(pids)


def kept_by_claret(t, base):
    reader = base / "rows"
    subprocess.run(["clang", "-std=c23", "-fobjc-arc", "-w", f"-I{HERE.parents[2] / 'blood'}", *[x for f in ("AppKit", "ApplicationServices", "Carbon", "QuartzCore") for x in ("-framework", f)], str(HERE / "rows.m"), "-o", str(reader)], check=True)
    queries = ["git status", "ls", "$ ls", "$ rm x", "aws sso login", "$ aws sso login", "$ vim x", "$ cat a:b", "$ echo \"a\\b\" | tee 'c' && rm -rf ~/x", "$ echo 🩸❤️ ünï 日本語"]
    queries += ["$ echo " + letter * (493 // len(letter.encode())) for letter in ("a", "é", "🩸", '"', "\\")]
    said = "\n".join(json.dumps({"query": q, "rows": t.typed(q)}) for q in queries)
    done = subprocess.run([str(reader)], input=said, capture_output=True, text=True, env={**os.environ, "HOME": str(base / "home")})
    print(done.stdout.strip())
    return done.returncode == 0


def jobs(folder, home, tmp, res):
    def start():
        t = Terminal(folder, home, tmp)
        assert t.typed("ls -la", bool)
        t.quiet(0.2)
        return t

    def working(t, stubborn=False):
        note = home / "pids"
        note.unlink(missing_ok=True)
        first = "trap '' TERM; " if stubborn else ""
        command = f"{first}sleep 987 & (sleep 987 & echo $! >> {note}; wait) & echo $$ $! >> {note}; echo began; sleep 987; sleep 987"
        t.send({"event": "page", "request": command})
        assert t.until(lambda a: a.get("busy") and "began" in a["page"])
        end = time.time() + 5
        while len(pids := note.read_text().split()) < 3 and time.time() < end:
            time.sleep(0.05)
        assert len(alive(pids)) == 3
        return pids

    t = start()
    rows = t.typed("git status")
    res["typed: a command that only reads runs on one Return"] = rows[0]["page"] == "git status" and json.loads(rows[0]["other"]["run"]) == ["Rex", "", "git status"]
    rows = t.typed("$ rm x")
    res["typed: another command asks, with the exact text"] = len(rows) == 1 and rows[0]["ask"]["text"] == "rm x" and [r["name"] for r in rows[0]["ask"]["rows"]] == ["Run rm x", "Open in Rex", "Open in Ghostty", "Run on devbox"]
    res["typed: Claret keeps every row"] = kept_by_claret(t, folder.parent)
    res["typed: other words give no rows"] = t.typed("holiday photos") == []
    t.send(*[{"event": "typed", "query": f"$ echo {i}", "now": 0} for i in range(3000)])
    got = []
    t.until(lambda a: got.append(a["query"]) or a["query"] == "$ echo 2999")
    res["typed: reads ahead and skips old lines"] = got[-1] == "$ echo 2999" and len(got) < 1500
    slow = []
    for i in range(50):
        began = time.time()
        t.typed(f"$ echo {i} x")
        slow.append((time.time() - began) * 1000)
    print("ms to answer, middle and slowest:", round(sorted(slow)[25], 2), round(max(slow), 2))
    res["typed: answers fast"] = sorted(slow)[25] < 20
    t.quiet()
    t.send({"event": "typed", "now": 0}, {"event": "file", "query": "ls -la"}, {"event": "action"}, {"event": "page"}, {"event": "stop"}, [1], "x", None)
    t.p.stdin.write(b"broken\n\n{\n")
    res["other events and broken lines give nothing"] = t.quiet() == [] and t.typed("ls -la", bool) is not None

    t.send({"event": "page", "request": "echo one; sleep 0.5; echo two"})
    pages = [t.until(lambda a: "request" in a)]
    while pages[-1].get("busy"):
        pages.append(t.until(lambda a: "request" in a))
    res["page: says it is running at once, then shows what comes"] = pages[0]["page"] == "Running…" and any(p["page"].strip() == "one" for p in pages) and pages[-1]["page"] == "one\ntwo\n"
    res["page: every answer asks for the fixed-width font"] = all(p["fixed"] is True for p in pages)
    res["page: a failure is told"] = t.page("echo no; exit 3")["page"] == "no\n\nFailed with exit status 3."
    res["page: a command gets no input"] = t.page("cat; echo end")["page"] == "end\n"
    fds = t.page(OPEN_FILES)["page"]
    if fds != "end\n":
        print("open files:", fds)
    res["page: a command gets no open files of the drop-in"] = fds == "end\n"
    res["page: and an open one would be seen"] = t.page("exec 9</dev/null; " + OPEN_FILES)["page"] == "open 9\nend\n"
    if shell := os.environ.get("TERMINAL_CHECK_SHELL"):
        res["page: it runs in the login shell"] = t.page("ps -o comm= -p $$; echo $SHELL")["page"].split() == [shell, shell]
    env = dict(line.split("=", 1) for line in t.page("/usr/bin/env")["page"].splitlines() if "=" in line)
    res["page: the environment has the shell, the PATH it sets, and no Python settings"] = "tools" in env["PATH"] and {"SHELL", "USER", "LOGNAME"} <= set(env) and not any(k.startswith("PYTHON") for k in env)
    agent = subprocess.run(["/bin/launchctl", "getenv", "SSH_AUTH_SOCK"], capture_output=True, text=True).stdout.strip()
    res["page: git over SSH finds the key agent"] = env.get("SSH_AUTH_SOCK", "") == agent
    res["page: starts in the home folder"] = os.path.realpath(t.page("pwd")["page"].strip()) == os.path.realpath(home)
    res["page: what is left behind is stopped"] = "background was stopped" in t.page("sleep 987 >/dev/null 2>&1 & echo x")["page"]

    rows = t.typed("$ echo hi")
    t.send({"event": "run", "request": rows[3]["run"]})
    time.sleep(0.4)
    res["run: goes to the app and host of the row"] = (home / "opened").read_text() == "Rex|h1|echo hi\n"
    (home / "opened").unlink()
    broken = json.dumps(["Rex", "", "broken"])
    t.send({"event": "run", "request": broken})
    res["run: a failure is told"] = t.until(lambda a: a.get("request") == broken) == {"request": broken, "failed": "Rex did not open that command."}

    pids = working(t)
    t.send({"event": "stop"})
    res["stop ends the command and what it started"] = gone(pids)
    res["stop: and nothing more is said"] = not any(a.get("request") for a in t.quiet())
    trace = home / "trace"
    trace.touch()

    def leaves(words):
        return {"event": "page", "request": f"sleep 0.3; echo {words} >> {trace}"}

    for i in range(20):
        t.send(leaves(f"stopped {i}"), {"event": "stop"})
        time.sleep(0.45)
    ran = len(trace.read_text().splitlines())
    print("commands that ran on after page and stop in one write:", ran, "of 20")
    res["stop: a page closed at once does not run on"] = ran == 0
    trace.write_text("")
    for i in range(5):
        t.send(leaves("first"), {"event": "stop"}, leaves("second"))
        t.until(lambda a: a.get("request", "").endswith(f"second >> {trace}") and not a.get("busy"))
    res["stop: only the page opened after it runs"] = trace.read_text() == "second\n" * 5
    lost = 0
    for i in range(20):
        (home / "opened").unlink(missing_ok=True)
        t.send({"event": "run", "request": json.dumps(["Rex", "", f"echo {i}"])}, {"event": "stop"})
        end = time.time() + 2
        while not (home / "opened").exists() and time.time() < end:
            time.sleep(0.01)
        lost += not (home / "opened").exists() or (home / "opened").read_text() != f"Rex||echo {i}\n"
    (home / "opened").unlink(missing_ok=True)
    res["stop: does not cancel what was opened in an app"] = lost == 0
    pids = working(t, stubborn=True)
    t.send({"event": "stop"})
    res["stop ends a command that ignores being asked"] = gone(pids)
    pids = working(t)
    now = t.page("echo new")
    res["a new command ends the old one"] = now["page"] == "new\n" and gone(pids)
    t.kill()

    def ends(how, stubborn=False):
        t = start()
        pids = working(t, stubborn)
        began = time.time()
        how(t)
        t.p.wait(5)
        took = time.time() - began
        done = gone(pids)
        t.kill()
        return done and took < 1

    def closed(t):
        t.p.stdin.close()

    def unread(t):
        t.p.stdout.close()
        t.p.stdin.close()

    def at_once(how):
        trace.write_text("")
        for i in range(5):
            t = start()
            how(t, leaves("left"))
            t.p.wait(5)
            t.kill()
        time.sleep(0.6)
        ran = len(trace.read_text().splitlines())
        print("commands that ran on after it ended:", ran, "of 5")
        return ran == 0

    def last(t, page):
        t.send(page)
        t.p.stdin.close()

    res["a page and off in one write leaves nothing running"] = at_once(lambda t, page: t.send(page, {"event": "off"}))
    res["a page and then a closed input leaves nothing running"] = at_once(last)
    trace.unlink()
    res["off ends it, within a second"] = ends(lambda t: t.send({"event": "off"}))
    res["off ends a command that ignores being asked"] = ends(lambda t: t.send({"event": "off"}), True)
    res["a closed input ends it"] = ends(closed)
    res["a closed input ends a command that ignores being asked"] = ends(closed, True)
    res["being killed ends it"] = ends(lambda t: t.p.kill())
    res["being killed ends a command that ignores being asked"] = ends(lambda t: t.p.kill(), True)
    res["its whole group being killed ends it"] = ends(lambda t: os.killpg(t.p.pid, signal.SIGKILL))


def main():
    base = Path(tempfile.mkdtemp(prefix="terminal-talk"))
    res = {}
    try:
        folder, home, tmp = base / "terminal", base / "home", base / "tmp"
        subprocess.run(["bash", str(HERE.parent / "build.sh"), str(folder)], check=True, env={**os.environ, "TERMINAL_APPS_SOURCE": str(HERE / "stand_in_apps.m")})
        (home / "tools").mkdir(parents=True)
        tmp.mkdir()
        for name in (".zshrc", ".bash_profile"):
            (home / name).write_text('export PATH="$HOME/tools:$PATH"\n')
        jobs(folder, home, tmp, res)
        left = {str(p.relative_to(base)) for p in base.rglob("*") if p.is_file()} - {"terminal/card", "terminal/run", "rows", "home/.zshrc", "home/.bash_profile", "home/pids", "tmp/errors"}
        print("files left:", sorted(left))
        kept = [p for p in base.rglob("*") if p.is_file() and p.name not in ("run", "rows", "pids") and b"holiday" in p.read_bytes()]
        res["nothing typed is kept, and nothing is logged"] = not kept and (tmp / "errors").read_bytes() == b""
        res["it writes no files"] = left == set()
    finally:
        shutil.rmtree(base, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v is not True for v in res.values()))


if __name__ == "__main__":
    main()
