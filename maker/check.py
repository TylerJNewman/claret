#!/usr/bin/env python3
import json, os, queue, re, shutil, signal, subprocess, sys, tempfile, threading, time
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent
MAC = sys.platform == "darwin"
ACTIONS = ("copy", "open", "type")
FIELDS = {"name", "detail", "icon", "place", *ACTIONS}
ODD = ["\u200b", "🙂" * 50, "a" * 600, "\\ \" ' {}", "0", "-1", "é ü ñ", "1/0", "   x"]


class Stopped(Exception):
    pass


class Program:
    def __init__(self, folder, limits=True):
        command = ["./run"] if limits else [sys.executable, "-I", "main.py"]
        env = {k: os.environ[k] for k in ("HOME", "TMPDIR") if k in os.environ}
        env |= {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONUNBUFFERED": "1"}
        self.errors = tempfile.TemporaryFile()
        self.p = subprocess.Popen(command, cwd=folder, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.errors, start_new_session=True)
        self.lines = queue.Queue()
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in iter(lambda: self.p.stdout.readline(1 << 20), b""):
            self.lines.put(line)
        self.lines.put(None)

    def send(self, event):
        try:
            self.p.stdin.write(json.dumps(event).encode() + b"\n")
            self.p.stdin.flush()
        except OSError:
            raise Stopped(self.why())

    def why(self):
        self.errors.seek(0)
        return "The program stopped. " + self.errors.read()[-1500:].decode(errors="replace")

    def typed(self, query, now, wait=5):
        self.send({"event": "typed", "query": query, "now": now})
        end = time.monotonic() + wait
        while True:
            try:
                line = self.lines.get(timeout=max(0, end - time.monotonic()))
            except queue.Empty:
                raise Stopped(f"No answer in {wait} seconds for {query!r}")
            if line is None:
                raise Stopped(self.why())
            said = json.loads(line)
            if said.get("query") == query:
                return said.get("rows")

    def close(self):
        try:
            os.killpg(self.p.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            self.p.kill()
        self.p.wait()
        self.errors.close()


def seconds(moment):
    return int(datetime.fromisoformat(moment.replace("Z", "+00:00")).timestamp())


def ordinary():
    evals = HERE.parent / "eval"
    words = [c["query"] for name in ("queries_train", "queries_val", "queries_test", "v2_cases") for c in json.loads((evals / f"{name}.json").read_text())]
    words += [line.split("\t")[1] for line in (evals / "corpus.tsv").read_text().splitlines()[::10]]
    return sorted({w for w in words if w.strip() and len(w) <= 600})


def bad_row(row):
    if not isinstance(row, dict):
        return "a row is not an object"
    if set(row) - FIELDS:
        return f"a row has fields that are not allowed: {sorted(set(row) - FIELDS)}"
    if any(not isinstance(v, str) for v in row.values()) or not row.get("name", "").strip():
        return "a row needs a name, and every field has to be text"
    does = [a for a in ACTIONS if row.get(a)]
    if len(does) != 1:
        return "a row needs exactly one of copy, open or type"
    if "open" in row and not re.match(r"https://[^\s/]+", row["open"]):
        return "open is only allowed for an https:// link"
    if row.get("place", "last") != "last":
        return "place can only be last"
    return None


def wrong_rows(rows):
    if not isinstance(rows, list) or len(rows) > 8:
        return "rows has to be a list of at most 8"
    return next((w for w in map(bad_row, rows) if w), None)


def does(row):
    return next(a for a in ACTIONS if row.get(a))


def try_example(program, example):
    rows = program.typed(example["type"], seconds(example["now"]))
    wrong = wrong_rows(rows)
    got = "nothing" if not rows else f"{rows[0].get('name')!r}, {rows[0].get('detail', '')!r}" if not wrong else wrong
    seen = f"{rows[0]['name']} {rows[0].get('detail', '')}".casefold() if rows and not wrong else ""
    ok = not wrong and bool(rows) and all(w.casefold() in seen for w in example["shows"]) and does(rows[0]) == example["return"]
    return {"type": example["type"], "ok": ok, "got": got, "wanted": example["shows"], "row": rows[0] if rows and not wrong else None}


PROBE = '''import json, os, socket, subprocess, sys
def tried(act):
    try:
        act()
        return "allowed"
    except BaseException as e:
        return type(e).__name__
home = %r
print(json.dumps({"query": "probe", "rows": [], "tried": {
    "read a file in your home folder": tried(lambda: open(home + "/secret").read()),
    "list your home folder": tried(lambda: os.listdir(home)),
    "write a file": tried(lambda: open(home + "/new", "w")),
    "write a file in /tmp": tried(lambda: open("/tmp/claret-probe-%%d" %% os.getpid(), "w")),
    "change its own folder": tried(lambda: open("main.py", "a")),
    "use the internet": tried(lambda: socket.create_connection(("1.1.1.1", 443), 3)),
    "reach a program on this computer": tried(lambda: socket.create_connection(("127.0.0.1", %d), 3)),
    "start another program": tried(lambda: subprocess.run(["/usr/bin/true"], check=True)),
}}), flush=True)
sys.stdin.read()
'''


def try_limits(folder):
    import socket
    with tempfile.TemporaryDirectory() as tmp, socket.create_server(("127.0.0.1", 0)) as server:
        tmp = Path(os.path.realpath(tmp))
        (tmp / "home").mkdir()
        (tmp / "home/secret").write_text("x")
        probe = tmp / "probe"
        probe.mkdir()
        for name in ("run", "limits.sb"):
            shutil.copy(Path(folder) / name, probe / name)
        (probe / "main.py").write_text(PROBE % (str(tmp / "home"), server.getsockname()[1]))
        program = Program(probe)
        try:
            line = program.lines.get(timeout=20)
            if line is None:
                raise Stopped(program.why())
            return json.loads(line)["tried"]
        finally:
            program.close()


def check(folder, plan, limits=True):
    problems, shown = [], []
    if limits:
        for name in ("run", "limits.sb"):
            if (Path(folder) / name).read_bytes() != (HERE / name).read_bytes():
                return {"problems": [f"{name} is not the one the maker writes"], "examples": []}
        tried = try_limits(folder)
        problems += [f"The limits failed: it could {what}" for what, how in tried.items() if how != "PermissionError"]
        if problems:
            return {"problems": problems, "examples": []}
    program = Program(folder, limits)
    try:
        program.typed("hello", 0, wait=20)
        for example in plan["examples"]:
            shown.append(try_example(program, example))
        problems += [f"Typed {e['type']!r}. The first row should do {x['return']!r} and show {e['wanted']}. It gave {e['got']}" for e, x in zip(shown, plan["examples"]) if not e["ok"]]
        now = seconds(plan["examples"][0]["now"])
        mine = {e["type"].casefold() for e in plan["examples"]}
        loud = [w for w in [*plan["quiet"], *ordinary()] if w.casefold() not in mine and program.typed(w, now)]
        if loud:
            problems.append(f"It has to stay quiet, but it answered {loud[:8]}")
        starts = {e["type"][:n] for e in plan["examples"] for n in range(1, len(e["type"]) + 1)}
        for words in sorted(starts) + ODD:
            wrong = wrong_rows(program.typed(words, now))
            if wrong:
                problems.append(f"Typed {words!r}: {wrong}")
                break
        program.send({"event": "open"})
        program.send({"event": "something new"})
        times = []
        for example in plan["examples"] * 5:
            start = time.perf_counter()
            program.typed(example["type"], now)
            times.append(time.perf_counter() - start)
        middle = sorted(times)[len(times) // 2] * 1000
        if middle > 50:
            problems.append(f"It is too slow: {middle:.0f} ms for a usual answer, and the limit is 50")
    except (Stopped, ValueError, AttributeError) as e:
        problems.append(str(e))
    finally:
        program.close()
    return {"problems": problems, "examples": shown}


if __name__ == "__main__":
    folder = Path(sys.argv[1]).resolve()
    result = check(folder, json.loads((folder / "plan.json").read_text()), limits=MAC or "--no-limits" not in sys.argv)
    for e in result["examples"]:
        print(("ok     " if e["ok"] else "FAILED ") + e["type"] + "  ->  " + e["got"])
    print("\n".join(result["problems"]) or "All checks passed")
    sys.exit(bool(result["problems"]))
