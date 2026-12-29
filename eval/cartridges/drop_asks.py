#!/usr/bin/env python3
import json, shutil, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent / "goals"))
sys.path.insert(0, str(HERE))
from claret_probe import CMD, Claret, build_probe, make_home
from drop_ins import names, reach


def asking(s):
    return "Do this?" in s["text"]


def jobs(c, home, shots):
    res = {}

    def shot(name):
        if shots:
            c.do("shot", path=str((shots / f"{name}.png").resolve()))

    def did():
        path = home / "did"
        lines = path.read_text().splitlines() if path.exists() else []
        path.unlink(missing_ok=True)
        return lines

    def rows(text):
        did()
        c.fresh()
        s = c.do("type", text=f"zip {text}")
        for _ in range(30):
            if f"Ask {text}" in names(s):
                break
            s = c.do(wait=0.1)
        return s

    def question(text):
        rows(text)
        s = c.key("return")
        time.sleep(0.6)
        return s

    def settled(done, secs=4):
        s = c.do()
        end = time.time() + secs
        while not done(s) and time.time() < end:
            s = c.do(wait=0.1)
        return s

    c.fresh()
    c.do("type", text="cartridges")
    c.key("return")
    reach(c, "Zip")
    c.key("return")
    c.key("down")
    c.key("return")
    time.sleep(1)

    s = rows("this")
    shot("rows")
    res["rows: a question that is too long or broken is left out"] = names(s)[:3] == ["Ask this", "Both this", "Watch this"] and not {"Too long", "Broken"} & set(names(s))
    s = question("this")
    shot("question")
    res["ask: one Return only asks, with the whole text"] = asking(s) and s["whole"] == "this" and s["whole_fits"] and names(s) == ["Do this", "See it"] and did() == []
    c.key("return")
    time.sleep(0.5)
    res["ask: a second Return does it, once"] = did() == ["early this"]
    question("this")
    c.key("return", CMD)
    time.sleep(0.5)
    res["ask: Command Return does the row's second action"] = did() == ["other early this"]
    rows("this")
    c._send("burst", {"n": 3})
    time.sleep(0.6)
    res["ask: three Returns at the same moment only ask"] = asking(c.do()) and did() == []
    s = c.key("esc")
    res["ask: Esc goes back and does nothing"] = not asking(s) and s["query"] == "zip this" and did() == []
    s = question("most")
    shot("most")
    res["ask: the longest text is shown to its end, on the screen"] = s["whole"] == "🩸" * 600 and s["whole_fits"] and s["on_screen"]

    question("news")
    time.sleep(3.3)
    c.key("return")
    time.sleep(0.5)
    res["news: what arrives while a question is open does not change it"] = did() == ["early news"]

    rows("this")
    c.key("down")
    c.key("return", CMD)
    time.sleep(0.5)
    res["other: Command Return on a plain row does the second action"] = did() == ["second this"]

    rows("fail")
    c.key("down")
    c.key("return")
    s = settled(lambda s: any("The zip is stuck" in t for t in s["text"]))
    shot("failed")
    res["failed: Claret opens and says what failed"] = s["visible"] and any("Zip: The zip is stuck" in t for t in s["text"])
    rows("slow")
    c.key("down")
    c.key("return")
    time.sleep(0.3)
    c.fresh()
    c.do("type", text="notes")
    s = settled(lambda s: "Zip: It took a while" in s["text"], 8)
    shot("failed-open")
    res["failed: while Claret is open, a small message leaves it alone"] = "Zip: It took a while" in s["text"] and s["query"] == "notes" and "Notes.txt" in names(s)
    s = c.do("type", text="notes.txt")
    res["failed: and typing goes on"] = s["query"] == "notes.txt"
    time.sleep(3)
    rows("late")
    c.key("down")
    c.key("return")
    s = settled(lambda s: "Zip: It gave up" in s["text"], 9)
    res["failed: a late one does not open Claret"] = "Zip: It gave up" in s["text"] and not s["visible"]
    time.sleep(3)
    rows("slow")
    c.key("down")
    c.key("return")
    rows("this")
    c.key("down")
    c.key("return")
    s = c.do(wait=3.5)
    res["failed: it is dropped once the person started something else"] = did() == ["first this"] and not any("It took a while" in t for t in s["text"])

    def let_go():
        (home / "finish").touch()
        time.sleep(0.5)
        (home / "finish").unlink()

    def open_page(text):
        question(text)
        c.key("down")
        c.key("return")
        return settled(lambda s: "half" in s["text"])

    s = open_page("work")
    shot("busy")
    began = "half" in s["text"]
    s = c.key("return")
    res["busy: Return waits while the work runs"] = began and s["visible"] and "half" in s["text"] and not s["did"]
    (home / "finish").touch()
    settled(lambda s: "whole" in s["text"])
    s = c.key("return")
    (home / "finish").unlink()
    res["busy: Return copies once it is done"] = not s["visible"] and s["did"] == ["copy_text:whole"]
    open_page("work")
    s = c.key("esc")
    res["busy: Esc closes it at once"] = "half" not in s["text"]
    let_go()
    open_page("die")
    s = settled(lambda s: any("cartridge stopped" in t for t in s["text"]))
    shown = any("cartridge stopped" in t for t in s["text"])
    s = c.key("return")
    res["busy: a program that stops ends it"] = shown and not s["visible"]
    c.fresh()
    time.sleep(1.5)

    def watch(text):
        rows(text)
        c.key("down")
        c.key("down")
        c.key("return")
        return settled(lambda s: any(t in s["text"] for t in ("half", f"seen {text}")))

    s = watch("this")
    shot("page")
    res["pop out: the line under the page says what Command Return does"] = "⌘Return for Zap  ·  ↑↓ to scroll  ·  Return to copy  ·  Esc to go back" in s["text"]
    s = c.key("return", CMD)
    time.sleep(0.5)
    res["pop out: Command Return on a page does the row's second action"] = did() == ["away this"] and not s["visible"]
    s = watch("work")
    shot("page-busy")
    said = "⌘Return for Zap  ·  ↑↓ to scroll  ·  Esc or click away to stop" in s["text"]
    s = c.key("return", CMD)
    time.sleep(0.5)
    res["pop out: also while the work runs"] = said and did() == ["away work"] and not s["visible"]
    let_go()
    s = open_page("work")
    said = not any("⌘Return" in t for t in s["text"])
    s = c.key("return", CMD)
    time.sleep(0.5)
    res["pop out: but not while work that was asked about runs"] = said and did() == [] and s["visible"] and "half" in s["text"]
    font = s["page_font"]
    (home / "finish").touch()
    s = settled(lambda s: "whole" in s["text"])
    (home / "finish").unlink()
    shot("page-asked")
    res["page: only a page that says so has the fixed-width font"] = "Mono" not in font and "Mono" in s["page_font"]
    said = "⌘Return to choose again  ·  ↑↓ to scroll  ·  Return to copy  ·  Esc to go back" in s["text"]
    c.key_now("return", CMD)
    s = c.key("return", CMD)
    res["pop out: after a question, Command Return asks the same thing again, and two at once do no more"] = said and asking(s) and s["whole"] == "work" and names(s) == ["Do work", "See it"] and did() == []
    c.do("repeat", on=True)
    time.sleep(0.6)
    c.key("return", CMD)
    c.do("repeat", on=False)
    time.sleep(0.3)
    res["pop out: and neither does a held key"] = asking(c.do()) and did() == []
    c.key("down")
    c.key("return", CMD)
    time.sleep(0.5)
    res["pop out: the second answer does it"] = did() == ["window early work"]

    question("stuck")
    time.sleep(0.5)
    s = c.do()
    res["stuck: the question is there while the program is stuck"] = asking(s) and names(s) == ["Do stuck", "See it"] and did() == []
    c.key("return")
    time.sleep(0.5)
    res["stuck: and nothing ran on its own"] = did() == []
    return res


def main():
    shots = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    if shots:
        shots.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="claret-asks", dir="/private/tmp"))
    try:
        build_probe(tmp / "probe.dylib")
        home = tmp / "home"
        make_home(home, [["Documents/Notes.txt", 1]])
        shutil.copytree(HERE / "ask_first", home / ".config/claret/cartridges/zip")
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
