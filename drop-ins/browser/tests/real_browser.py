#!/usr/bin/env python3
import faulthandler, getpass, http.server, json, os, shutil, sqlite3, subprocess, sys, tempfile, threading, time
from pathlib import Path

if os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
    sys.exit("This edits macOS's permission list and a browser's bookmarks, so it only runs on GitHub's throwaway Macs.")

faulthandler.dump_traceback_later(240, exit=True)
sys.stdout.reconfigure(line_buffering=True)
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import made_up
from talk import Browser

APP, NAME, BUNDLE, FOLDER, WORD = sys.argv[1:6]
SHOTS = Path(sys.argv[6])
WORK = Path(tempfile.mkdtemp(prefix="browser-real")).resolve()
TCC = Path.home() / "Library/Application Support/com.apple.TCC/TCC.db"


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        name = self.path.split("?")[0].strip("/").replace("-", " ") or "home"
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(f"<title>{name.title()}</title><h1>{name}</h1>".encode())

    def log_message(self, *a):
        pass


def tccd(signal):
    subprocess.run(["killall", f"-{signal}", "-u", getpass.getuser(), "tccd"], check=True)


def let(client, kind, value):
    for turn in range(20):
        db = sqlite3.connect(TCC, timeout=0.2)
        tccd("STOP")
        try:
            db.execute("INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags) VALUES ('kTCCServiceAppleEvents', ?, ?, ?, 3, 1, 0, ?, 0)", (client, kind, value, BUNDLE))
            db.commit()
            break
        except sqlite3.OperationalError as busy:
            print("writing the entry again:", busy)
        finally:
            db.close()
            tccd("CONT")
        time.sleep(0.1)
    else:
        sys.exit("macOS never let go of its permission list.")
    time.sleep(1)


def keep_this_version():
    updater = Path.home() / "Library/Application Support/Google/GoogleUpdater"
    shutil.rmtree(updater, ignore_errors=True)
    updater.parent.mkdir(parents=True, exist_ok=True)
    updater.write_text("")


def on_disk():
    at = Path(APP) / "Contents/Info.plist"
    return at.exists() and (at.stat().st_ino, at.stat().st_mtime)


def script(text):
    done = subprocess.run([str(WORK / "apart"), "/usr/bin/osascript", "-e", f'tell application id "{BUNDLE}" to {text}'], capture_output=True, text=True, timeout=30)
    return done.stdout.strip() or done.stderr.strip()


def until(true, secs=20):
    end = time.time() + secs
    while not (got := true()) and time.time() < end:
        time.sleep(0.3)
    return got


def shot(name):
    subprocess.run(["screencapture", "-x", str(SHOTS / f"{NAME}-{name}.png")], check=False)


def why():
    out = SHOTS / f"{NAME}-why.txt"
    if out.exists():
        return
    db = sqlite3.connect(TCC)
    rows = db.execute("SELECT client, client_type, auth_value, auth_reason, indirect_object_identifier, datetime(last_modified, 'unixepoch') FROM access WHERE service = 'kTCCServiceAppleEvents'").fetchall()
    db.close()
    said = ["entries:", *map(str, rows)]
    for ask in (
        ["date"],
        ["ps", "-axo", "pid,user,lstart,command"],
        ["defaults", "read", f"{APP}/Contents/Info", "CFBundleShortVersionString"],
        ["stat", "-x", f"{APP}/Contents/Info.plist"],
        ["codesign", "--verify", "--verbose=2", APP],
        ["lsappinfo", "list"],
        ["log", "show", "--last", "4m", "--info", "--debug", "--style", "compact", "--predicate", 'process == "tccd" OR process == "appleeventsd" OR subsystem == "com.apple.TCC"'],
    ):
        try:
            done = subprocess.run(ask, capture_output=True, text=True, timeout=40)
            said += ["", "$ " + " ".join(ask), done.stdout, done.stderr]
        except subprocess.TimeoutExpired:
            said += ["", "$ " + " ".join(ask), "took too long"]
    out.write_text("\n".join(said))


def settled(b, query, true, secs=6):
    b.send({"event": "typed", "query": query, "now": int(time.time())})
    last = []

    def ready(answer):
        if answer.get("query") == query:
            last[:] = answer["rows"]
        return answer.get("query") == query and true(answer["rows"])

    if b.until(ready, secs) is None:
        print("not as expected for", query, [r["name"] for r in last])
        print(subprocess.run(["sample", str(b.p.pid), "1"], capture_output=True, text=True).stdout[:6000])
        why()
    return last


