#!/usr/bin/env python3
import argparse, json, shutil, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent / "goals"))
from claret_probe import Claret, build_probe, make_home

SAFARI = "/Applications/Safari.app"
NOTES = "/System/Applications/Notes.app"
PHOTOS = "/System/Applications/Photos.app"
MUSIC = "/System/Applications/Music.app"
TERMINAL = "/System/Applications/Utilities/Terminal.app"
LONG = "/System/Applications/Utilities/Migration Assistant.app"


def app(pid, path, frozen=0, core=0, disk=0, memory="100 MB", big=0, stayed=0, background=0):
    return f"{900000 + pid}\t{stayed}\t{background}\t\t{path}\t{Path(path).stem}\t{frozen}\t{core}\t{disk}\t{big}\t{memory} of memory"


def news(*apps, busy=20, load=50, ago=0):
    return "\n".join([f"{int(time.time()) - ago}\t10\t{busy}\t{load}", *apps])


CALM = [app(1, SAFARI, memory="3.28 GB"), app(2, PHOTOS, memory="1.84 GB"), app(3, NOTES, memory="1.13 GB"), app(4, MUSIC, memory="420 MB")]
SCENES = {
    "frozen": lambda: news(app(1, SAFARI, memory="3.28 GB"), app(2, PHOTOS, frozen=1), app(3, NOTES, memory="1.13 GB"), app(4, MUSIC, memory="420 MB")),
    "heavy": lambda: news(app(1, SAFARI, core=520, memory="3.28 GB"), app(2, PHOTOS, core=110, memory="1.84 GB"), app(3, NOTES, memory="1.13 GB"), app(4, MUSIC, memory="420 MB"), busy=70),
    "calm": lambda: news(*CALM),
    "short-of-memory": lambda: news(app(1, SAFARI, memory="6.4 GB", big=1), *CALM[1:]),
    "not-one-app": lambda: news(app(1, SAFARI, core=60, memory="3.28 GB"), app(5, TERMINAL, core=140, memory="900 MB"), *CALM[2:], busy=96, load=2100),
    "long-name": lambda: news(app(6, LONG, frozen=1), *CALM),
}


def names(s):
    return [r["name"] for r in s["rows"] if r["kind"] == 4]


def chosen(s):
    return s["rows"][s["selected"]]["name"] if 0 <= s["selected"] < len(s["rows"]) else ""


def jobs(c, shots):
    res = {}

    def put(text, op="news"):
        return c.do(op, name="quit", text=text, wait=0.6)

    def open_quietly():
        c.do("open", wait=0.5)
        c.do("start", name="quit", requests=["off"])

    def then_return(op, text, wait):
        c._send(op, {"name": "quit", "text": text})
        time.sleep(wait)
        return c._send("state", {})

    c.fresh()
    s = c.do("type", text="quit", wait=0)
    res["quit: says it is looking, and lists nothing to quit yet"] = names(s) == ["Looking for what to quit…"]
    s = c.do(wait=1.2)
    res["quit: a real look arrives by itself, with the top row chosen"] = "Looking for what to quit…" not in names(s) and s["selected"] == 0 and len(names(s)) > 0
    c.do("start", name="quit", requests=["off"])
    for name, scene in SCENES.items():
        s = put(scene(), "answer")
        if shots:
            c.do("shot", path=str((shots / f"{name}.png").resolve()))
        res[f"seen: {name}"] = [f"{r['name']}: {a['label']}" for r, a in zip(s["rows"], s["ax"])][:4]

    put(news(*CALM), "answer")
    s = c.key("down")
    first = chosen(s)
    s = put(news(app(9, TERMINAL, frozen=1), *CALM))
    res["late news: a frozen app takes the top, and the chosen app stays chosen"] = first == "Quit Safari" == chosen(s) and names(s)[0] == "Quit Terminal"
    s = put(news(*CALM[1:]))
    res["late news: when the chosen app closes, nothing else is chosen"] = chosen(s) == ""
    s = c.key("return")
    res["late news: Return then quits nothing"] = not [d for d in s["did"] if d.startswith("cartridge:quit")] and s["visible"]
    put(news(*CALM), "answer")
    c.key("down")
    s = then_return("news_then_return", news(app(9, TERMINAL, frozen=1), *CALM), 0.6)
    did = [d for d in s["did"] if d.startswith("cartridge:quit")]
    res["late news: Return at the same moment quits the app that was chosen"] = did == [f"cartridge:quit 900001 {SAFARI}"] or f"FAILED: {s['did']} {names(s)} {s['selected']}"

    open_quietly()
    c.do("type", text="", wait=0.2)
    put(news(*CALM, ago=60))
    s = c.do("type", text="quit", wait=0)
    waiting = names(s)
    s = then_return("answer_then_return", news(*CALM[1:], app(9, TERMINAL, frozen=1)), 0.4)
    did = [d for d in s["did"] if not d.startswith(("cartridge:look", "cartridge:away"))]
    ok = waiting == ["Looking for what to quit…"] and not did and s["visible"] and names(s) and names(s) != waiting
    res["the list arrives: Return at the same moment quits nothing"] = bool(ok) or f"FAILED: {waiting} {s['did']} {names(s)} {s['selected']}"
    c.do(wait=1.2)
    put(news(*CALM[1:], app(9, TERMINAL, frozen=1)), "answer")
    did = [d for d in c.key("return")["did"] if d.startswith("cartridge:quit")]
    res["the list arrives: Return works again once it can be read"] = did == [f"cartridge:quit 900009 {TERMINAL}"] or f"FAILED: {did}"

    for text, what in ((">notes", "a file search"), ("~/Documents/", "a folder")):
        open_quietly()
        put(news(*CALM, ago=60))
        c.do("type", text="quit", wait=0)
        s = c.do("type", text=text, wait=0.1)
        s = c.key("down")
        before = (s["selected"], chosen(s))
        s = c.do(wait=1.8)
        ok = before[0] == 1 and (s["selected"], chosen(s)) == before
        res[f"a look that ends in {what} leaves the chosen row alone"] = ok or f"FAILED: {before} {s['selected']} {chosen(s)}"

    c.do("open", wait=0.5)
    times = {"quit": [], "other": []}
    for _ in range(15):
        for kind, words in (("quit", ("quit", "quit s")), ("other", ("not", "note"))):
            for w in words:
                times[kind].append(c.do("type", text=w, wait=0.05)["type_ms"])
    res["typing: median ms to show"] = {k: round(sorted(v)[len(v) // 2], 1) for k, v in times.items()}
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--shots", type=Path)
    a = ap.parse_args()
    if a.shots:
        a.shots.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="claret-quit", dir="/private/tmp"))
    try:
        build_probe(tmp / "probe.dylib")
        make_home(tmp / "home", [["Documents/Notes.txt", 1], ["Documents/Notes two.txt", 2], ["Documents/Notes three.txt", 3]])
        c = Claret(tmp / "probe.dylib", tmp / "home", "hotkey\tnone\ncartridges\tquit\n")
        try:
            res = jobs(c, a.shots)
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v is False or str(v).startswith("FAILED") for v in res.values()))


if __name__ == "__main__":
    main()
