#!/usr/bin/env python3
import json, os, shutil, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path[:0] = [str(HERE), str(ROOT / "eval/goals"), str(ROOT / "eval/cartridges")]
import made_up
from claret_probe import CMD, Claret, build_probe, make_home
from drop_ins import names, reach


def jobs(c, home, shots):
    res = {}

    def shot(name):
        if shots:
            c.do("shot", path=str((shots / f"{name}.png").resolve()))

    def typed(query, first):
        c.fresh()
        s = c.do("type", text=query)
        end = time.time() + 8
        while names(s)[:1] != [first] and time.time() < end:
            s = c.do(wait=0.1)
        return s

    def opened():
        path = home / "opened"
        end = time.time() + 3
        while not path.exists() and time.time() < end:
            time.sleep(0.05)
        got = path.read_text() if path.exists() else ""
        path.unlink(missing_ok=True)
        return got

    c.fresh()
    c.do("type", text="cartridges")
    c.key("return")
    reach(c, "Browser")
    s = c.key("return")
    res["Claret warns before it is turned on"] = names(s) == ["Keep Browser Off", "Turn On Browser"]
    c.key("down")
    c.key("return")

    s = typed("chrome garden", "Garden shop")
    shot("before")
    res["bookmarks and history come first, with a row that offers tabs"] = names(s)[:5] == ["Garden shop", "Garden seeds", "Garden planner", "Work garden", "Search Chrome’s Open Tabs Too"] and s["selected"] == 0
    reach(c, "Search Chrome’s Open Tabs Too")
    c.key("return")
    end = time.time() + 3
    while not (home / "allowed").exists() and time.time() < end:
        time.sleep(0.05)
    s = typed("chrome gard", "Garden shop")
    shot("tabs")
    res["then open tabs are in the list"] = "My garden" in names(s)
    s = typed("tabs train", "Train times")
    c.key("return")
    res["Return switches to the tab"] = opened() == "Chrome switch 9 1 12"
    s = typed("tabs train", "Train times")
    s = c.key("return", CMD)
    res["Command Return copies its address"] = s["did"] == ["copy_text:https://trains.example/"]
    typed("tabs lost", "Lost tab")
    c.key("return")
    s = c.do(wait=1)
    shot("gone")
    res["Claret says when a tab is gone"] = any("not open any more" in t for t in s["text"])
    c.fresh()
    s = c.do("type", text="chrome", wait=1)
    res["the word alone shows only Claret's own results"] = not any(n in names(s) for n in ("My garden", "Garden shop"))
    s = c.do("type", text="notes", wait=0.5)
    res["other words are left alone"] = "Notes.txt" in names(s)
    return res


def main():
    shots = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    if shots:
        shots.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="claret-web", dir="/private/tmp"))
    try:
        build_probe(tmp / "probe.dylib")
        home = tmp / "home"
        make_home(home, [["Documents/Notes.txt", 1]])
        made_up.fill(home)
        subprocess.run(["bash", str(HERE.parent / "build.sh"), str(home / ".config/claret/cartridges/browser")], check=True, stdout=sys.stderr,
                       env={**os.environ, "BROWSER_TABS_SOURCE": str(HERE / "stand_in_tabs.m")})
        c = Claret(tmp / "probe.dylib", home, "hotkey\tnone\n")
        try:
            res = jobs(c, home, shots)
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v is not True for v in res.values()))


if __name__ == "__main__":
    main()