def main():
    SHOTS.mkdir(parents=True, exist_ok=True)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    site = f"http://127.0.0.1:{server.server_port}"
    data = Path.home() / made_up.SUPPORT / FOLDER
    made_up.bookmarks(data / "Default/Bookmarks", [("Harbour guide", f"{site}/harbour-guide"), ("Kite shop", f"{site}/kite-shop")])
    subprocess.run(["clang", str(HERE / "apart.c"), "-o", str(WORK / "apart")], check=True)
    folder = WORK / "browser"
    subprocess.run(["bash", str(HERE.parent / "build.sh"), str(folder)], check=True)
    run = folder / "run"
    run.rename(folder / "real")
    run.write_text(f'#!/bin/sh\nexec "{WORK}/apart" "{folder}/real"\n')
    run.chmod(0o755)

    subprocess.run(["xattr", "-cr", APP], check=False)
    keep_this_version()
    installed = on_disk()

    def start(*urls, more=()):
        subprocess.run(["open", "-na", APP, "--args", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", *more, *urls], check=True, timeout=30)

    start(f"{site}/red-lantern", f"{site}/blue-lantern", f"{site}/green-lantern")
    time.sleep(8)
    start(f"{site}/second-window-lantern", more=["--new-window"])
    time.sleep(3)
    start(f"{site}/secret-lantern", more=["--incognito"])
    time.sleep(5)
    shot("open")
    for client, kind in (("/usr/bin/osascript", 1), ("com.apple.osascript", 0)):
        let(client, kind, 2)
    print("version:", subprocess.run(["defaults", "read", f"{APP}/Contents/Info", "CFBundleShortVersionString"], capture_output=True, text=True).stdout.strip())
    print("windows, by AppleScript:", script("get {mode, title} of windows"))

    res = {}
    b = Browser(folder, Path.home(), WORK)
    offer = f"Search {NAME}’s Open Tabs Too"
    first = b.names(f"{WORD} harbour")
    print("before allowing:", first)
    res["it can read bookmarks, and offers tabs without asking macOS yet"] = first == ["Harbour Guide" if "Harbour Guide" in first else "Harbour guide", offer]
    for client, kind in ((str(folder / "real"), 1), ("claret-browser", 0)):
        let(client, kind, 0)
    b.send({"event": "open"})
    refused = [r["name"] for r in settled(b, "tabs ", bool)]
    print("refused:", refused)
    res["it says when tabs are off"] = refused == [f"{NAME}’s Open Tabs Are Off"]
    for client, kind in ((str(folder / "real"), 1), ("claret-browser", 0)):
        let(client, kind, 2)
    b.send({"event": "open"})
    began = time.time()
    rows = settled(b, "tabs lantern", lambda rows: len(rows) == 4)
    print(f"tabs, in {(time.time() - began) * 1000:.0f} ms:", json.dumps(rows, ensure_ascii=False))
    names = sorted(r["name"] for r in rows)
    res["it lists the open tabs of both windows, and not the incognito one"] = names == ["Blue Lantern", "Green Lantern", "Red Lantern", "Second Window Lantern"]
    pick = {r["name"]: r for r in rows}

    def front():
        return script("get title of active tab of front window")

    def switched(name):
        script("set minimized of every window whose mode is \"normal\" to true") if name == "Blue Lantern" else None
        subprocess.run(["open", "-a", "Finder"], check=True)
        time.sleep(2)
        failed = b.run(pick[name], 3)
        ok = until(lambda: front() == name, 8)
        time.sleep(1)
        shot(name.lower().replace(" ", "-"))
        app = subprocess.run(["lsappinfo", "info", "-only", "bundleid", subprocess.run(["lsappinfo", "front"], capture_output=True, text=True).stdout.strip()], capture_output=True, text=True).stdout
        print("windows now:", script("get {index, minimized, title} of windows"))
        print("switch to", name, "| said:", failed, "| front tab:", front(), "| front app:", app.strip())
        return failed is None and ok and BUNDLE in app

    if len(pick) == 4:
        res["it switches to a tab in the back of a window"] = switched("Red Lantern")
        res["and to one in another window"] = switched("Second Window Lantern")
        res["and to one in a window that is minimized"] = switched("Blue Lantern")
        script('close (every tab of every window whose title is "Green Lantern")')
        for w in range(1, 5):
            script(f'close (every tab of window {w} whose title is "Green Lantern")')
        failed = b.run(pick["Green Lantern"], 5)
        print("closed tab:", failed)
        res["it says when a tab was closed"] = "not open any more" in (failed or "")
    failed = b.run(b.rows(f"{WORD} kite")[0], 5)
    res["it opens a bookmark in that browser"] = failed is None and bool(until(lambda: front() == "Kite Shop", 10))

    def history():
        b.send({"event": "open"})
        return [r for r in b.rows(f"{WORD} green lantern") if r["detail"].startswith("History")]

    seen = until(history, 40)
    print("history:", seen)
    res["it finds a closed page in the history while the browser runs"] = bool(seen)
    b.send({"event": "open"})
    secret = b.names(f"{WORD} secret")
    print("incognito:", secret)
    res["nothing from the incognito window is found"] = secret == []
    b.kill()
    script("quit")
    res["the browser was not updated during the test"] = on_disk() == installed
    print("error output:", (WORK / "errors").read_text()[:2000])
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v is not True for v in res.values()) or len(res) < 11)


if __name__ == "__main__":
    main()
