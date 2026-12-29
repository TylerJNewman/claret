#!/usr/bin/env python3
import json, sys, tempfile, time
from pathlib import Path

import run
from run import Slow, claret_probe

q = run.TESTS["fixed"]
WAITING = ["Looking for what to quit…"]
LATE = lambda: q.news(q.app(9, q.TERMINAL, frozen=1), *q.CALM)
LIST = lambda: q.news(*q.CALM[1:], q.app(9, q.TERMINAL, frozen=1))


def fixed(c, op, text, wait, done):
    c._send(op, {"name": "quit", "text": text})
    time.sleep(wait)
    return c._send("state", {})


def steady(c, op, text, wait, done):
    did = c._send(op, {"name": "quit", "text": text}).get("did", [])
    end = time.time() + 5
    settled = None
    while True:
        time.sleep(0.05)
        s = c._send("state", {})
        did += s["did"]
        now = time.time()
        if settled is None and done(s, did):
            settled = now
        if now > end or (settled is not None and now - settled >= 0.3):
            return s | {"did": did}


def ready(c):
    for _ in range(3):
        if not c.do()["visible"]:
            break
        c.key("esc")
    c.do("open", wait=0.5)
    c.do("start", name="quit", requests=["off"])


def quits(s):
    return [d for d in s["did"] if d.startswith("cartridge:quit")]


def chosen_app(c, then):
    ready(c)
    c.do("type", text="quit", wait=0.2)
    c.do("news", name="quit", text=q.news(*q.CALM), wait=0.6)
    c.do("answer", name="quit", text=q.news(*q.CALM), wait=0.6)
    s = c.key("down")
    if q.chosen(s) != "Quit Safari":
        return "not set up", [q.names(s), s["selected"]]
    s = then(c, "news_then_return", LATE(), 0.6, lambda s, did: any(d.startswith("cartridge:quit") for d in did))
    ok = quits(s) == [f"cartridge:quit 900001 {q.SAFARI}"]
    return "pass" if ok else "fail", [s["did"], q.names(s), s["selected"]]


def nothing(c, then):
    ready(c)
    c.do("type", text="", wait=0.2)
    c.do("news", name="quit", text=q.news(*q.CALM, ago=60), wait=0.6)
    s = c.do("type", text="quit", wait=0)
    if q.names(s) != WAITING:
        return "not set up", [q.names(s), s["selected"]]
    s = then(c, "answer_then_return", LIST(), 0.4, lambda s, did: q.names(s) != WAITING)
    did = [d for d in s["did"] if not d.startswith(("cartridge:look", "cartridge:away"))]
    ok = not did and s["visible"] and q.names(s) and q.names(s) != WAITING
    return "pass" if ok else "fail", [s["did"], q.names(s), s["selected"]]


CHECKS = {"chosen app": chosen_app, "quits nothing": nothing}
WAYS = {"fixed": fixed, "steady": steady}


def main():
    tmp = Path(tempfile.mkdtemp(prefix="quit-round2", dir="/private/tmp"))
    copies = {"good": run.build(tmp / "good", False), "wrong app": run.build(tmp / "wrong", True)}
    real = run.swap

    def no_pause(path, old, new):
        real(path, old, new)
        if path.name == "probe.m" and "late" in new:
            real(tmp / "early/blood/mac/bc_panel.m", "    if (answered) {\n        g_careful_until = CACurrentMediaTime() + 0.4;\n", "    if (answered) {\n")
    run.swap = no_pause
    copies["no pause"] = run.build(tmp / "early", False)
    run.swap = real

    plan = [(app, reader, late, 10 if app == "good" else 5)
            for app in copies for reader, late in ((0, 0), (0.02, 0), (0, 0.5), (0, 1.0))]
    totals = {}
    for app, reader, late, n in plan:
        home = Path(tempfile.mkdtemp(prefix="home", dir=tmp))
        claret_probe.make_home(home, [["Documents/Notes.txt", 1]])
        claret_probe.ROOT = copies[app].parent
        c = Slow(copies[app], home, "hotkey\tnone\ncartridges\tquit\n")
        c.reader, c.late = reader, late
        try:
            for i in range(n):
                for check, do in CHECKS.items():
                    for way, then in WAYS.items():
                        if time.time() - run.STARTED > run.LIMIT:
                            print("out of time", flush=True)
                            print(json.dumps(totals, indent=1))
                            return 1
                        try:
                            got, saw = do(c, then)
                        except Exception as e:
                            got, saw = "error", repr(e)
                        t = totals.setdefault(f"{app} | reader {reader} | list {late} | {check} | {way}", {})
                        t[got] = t.get(got, 0) + 1
                        if got != "pass" or app != "good":
                            print(json.dumps([app, reader, late, check, way, got, saw], ensure_ascii=False), flush=True)
        finally:
            c.close()
    print(json.dumps(totals, indent=1))
    print("minutes", round((time.time() - run.STARTED) / 60, 1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
