#!/usr/bin/env python3
import json, os, queue, shutil, subprocess, sys, tempfile, threading, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import made_up


class Browser:
    def __init__(self, folder, home, tmp):
        env = {"HOME": str(home), "TMPDIR": str(tmp), "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONUNBUFFERED": "1"}
        self.errors = open(tmp / "errors", "ab")
        self.p = subprocess.Popen(["./run"], cwd=folder, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.errors)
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

    def rows(self, query):
        self.send({"event": "typed", "query": query, "now": int(time.time())})
        got = self.until(lambda a: a.get("query") == query)
        return got and got["rows"]

    def names(self, query):
        return [r["name"] for r in self.rows(query) or []]

    def run(self, row, secs=1):
        self.send({"event": "run", "request": row["run"]})
        got = self.until(lambda a: a.get("request") == row["run"], secs)
        return got and got["failed"]

    def kill(self):
        if self.p.poll() is None:
            self.p.kill()
        self.p.wait()
        self.errors.close()


def kept_by_claret(b, base, queries):
    reader = base / "rows"
    subprocess.run(["clang", "-std=c23", "-fobjc-arc", "-w", f"-I{HERE.parents[2] / 'blood'}", *[x for f in ("AppKit", "ApplicationServices", "Carbon", "QuartzCore") for x in ("-framework", f)], str(HERE / "rows.m"), "-o", str(reader)], check=True)
    said = "\n".join(json.dumps({"query": q, "rows": b.rows(q)}) for q in queries)
    done = subprocess.run([str(reader)], input=said, capture_output=True, text=True, env={**os.environ, "HOME": str(base / "home")})
    print(done.stdout.strip())
    return done.returncode == 0


def files(base):
    return {str(p.relative_to(base)): p.stat().st_mtime_ns for p in base.rglob("*") if p.is_file()}


