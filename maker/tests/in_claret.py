#!/usr/bin/env python3
import json, os, shutil, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE.parent), str(ROOT / "eval/goals"), str(ROOT / "eval/cartridges")]
from check import Program, does
from claret_probe import Claret, build_probe, make_home
from drop_ins import names, reach


def answers(folder, words):
    program = Program(folder)
    try:
        return [r["name"] for r in program.typed(words, int(time.time()), wait=20)]
    finally:
        program.close()


def jobs(c, folder, plan, shots):
    res = {}

    def shot(name):
        if shots:
            c.do("shot", path=str((shots / f"{folder.name}-{name}.png").resolve()))

    c.fresh()
    c.do("type", text="cartridges")
    c.key("return")
    s = reach(c, plan["name"])
    shot("list")
    res["it is in the list"] = plan["name"] in names(s)
    s = c.key("return")
    shot("warning")
    res["Claret still warns first"] = names(s)[:1] == [f"Keep {plan['name']} Off"]
    c.key("down")
    c.key("return")
    for i, example in enumerate(plan["examples"]):
        c.fresh()
        before = answers(folder, example["type"])
        s = c.do("type", text=example["type"], wait=1.5)
        after = answers(folder, example["type"])
        shot(f"example-{i + 1}")
        res[f"typed {example['type']!r}"] = bool(before) and names(s)[0] in (before[0], after[0])
    if does_copy(folder, plan["examples"][0]["type"]):
        c.fresh()
        c.do("type", text=plan["examples"][0]["type"], wait=1.5)
        s = c.key("return")
        res["Return copies"] = bool(s["did"]) and s["did"][0].startswith("copy_text:") and not s["visible"]
    c.fresh()
    s = c.do("type", text="notes", wait=0.5)
    res["other words are left alone"] = "Notes.txt" in names(s)
    return res


def does_copy(folder, words):
    program = Program(folder)
    try:
        return does(program.typed(words, int(time.time()), wait=20)[0]) == "copy"
    finally:
        program.close()


def main():
    folder = Path(sys.argv[1]).resolve()
    shots = Path(sys.argv[2]) if len(sys.argv) > 2 else None
    if shots:
        shots.mkdir(parents=True, exist_ok=True)
    plan = json.loads((folder / "plan.json").read_text())
    tmp = Path(tempfile.mkdtemp(prefix="claret-made", dir="/private/tmp"))
    try:
        build_probe(tmp / "probe.dylib")
        make_home(tmp / "home", [["Documents/Notes.txt", 1]])
        shutil.copytree(folder, tmp / "home/.config/claret/cartridges" / folder.name)
        c = Claret(tmp / "probe.dylib", tmp / "home", "hotkey\tnone\n")
        try:
            res = jobs(c, folder, plan, shots)
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    sys.exit(any(v is not True for v in res.values()))


if __name__ == "__main__":
    main()
