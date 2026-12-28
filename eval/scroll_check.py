#!/usr/bin/env python3
import json, shutil, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "goals"))
from claret_probe import OPTION, Claret, build_probe, make_home

FILES = [f"Harbor Note {i:02}.txt" for i in range(1, 31)]


def picked(s):
    return s["rows"][s["selected"]]["name"] if s["rows"] else ""


def names(s):
    return [r["name"] for r in s["rows"]]


def walk(c, query, res):
    c.fresh()
    s = c.do("type", text=query, wait=0.5)
    top = names(s)
    seen = [picked(s)]
    for _ in range(29):
        s = c.key("down")
        seen.append(picked(s))
        if len(s["rows"]) != 8:
            break
    res[f"{query}: Down reaches every result once, eight at a time"] = sorted(seen) == FILES and seen[:8] == top
    end = names(s)
    s = c.key("down")
    res[f"{query}: Down on the last result goes back to the first"] = names(s) == top and s["selected"] == 0
    s = c.key("up")
    res[f"{query}: Up on the first result goes to the last"] = names(s) == end and s["selected"] == 7
    c.do("type", text="harbor")
    s = c.do("type", text=query)
    res[f"{query}: typing goes back to the top"] = names(s) == top
    pages = [names(s)]
    for _ in range(3):
        s = c.key("down", OPTION)
        pages.append(names(s))
    res[f"{query}: Option-Down jumps a page"] = [n for p in pages[:3] for n in p] == seen[:24] and pages[3] == end and s["selected"] == 0
    s = c.key("down", OPTION)
    res[f"{query}: Option-Down stops at the last result"] = names(s) == end and s["selected"] == 7
    for _ in range(4):
        s = c.key("up", OPTION)
    res[f"{query}: Option-Up goes back and stops at the first"] = names(s) == top and s["selected"] == 0
    if not all(res.values()):
        print(top, seen, pages, end, sep="\n")
    return seen


def jobs(c):
    res = {}
    walk(c, "> harbor note", res)
    seen = walk(c, "harbor note", res)
    for _ in range(11):
        s = c.key("down")
    res["Return opens the result that was scrolled to"] = picked(s) == seen[11]
    s = c.key("return")
    res["Return opens the result that was scrolled to"] &= any(x.startswith("open") and x.endswith("/" + seen[11]) for x in s["did"])
    c.fresh()
    s = c.do("type", text="cedar plan")
    first = names(s)
    s = c.key("down", OPTION)
    res["a short list: Option-Down picks the last row"] = names(s) == first and s["selected"] == len(first) - 1
    c.fresh()
    s = c.do("type", text="quartz memo")
    first = names(s)
    for _ in range(8):
        s = c.key("down")
    res["exactly eight results: Down on the last goes back to the first"] = len(first) == 8 and names(s) == first and s["selected"] == 0
    c.fresh()
    typed = sorted(c.do("type", text="harbor note"[:n], wait=0.03)["type_ms"] for _ in range(5) for n in range(1, 12))
    res["ms to show after typing, middle and slowest 5%"] = [round(typed[len(typed) // 2], 1), round(typed[int(len(typed) * 0.95)], 1)]
    return res


def main():
    tmp = Path(tempfile.mkdtemp(prefix="claret-scroll", dir="/private/tmp"))
    try:
        build_probe(tmp / "probe.dylib")
        make_home(tmp / "home", [[f"Documents/{f}", 1] for f in FILES] + [[f"Documents/Quartz Memo {i}.txt", 1] for i in range(8)] + [["Documents/Cedar Plan.txt", 1], ["Documents/Cedar Plan Two.txt", 1]])
        c = Claret(tmp / "probe.dylib", tmp / "home", "hotkey\tnone\n")
        try:
            res = jobs(c)
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1))
    sys.exit(any(v is not True for k, v in res.items() if not k.startswith("ms ")))


if __name__ == "__main__":
    main()
