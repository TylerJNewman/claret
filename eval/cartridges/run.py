#!/usr/bin/env python3
import argparse, json, math, os, shutil, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent / "goals"))
from claret_probe import Claret, build_probe, make_home


def calculator(c, cases):
    out = []
    for split, q, want in cases:
        c.fresh()
        s = c.do("type", text=q)
        got = [r["name"] for r in s["rows"] if r["kind"] == 4]
        out.append((split, q, want, got[0] if got else "", s["type_ms"]))
    return out


STUCK = """
#import <AppKit/AppKit.h>
int main(void) {
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    [NSApp finishLaunching];
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:1];
    for (NSEvent *e; (e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:end inMode:NSDefaultRunLoopMode dequeue:YES]);) [NSApp sendEvent:e];
    sleep(50);
}
"""


BACK = """
#import <AppKit/AppKit.h>
int main(void) {
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(0); });
    [NSApp run];
}
"""


def test_app(tmp, name, code):
    exe = tmp / f"{name}.app/Contents/MacOS/{name}"
    exe.parent.mkdir(parents=True)
    (tmp / f"{name}.m").write_text(code)
    subprocess.run(["clang", "-fobjc-arc", "-framework", "AppKit", str(tmp / f"{name}.m"), "-o", str(exe)], check=True)
    (exe.parents[1] / "Info.plist").write_text(f'<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.claret.{name.lower()}</string><key>CFBundleExecutable</key><string>{name}</string><key>CFBundleName</key><string>{name}</string></dict></plist>')
    return exe.parents[2]


def stuck_app(tmp):
    subprocess.run(["open", "-g", str(test_app(tmp, "Stucktest", STUCK))], check=True)
    time.sleep(3)


def running(name):
    return len(subprocess.run(["pgrep", "-x", name], capture_output=True).stdout.split())


def names(s):
    return [r["name"] for r in s["rows"] if r["kind"] == 4]


