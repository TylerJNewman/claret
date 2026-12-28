#!/usr/bin/env python3
import json, shutil, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent / "goals"))
from claret_probe import Claret, build_probe, make_home


def names(s):
    return [r["name"] for r in s["rows"]]


def reach(c, name, key="down"):
    s = c.do(wait=0.5)
    for _ in range(30):
        if s["rows"] and s["rows"][s["selected"]]["name"] == name:
            return s
        s = c.key(key)
    return s


def jobs(c, shots):
    res = {}

    def shot(name):
        if shots:
            c.do("shot", path=str((shots / f"{name}.png").resolve()))

    allowed = Path(c.home) / ".local/state/claret/allowed_cartridges.plist"
    c.fresh()
    c.do("type", text="cartridges")
    c.key("return")
    s = reach(c, "Count Words")
    shot("list")
    res["the folder is in the list, off"] = "Count Words" in names(s) and not allowed.exists()
    s = c.key("return")
    shot("warning")
    res["Return warns, with staying off selected"] = names(s) == ["Keep Count Words Off", "Turn On Count Words"] and s["selected"] == 0
    s = c.key("return")
    res["Return again keeps it off"] = "Keep Count Words Off" not in names(s) and not allowed.exists()
    reach(c, "Count Words")
    c.key("return")
    c.key("down")
    s = c.key("return")
    res["choosing the second row turns it on"] = "Keep Count Words Off" not in names(s) and "<key>count</key>" in allowed.read_text()
    c.fresh()
    s = c.do("type", text="count one two three", wait=1)
    shot("rows")
    res["it answers in the list"] = names(s)[:1] == ["3 words"]
    s = c.key("return")
    res["Return copies its answer"] = s["did"] == ["copy_text:3 words"] and not s["visible"]
    c.fresh()
    s = c.do("type", text="notes", wait=0.5)
    res["other words are left alone"] = "Notes.txt" in names(s)
    helper = Path(c.home) / ".config/claret/cartridges/count/helper.py"
    helper.write_text("x = 1\n")
    c.fresh()
    time.sleep(1.5)
    s = c.do("type", text="count one two", wait=1)
    res["a changed folder stops it"] = "2 words" not in names(s)
    c.fresh()
    c.do("type", text="cartridges")
    c.key("return")
    reach(c, "Count Words")
    s = c.key("return")
    res["and it warns again"] = names(s)[:1] == ["Keep Count Words Off"]
    c.key("esc")
    c.do("type", text="cartridges")
    c.key("return")
    s = c.do(wait=0.5)
    res["Esc leaves the warning for good"] = names(s)[:1] != ["Keep Count Words Off"]
    return res


def main():
    shots = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    if shots:
        shots.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="claret-drops", dir="/private/tmp"))
    try:
        build_probe(tmp / "probe.dylib")
        make_home(tmp / "home", [["Documents/Notes.txt", 1]])
        shutil.copytree(HERE.parents[1] / "docs/example-drop-in/count", tmp / "home/.config/claret/cartridges/count")
        c = Claret(tmp / "probe.dylib", tmp / "home", "hotkey\tnone\n")
        try:
            res = jobs(c, shots)
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v is not True for v in res.values()))


if __name__ == "__main__":
    main()