def jobs(folder, home, tmp, res):
    base = folder.parent
    before = files(base)
    b = Browser(folder, home, tmp)
    rows = b.rows("chrome garden")
    names = [r["name"] for r in rows]
    res["before allowing: bookmarks and history, most used first, then a row that offers tabs"] = names == ["Garden shop", "Garden seeds", "Garden planner", "Work garden", "Search Chrome’s Open Tabs Too"]
    if not res["before allowing: bookmarks and history, most used first, then a row that offers tabs"]:
        print(names)
    res["other words, and the word alone, give no rows"] = [b.rows(q) for q in ("garden", "chrome", "tabs", "a chrome garden")] == [[]] * 4
    res["allowing says nothing when it worked"] = b.run(rows[-1]) is None
    (home / "allowed").touch()
    names = b.names("chrome garden")
    res["after allowing: open tabs are in the list"] = "My garden" in names and "Search Chrome’s Open Tabs Too" not in names
    res["tabs: only open tabs"] = sorted(b.names("tabs ")) == ["Lost tab", "My garden", "Train times"]
    res["bookmarks: only bookmarks"] = sorted(b.names("bookmarks garden")) == ["Garden planner", "Garden shop", "Work garden"]
    res["thorium: only Thorium"] = b.names("thorium garden") == ["Garden in Thorium"]
    res["Claret keeps every row"] = kept_by_claret(b, base, ["chrome garden", "tabs ", "bookmarks ", "thorium garden", "chrome seeds"])

    b.run(b.rows("tabs train")[0])
    res["Return on a tab switches to it"] = (home / "opened").read_text() == "Chrome switch 9 1 12"
    b.run(b.rows("bookmarks shop")[0])
    res["Return on a bookmark opens it in its browser"] = (home / "opened").read_text() == "Chrome open https://shop.example/garden"
    b.run(b.rows("thorium garden")[0])
    res["Return on a page opens it in Thorium"] = (home / "opened").read_text() == "Thorium open https://thorium.example/garden"
    res["a tab that is gone is told"] = "not open any more" in (b.run(b.rows("tabs lost")[0]) or "")
    (home / "opened").unlink()
    for bad in ('["page","com.google.Chrome","file:///etc/passwd"]', '["page","com.apple.Terminal","https://x.com"]', '["page","com.google.Chrome"]', '["quit","com.google.Chrome","x"]', "x", "[]", "[1,2,3]"):
        b.send({"event": "run", "request": bad})
    b.send({"event": "typed"}, {"event": "typed", "query": 5}, {"event": "run", "request": 5}, {"event": "x"}, [1], None)
    b.p.stdin.write(b"broken\n\n{\n")
    res["anything else it is sent does nothing"] = b.names("tabs train") == ["Train times"] and not (home / "opened").exists()

    (home / "tabs").write_text("9 1 13\tNew tab here\thttps://new.example/\n")
    b.send({"event": "open"})
    res["opening Claret again looks again"] = b.names("tabs ") == ["New tab here"]
    b.send(*[{"event": "typed", "query": f"chrome g{i}", "now": 0} for i in range(3000)])
    got = []
    b.until(lambda a: got.append(a["query"]) or a["query"] == "chrome g2999")
    res["it skips old lines"] = got[-1] == "chrome g2999" and len(got) < 1500

    now = files(base)
    changed = sorted(k for k in now if before.get(k) != now[k] and k not in ("home/tabs", "home/allowed", "rows", "tmp/errors"))
    print("files changed:", changed)
    res["it writes no files, and leaves the browser's alone"] = changed == [] and (tmp / "errors").read_bytes() == b""
    b.send({"event": "off"})
    res["off ends it"] = b.p.wait(2) == 0
    b.kill()

    big = home / made_up.SUPPORT / "Google/Chrome/Default/History"
    big.unlink()
    db = made_up.history(big, [(f"https://site{i % 900}.example/path/{i}?session={i}", f"Page {i} about topic {i % 777} and Überraschung", i % 40, i % 90, 0) for i in range(100000)], keep=True)
    (home / "tabs").write_text("".join(f"9 1 {i}\tTab {i} about topic {i}\thttps://tab{i}.example/{i}\n" for i in range(500)))
    db.execute("PRAGMA locking_mode = EXCLUSIVE")
    db.execute("BEGIN EXCLUSIVE")
    db.execute("INSERT INTO urls (url, title, visit_count, last_visit_time) VALUES ('https://unsaved.example/', 'x', 1, 1)")
    b = Browser(folder, home, tmp)
    began = time.time()
    first = b.names("chrome topic")
    first_ms = (time.time() - began) * 1000
    slow = []
    for i in range(40):
        began = time.time()
        b.names(f"chrome topic {i}")
        slow.append((time.time() - began) * 1000)
    memory = int(subprocess.run(["ps", "-o", "rss=", "-p", str(b.p.pid)], capture_output=True, text=True).stdout) // 1024
    print(f"100,000 pages and 500 tabs: first {first_ms:.0f} ms, then {sorted(slow)[20]:.1f} ms in the middle and {max(slow):.1f} at most, {memory} MB")
    res["history is read while the browser holds it"] = len(first) == 8 and "history" in " ".join(r["detail"] for r in b.rows("chrome uberraschung")).lower()
    res["it stays fast with a long history"] = first_ms < 1500 and sorted(slow)[20] < 60
    db.rollback()
    db.close()
    b.p.stdin.close()
    res["a closed input ends it"] = b.p.wait(2) == 0
    b.kill()

    (home / "slow").touch()
    b = Browser(folder, home, tmp)
    began = time.time()
    first = b.names("bookmarks garden")
    took = time.time() - began
    b.send({"event": "typed", "query": "chrome garden", "now": 0})
    late = b.until(lambda a: a.get("query") == "chrome garden" and any(r["name"].startswith("Tab ") for r in a["rows"]), 1)
    b.send({"event": "typed", "query": "tabs 499", "now": 0})
    tabs = b.until(lambda a: a.get("query") == "tabs 499" and a["rows"], 5)
    res["a browser that does not answer holds nothing up, and its tabs come later"] = len(first) == 3 and took < 1.6 and late is None and tabs["rows"][0]["name"].startswith("Tab 499")
    b.kill()
    (home / "slow").unlink()

    big.write_bytes(b"SQLite format 3\0" + b"\xff" * 5000)
    (home / made_up.SUPPORT / "Google/Chrome/Default/Bookmarks").write_text('{"roots": {"other": {"children": [5, {"type": "url"}, {"type": "url", "name": 7, "url": []}]}, "x": 5}}')
    b = Browser(folder, home, tmp)
    res["broken files are left out, and the rest still works"] = b.names("bookmarks ") == ["Work garden"] and b.names("tabs 499") == ["Tab 499 about topic 499"]
    b.kill()


def main():
    base = Path(tempfile.mkdtemp(prefix="browser-talk")).resolve()
    res = {}
    try:
        folder, home, tmp = base / "browser", base / "home", base / "tmp"
        subprocess.run(["bash", str(HERE.parent / "build.sh"), str(folder)], check=True, env={**os.environ, "BROWSER_TABS_SOURCE": str(HERE / "stand_in_tabs.m")})
        home.mkdir()
        tmp.mkdir()
        made_up.fill(home)
        jobs(folder, home, tmp, res)
    finally:
        shutil.rmtree(base, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v is not True for v in res.values()))


if __name__ == "__main__":
    main()