def jobs(c, tmp, shots, ask):
    res = {}

    def shot(name):
        if shots:
            c.do("shot", path=str((shots / f"{name}.png").resolve()))

    now = int(time.time())
    c.fresh()
    s = c.do("type", text="18% tip on 62.50")
    shot("calculator")
    res["calculator: VoiceOver reads the answer and the sum"] = "11.25, 18% of 62.50" in [a["label"] for a in s["ax"]]
    s = c.key("return")
    res["calculator: Return copies the answer"] = s["did"] == ["copy_text:11.25"] and not s["visible"]

    c.do("open", wait=1.6)
    s = c.do("type", text="quit stuckt")
    res["quit: a plain quit is offered first"] = names(s) == ["Quit Stucktest"]
    c.key("return")
    time.sleep(3.6)
    c.do("open", wait=1)
    s = c.do("type", text="quit stuckt")
    shot("quit")
    res["quit: an app that did not quit can be force quit"] = running("Stucktest") == 1 and names(s) == ["Quit Stucktest", "Force Quit Stucktest"] and "Did not quit" in s["text"]
    s = c.do("type", text="")
    res["quit: an app that did not quit is offered as soon as Claret opens"] = names(s) == ["Force Quit Stucktest"] and s["rows"][0]["kind"] == 0
    c.do("type", text="quit stuckt")
    c.key("down")
    c.key("return")
    time.sleep(1)
    res["quit: Return closes the stuck app"] = running("Stucktest") == 0

    back = test_app(tmp, "Backtest", BACK)
    c.do("open", wait=1)
    c.do("type", text="quit backt")
    copies = []
    for _ in range(2):
        copies.append(subprocess.Popen([str(back / "Contents/MacOS/Backtest")]))
        time.sleep(1.5)
    s = c.do("type", text="quit backt")
    res["quit: a background app opened while Claret is open is listed"] = names(s) == ["Quit Backtest"] * 2
    c.do("open", wait=1)
    s = c.do("type", text="quit backt")
    shot("quit-background")
    res["quit: two copies of a background app are listed when named"] = names(s) == ["Quit Backtest"] * 2 and len({x for x in s["text"] if x.startswith("In background  ·  Opened ")}) == 2
    s = c.do("type", text="quit ")
    res["quit: background apps stay out of the plain list"] = "Quit Backtest" not in names(s) and len(names(s)) > 0
    c.do("type", text="quit backt")
    c.key("return")
    time.sleep(1.5)
    res["quit: Return quits only the copy that was chosen"] = sum(p.poll() is None for p in copies) == 1
    c.do("open", wait=1)
    left = names(c.do("type", text="quit backt"))
    [p for p in copies if p.poll() is None][0].kill()
    time.sleep(1.5)
    s = c.do("type", text="quit backt")
    res["quit: a background app that quit leaves the list"] = left == ["Quit Backtest"] and "Quit Backtest" not in names(s)
    for p in copies:
        p.kill()

    c.do("open", wait=1.6)
    c.do("news", name="quit", text="1\t0\t0\t\t/A/Notes.app\tNotes\n2\t0\t0\t\t/A/Safari.app\tSafari")
    c.do("type", text="quit")
    s = c.do("news", name="quit", text="1\t0\t0\t\t/A/Notes.app\tNotes\n2\t1\t0\t\t/A/Safari.app\tSafari")
    res["quit: news of a stuck app does not move the choice"] = names(s) == ["Quit Safari", "Force Quit Safari", "Quit Notes"] and s["selected"] == 2
    c.do("news", name="quit", text="1\t1\t0\t\t/A/Notes.app\tNotes\n2\t1\t0\t\t/A/Safari.app\tSafari")
    s = c.key("return")
    res["quit: Return never force quits an app that was chosen to quit"] = s["did"] == ["cartridge:quit 1 /A/Notes.app"]

    c.do("open", wait=1.6)
    c.do("news", name="quit", text="1\t0\t0\t\t/A/Notes.app\tNotes\n2\t0\t0\t\t/A/Safari.app\tSafari")
    c.do("type", text="quit")
    s = c.do("news_then_return", name="quit", text="1\t0\t0\t\t/A/Notes.app\tNotes\n2\t1\t0\t\t/A/Safari.app\tSafari")
    res["quit: Return at the same moment as news acts on the row that was showing"] = s["did"] == ["cartridge:quit 1 /A/Notes.app"]

    c.fresh()
    c.do("news", name="meeting", text=f"ok\n{now + 300}\t{now + 2100}\tDesign review\tme@example.com\t\t\thttps://meet.google.com/abc-defg-hij\n{now + 7200}\t{now + 9000}\tDentist\t\t\t12 High St\t\n")
    s = c.do()
    shot("meeting-soon")
    res["meeting: one that starts soon shows on the opening list, below the apps"] = names(s) == ["Design review"] and s["rows"][0]["kind"] == 0
    s = c.do("type", text="meeting")
    shot("meeting")
    res["meeting: typing meeting lists what is next"] = names(s) == ["Design review", "Dentist"]
    s = c.key("return")
    res["meeting: Return joins the call"] = s["did"] == ["open_url:https://meet.google.com/abc-defg-hij?authuser=me@example.com"]

    c.fresh()
    s = c.do("type", text="google blood language")
    s = c.key("return")
    res["search: Return searches Google"] = s["did"] == ["open_url:https://www.google.com/search?q=blood%20language"]
    if ask:
        c.fresh()
        s = c.do("type", text="ask what is the capital of Australia")
        shot("ask")
        res["ask: installed tools are offered"] = "Search Google" in names(s) and any(n.startswith("Ask ") for n in names(s))
        for _ in range(next(i for i, n in enumerate(names(s)) if n.startswith("Ask "))):
            c.key("down")
        s = c.key("return")
        shot("ask-working")
        began = time.time()
        while time.time() - began < 30 and not any("Canberra" in t for t in s["text"]):
            s = c.do(wait=0.3)
        shot("ask-answer")
        res["ask: the answer shows in Claret"] = any("Canberra" in t for t in s["text"])
        res["ask: seconds to answer"] = round(time.time() - began, 1)
        s = c.key("esc")
        res["ask: Esc goes back to the question"] = s["query"] == "ask what is the capital of Australia"

    c.fresh()
    s = c.do("type", text="cartridges")
    s = c.key("return")
    shot("cartridges")
    res["list: every cartridge can be turned on or off"] = len(names(s)) == min(8, len([p for p in (HERE.parents[1] / "blood/cartridges").iterdir() if p.is_dir()]))
    config = tmp / "home/.config/claret/config.tsv"
    count = len([p for p in (HERE.parents[1] / "blood/cartridges").iterdir() if p.is_dir()])

    def turn(name):
        s = c.do("state")
        for _ in range(2 * count):
            if s["rows"][s["selected"]]["name"] == name:
                break
            s = c.key("down")
        c.key("return")
        return config.read_text()

    off = turn("Calculator")
    res["list: Return turns one off and on again, and it is saved"] = "cartridges\tmeeting,quit,ask\n" in off and "cartridges\tmeeting,quit,ask,calculator\n" in turn("Calculator")
    quit_off = "cartridges\tmeeting,ask,calculator\n" in turn("Quit a Stuck App")
    c.key("return")
    c.fresh()
    s = c.do("type", text="quit ")
    res["list: turning Quit off and on again still lists open apps"] = quit_off and any(n.startswith("Quit ") for n in names(s))
    return res


def off_job(dylib, tmp):
    make_home(tmp / "off", [["Documents/Notes.txt", 1]])
    c = Claret(dylib, tmp / "off", "hotkey\tnone\n")
    try:
        seen = []
        for q in ["", "12*7", "quit", "meeting", "ask why", "google x"]:
            c.fresh()
            seen += names(c.do("type", text=q)) if q else names(c.do())
        c.fresh()
        (tmp / "off/.config/claret/config.tsv").write_text("hotkey\tnone\ncartridges\tquit\n")
        time.sleep(1)
        s = c.do("type", text="quit ", wait=0.5)
        return {"off: nothing shows until a cartridge is turned on": seen == [],
                "settings file: a cartridge turned on there works right away": any(n.startswith("Quit ") for n in names(s))}
    finally:
        c.close()


