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
        res["ask: installed tools are offered"] = names(s)[0].startswith("Ask ") and names(s)[-1] == "Search Google"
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
    res["list: every cartridge can be turned on or off"] = len(names(s)) == 5
    config = tmp / "home/.config/claret/config.tsv"
    s = c.key("return")
    off = config.read_text()
    c.key("return")
    res["list: Return turns one off and on again, and it is saved"] = "cartridges\tmeeting,quit,ask\n" in off and "cartridges\tmeeting,quit,ask,calculator\n" in config.read_text()
    for name in ["down", "down", "down", "return"]:
        s = c.key(name)
    quit_off = "cartridges\tmeeting,ask,calculator\n" in config.read_text()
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
