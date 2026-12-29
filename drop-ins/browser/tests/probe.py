import sys
WAY = sys.argv[1]
sys.argv = ["x", "/Applications/Google Chrome.app", "Chrome", "com.google.Chrome", "Google/Chrome", "chrome", "/tmp/evidence"]
import real_browser as r
import faulthandler, sqlite3, subprocess, threading, time
faulthandler.cancel_dump_traceback_later()
r.SHOTS.mkdir(parents=True, exist_ok=True)
subprocess.run(["clang", str(r.HERE / "apart.c"), "-o", str(r.WORK / "apart")], check=True)
subprocess.run(["xattr", "-cr", r.APP]); r.keep_this_version()
subprocess.run(["open", "-na", r.APP, "--args", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "about:version"], check=True)
time.sleep(10)
for c, k in (("/usr/bin/osascript", 1), ("com.apple.osascript", 0)):
    r.let(c, k, 2)
ask = lambda: r.script("get title of active tab of front window")
print("PROBE", WAY, "before:", ask())
stop = False
def busy():
    while not stop:
        try: ask()
        except Exception: pass
threads = [threading.Thread(target=busy, daemon=True) for _ in range(4)]
[t.start() for t in threads]
real_sleep, r.time.sleep = time.sleep, lambda s: real_sleep(0.02)
def plain(c, k, v):
    db = sqlite3.connect(r.TCC)
    db.execute("INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags) VALUES ('kTCCServiceAppleEvents', ?, ?, ?, 3, 1, 0, ?, 0)", (c, k, v, r.BUNDLE)); db.commit(); db.close(); real_sleep(0.02)
began = time.time(); n = 0
while time.time() - began < 90:
    (r.let if WAY == "paused" else plain)("some-other-program", 0, 2 if n % 2 else 0); n += 1
stop = True; real_sleep(3)
print("PROBE", WAY, "writes:", n, "| after:", ask())
text = subprocess.run(["log", "show", "--last", "3m", "--info", "--debug", "--style", "compact", "--predicate", 'process == "tccd" AND eventMessage CONTAINS "database is locked"'], capture_output=True, text=True).stdout
print("PROBE", WAY, "tccd found it locked:", text.count("tccd["))