FAKE_CLAUDE = """#!/bin/sh
printf '%s\\n' "$@" > "$HOME/claude-args"
cat > "$HOME/claude-asked"
echo '{"type":"system","subtype":"init"}'
echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Two and two "}}}'
echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"make four."}}}'
"""


def claude_job(dylib, tmp):
    home = tmp / "claude"
    make_home(home, [["Documents/Notes.txt", 1], ["Documents/Why is budget big?.txt", 1], ["Documents/Why is budget small?.txt", 2]])
    tool, asked = home / ".local/bin/claude", home / "claude-asked"
    elsewhere = any(os.access(f"{d}/claude", os.X_OK) for d in ["/opt/homebrew/bin", "/usr/local/bin"])
    c = Claret(dylib, home, "hotkey\tnone\ncartridges\task\n", {"CFFIXED_USER_HOME": str(home)})
    res = {}

    def ask():
        c.fresh()
        return c.do("type", text="ask what is two and two")

    try:
        res["claude: it is not offered when it is not installed"] = elsewhere or "Ask Claude" not in names(ask())
        tool.parent.mkdir(parents=True)
        tool.write_text(FAKE_CLAUDE)
        tool.chmod(0o755)
        s = ask()
        res["claude: it is offered last"] = names(s)[-1] == "Ask Claude" and names(s)[0] != "Ask Claude"
        if names(s)[0] == "Search Google":
            c.key("return")
        c.fresh()
        s = c.do("type", text="is this private?", wait=0.5)
        res["claude: nothing is sent until it is picked"] = not asked.exists() and names(s)[-1] == "Ask Claude"
        c.fresh()
        s = c.do("type", text="why is budget?")
        google = [r["name"] for r in s["rows"]].index("Search Google")
        for _ in range(google):
            c.key("down")
        (home / "Documents/Why is budget small?.txt").unlink()
        s = c.do("walk", wait=2)
        res["claude: the highlight stays on its row when files change"] = google > 1 and s["rows"][s["selected"]]["name"] == "Search Google" and s["selected"] == google - 1
        s = ask()
        for _ in range(len(s["rows"]) - 1):
            c.key("down")
        c.key("return")
        s = c.do(wait=1.5)
        res["claude: the answer shows in Claret"] = any("Two and two make four." in t for t in s["text"])
        res["claude: it gets the question, and no tools"] = asked.exists() and asked.read_text().endswith("what is two and two") and "--tools\n\n" in (home / "claude-args").read_text()
        tool.write_text("#!/bin/sh\nexit 1\n")
        s = ask()
        for _ in range(len(s["rows"]) - 1):
            c.key("down")
        c.key("return")
        s = c.do(wait=1.5)
        res["claude: a command that fails says what to do"] = any("you are signed in" in t for t in s["text"])
        return res
    finally:
        c.close()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--held", action="store_true")
    ap.add_argument("--jobs", action="store_true")
    ap.add_argument("--ask", action="store_true")
    ap.add_argument("--shots", type=Path)
    a = ap.parse_args()
    want = "held" if a.held else "dev"
    cases = [(line.split("\t") + [""])[:3] for line in (HERE / "calculator.tsv").read_text().splitlines()]
    cases = [c for c in cases if c[0] == want]
    tmp = Path(tempfile.mkdtemp(prefix="claret-cart", dir="/private/tmp"))
    try:
        build_probe(tmp / "probe.dylib")
        if a.jobs:
            if a.shots:
                a.shots.mkdir(parents=True, exist_ok=True)
            stuck_app(tmp)
            make_home(tmp / "home", [["Documents/Notes.txt", 1]])
            c = Claret(tmp / "probe.dylib", tmp / "home", "hotkey\tnone\ncartridges\tcalculator,meeting,quit,ask\n")
            try:
                res = jobs(c, tmp, a.shots, a.ask)
            finally:
                c.close()
            res |= off_job(tmp / "probe.dylib", tmp)
            res |= claude_job(tmp / "probe.dylib", tmp)
            print(json.dumps(res, indent=1, ensure_ascii=False))
            return
        make_home(tmp / "home", [["Documents/2026-12-26 Notes.txt", 1], ["Documents/Report 12-26.txt", 2]])
        c = Claret(tmp / "probe.dylib", tmp / "home", "hotkey\tnone\ncartridges\tcalculator\n")
        try:
            got = calculator(c, cases)
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    good = sum(w == g for _, _, w, g, _ in got)
    ms = sorted(t for *_, t in got)
    res = {"split": want, "right": good, "of": len(got), "type_p95_ms": round(ms[math.ceil(0.95 * len(ms)) - 1], 1)}
    if not a.held:
        res["misses"] = [(q, w, g) for _, q, w, g, _ in got if w != g]
    print(json.dumps(res, indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main()
