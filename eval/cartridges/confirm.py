#!/usr/bin/env python3
import json, os, shutil, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).parent
ROOT = HERE.parents[1]
BLOOD = os.environ.get("BLOOD_BIN", str(Path.home() / ".blood/bin/blood"))
CONFIG = "hotkey\tnone\ncartridges\tzap\n"


def build(copy):
    shutil.copytree(ROOT / "blood", copy / "blood", ignore=shutil.ignore_patterns("*.dylib", "claret", "plugged.blood", "cartridges"))
    shutil.copytree(ROOT / "eval/goals", copy / "eval/goals", ignore=shutil.ignore_patterns("__pycache__"))
    shutil.copytree(HERE / "confirm", copy / "blood/cartridges/zap")
    (copy / "downloads").mkdir()
    shutil.copy(ROOT / "downloads/gets.h", copy / "downloads/gets.h")
    subprocess.run(["bash", str(ROOT / "plug.sh"), str(copy / "blood")], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([BLOOD, "build", "--release", "-o", str(copy / "blood/claret")], cwd=copy / "blood", check=True, stdout=subprocess.DEVNULL)
    sys.path.insert(0, str(copy / "eval/goals"))
    sys.dont_write_bytecode = True
    import claret_probe
    claret_probe.build_probe(copy / "probe.dylib")
    return claret_probe


def names(s):
    return [r["name"] for r in s["rows"]]


def asking(s):
    return "Do this?" in s["text"]


def jobs(c, home, cmd, shots):
    res = {}
    config = home / ".config/claret/config.tsv"

    def shot(name):
        if shots:
            c.do("shot", path=str((shots / f"{name}.png").resolve()))

    def did():
        path = home / "did"
        lines = path.read_text().splitlines() if path.exists() else []
        path.unlink(missing_ok=True)
        return lines

    def ask(text):
        did()
        c.fresh()
        return c.do("type", text=text)

    def question(text="this"):
        ask(f"zap {text}")
        s = c.key("return")
        time.sleep(0.6)
        return s

    def reopened():
        c.do("click_away")
        return c.do("open", wait=0.4)["query"]

    s = question()
    shot("question")
    res["whole: the text being confirmed is shown, not a row's name"] = s["whole"] == "this" and s["whole_fits"]
    res["ask: one Return only asks"] = asking(s) and names(s) == ["Do this", "Do this there"] and did() == []
    c.key("return")
    time.sleep(0.4)
    res["ask: a second Return does it, once"] = did() == ["did early this"]
    question()
    s = c.key("return", cmd)
    time.sleep(0.4)
    res["other: Command Return does the other thing, and closes Claret"] = did() == ["other early this"] and not s["visible"]

    for name, second in {"Return": ("key", {"code": 36, "mods": 0, "ch": "\r"}), "Command Return": ("key", {"code": 36, "mods": cmd, "ch": "\r"}),
                         "Command 1": ("key", {"code": 18, "mods": cmd, "ch": "1"}), "a click": ("click", {"row": 0, "count": 1})}.items():
        ask("zap this")
        c.key_now("return")
        time.sleep(0.05)
        c._send(*second)
        time.sleep(0.6)
        res[f"hold: {name} right after the first Return does nothing"] = asking(c.do()) and did() == []
    ask("zap this")
    c._send("burst", {"n": 3})
    time.sleep(0.6)
    res["hold: three Returns at the same moment only ask"] = asking(c.do()) and did() == []
    for then in ("this", "twice this"):
        question(f"twice {then}")
        c._send("burst", {"n": 3})
        time.sleep(0.6)
        s = c.do()
        res[f"hold: a question that opens another one holds again: {then}"] = asking(s) and s["whole"] == then and did() == []
    c.do("repeat", on=True)
    c.key("return")
    c.key("return", cmd)
    s = c.do("key", code=18, mods=cmd, ch="1")
    c.do("repeat", on=False)
    res["hold: a key held down never answers"] = asking(s) and did() == []

    question()
    for count in (1, 2, 1):
        c.do("click", row=0, count=count)
        time.sleep(0.3)
    s = c.do("key", code=18, mods=cmd, ch="1")
    res["clicks: neither a click nor Command 1 answers"] = asking(s) and did() == []
    s = c.do("key", code=31, mods=cmd | 1 << 17, ch="o")
    time.sleep(0.4)
    res["clicks: nor does Command Shift O"] = asking(s) and did() == []
    c.key("return")
    time.sleep(0.4)
    res["clicks: Return still does"] = did() == ["did early this"]

    question()
    s = c.do("type", text="zap that")
    res["typing: it closes the question"] = not asking(s) and s["query"] == "zap that" and names(s)[:1] == ["Ask that"]
    c.key("return")
    time.sleep(0.6)
    c.key("return")
    time.sleep(0.4)
    res["typing: Return is then about what was typed"] = did() == ["did early that"]
    question()
    s = c.key("esc")
    res["Esc goes back to what was typed"] = not asking(s) and s["query"] == "zap this" and did() == []

    long = "a long line that has to be read to its very end " * 8 + "END"
    s = question(long)
    shot("whole")
    res["whole: a long question is shown to its end"] = s["whole"] == long.strip() and s["whole_fits"] and s["on_screen"]
    c.key("esc")
    res["whole: it is gone from other lists"] = c.do("type", text="zap this")["whole"] == ""

    for name, mods, want in (("Return", 0, "did"), ("Command Return", cmd, "other")):
        c.do("news", name="zap", text="early")
        question()
        c.do("news", name="zap", text="late")
        time.sleep(0.4)
        c.key("return", mods)
        time.sleep(0.4)
        res[f"news: {name} does what was shown, not what came later"] = did() == [f"{want} early this"]
    c.do("news", name="zap", text="early")

    ask("zappage this")
    c.key("return")
    res["back: what opened a page is brought back"] = reopened() == "zappage this"
    question()
    c.key("return")
    time.sleep(0.4)
    res["back: what was confirmed is not"] = reopened() == ""
    question()
    c.key("return")
    c.key("esc")
    res["back: nor after Esc"] = reopened() == ""

    ask("zappage this")
    s = c.key("return", cmd)
    time.sleep(0.4)
    s = c.do()
    res["other: a second page opens, and Claret stays"] = s["visible"] and any("Finished: second this" in t for t in s["text"]) and did() == ["second this"]

    question()
    config.write_text("hotkey\tnone\n")
    c.key("return")
    time.sleep(1)
    res["off: a question still open does nothing once it is off"] = did() == []
    return res


def filled(c, home, shots):
    res = {}
    for what in ("most", "over", "lines"):
        c.fresh()
        c.do("type", text=f"zapfill {what}")
        s = c.key("return")
        if shots:
            c.do("shot", path=str((shots / f"fill-{what}.png").resolve()))
        if what == "most":
            res["limit: the longest text is shown to its end"] = s["whole"] == "🩸" * 600 and s["whole_fits"]
            res["limit: and the panel is fully on the screen"] = s["on_screen"]
            res["limit: a long text leaves room for four rows"] = names(s) == [f"Way {i}" for i in range(4)]
        else:
            time.sleep(0.6)
            c.key("return")
            time.sleep(0.4)
            want = "too long" if what == "over" else "line breaks"
            res[f"limit: {want}: it says so, asks nothing and runs nothing"] = s["whole"] == "" and any(want in t for t in s["text"]) and not (home / "did").exists()
    return res


def main():
    shots = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    if shots:
        shots.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="claret-confirm", dir="/private/tmp"))
    try:
        probe = build(tmp / "copy")
        home = tmp / "home"
        probe.make_home(home, [["Documents/Notes.txt", 1]])
        c = probe.Claret(tmp / "copy/probe.dylib", home, CONFIG)
        try:
            res = jobs(c, home, probe.CMD, shots)
        finally:
            c.close()
        (home / "did").unlink(missing_ok=True)
        c = probe.Claret(tmp / "copy/probe.dylib", home, CONFIG + "width\t480\n")
        try:
            res |= filled(c, home, shots)
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v is not True for v in res.values()))


if __name__ == "__main__":
    main()
