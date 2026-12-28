#!/usr/bin/env python3
import json, shutil, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent / "goals"))
from claret_probe import Claret, build_probe, make_home


def names(s):
    return [r["name"] for r in s["rows"] if r["kind"] == 4]


def jobs(c, shots):
    res = {}

    def shot(name):
        if shots:
            c.do("shot", path=str((shots / f"{name}.png").resolve()))

    c.fresh()
    s = c.do("type", text="emoji rocket", wait=1)
    shot("emoji")
    res["emoji: a word finds it"] = names(s)[:1] == ["Rocket"]
    again = [c.do("type", text=t)["type_ms"] for t in ("emoji r", "notes", "emoji ro", "note", "emoji roc", "not")]
    res["emoji: ms to show after typing, first then later"] = [round(ms, 1) for ms in [s["type_ms"], *again[::2]]]
    res["other words: ms to show after typing"] = [round(ms, 1) for ms in again[1::2]]
    c.do("type", text="emoji rocket")
    s = c.key("return")
    res["emoji: Return puts it on the clipboard and closes Claret"] = s["pasteboard"] == "🚀" and not s["visible"]
    time.sleep(1)
    c.do("open", wait=0.5)
    s = c.do("type", text="clip")
    res["clip: what was just copied is listed"] = names(s) == ["🚀"]
    c.do("type", text="emoji fire")
    c.key("return")
    time.sleep(1)
    c.do("open", wait=0.5)
    s = c.do("type", text="clip")
    shot("clip")
    res["clip: the newest is first"] = names(s) == ["🔥", "🚀"]
    c.key("down")
    s = c.key("return")
    res["clip: Return brings back the older one"] = s["pasteboard"] == "🚀"
    time.sleep(1)
    c.do("open", wait=0.5)
    c.do("type", text="clip clear")
    c.key("return")
    c.do("open", wait=0.5)
    s = c.do("type", text="clip")
    res["clip: clear forgets everything"] = names(s) == ["Nothing copied yet"]
    c.fresh()
    c.do("type", text="cartridges")
    c.key("return")
    ids = sorted(p.name for p in (HERE.parents[1] / "blood/cartridges").iterdir() if p.is_dir())
    for _ in ids[1:]:
        s = c.key("down")
    shot("cartridges")
    c.key("return")
    on = [x for x in (Path(c.home) / ".config/claret/config.tsv").read_text().splitlines() if x.startswith("cartridges\t")]
    res["list: the last cartridge can be reached and switched"] = ids[-1] in on[0].split("\t")[1].split(",")
    return res


def main():
    shots = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    if shots:
        shots.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="claret-finds", dir="/private/tmp"))
    try:
        build_probe(tmp / "probe.dylib")
        make_home(tmp / "home", [["Documents/Notes.txt", 1]])
        c = Claret(tmp / "probe.dylib", tmp / "home", "hotkey\tnone\ncartridges\tclips,emoji\n")
        try:
            res = jobs(c, shots)
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v is not True for k, v in res.items() if ": ms " not in k))


if __name__ == "__main__":
    main()
