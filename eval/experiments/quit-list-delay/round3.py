#!/usr/bin/env python3
import json, sys, tempfile
from pathlib import Path

import round2, run
from run import Slow, claret_probe


def news_first(tmp):
    real = run.swap

    def also(path, old, new):
        real(path, old, new)
        if path.name == "probe.m" and "late" in new:
            real(tmp / "blood/mac/bc_panel.m", "        if (g_ev_count > 0) {\n            out_ev->kind", "        if (g_ev_count > 0 && !g_cartridge_flag) {\n            out_ev->kind")
    run.swap = also
    try:
        return run.build(tmp, False)
    finally:
        run.swap = real


def main():
    tmp = Path(tempfile.mkdtemp(prefix="quit-round3", dir="/private/tmp"))
    copies = {"good": run.build(tmp / "good", False), "news first": news_first(tmp / "first")}
    totals = {}
    for app, dylib in copies.items():
        for reader in (0, 0.02):
            home = Path(tempfile.mkdtemp(prefix="home", dir=tmp))
            claret_probe.make_home(home, [["Documents/Notes.txt", 1]])
            claret_probe.ROOT = dylib.parent
            c = Slow(dylib, home, "hotkey\tnone\ncartridges\tquit\n")
            c.reader = reader
            try:
                for _ in range(5):
                    for check, do in round2.CHECKS.items():
                        for way, then in round2.WAYS.items():
                            try:
                                got, saw = do(c, then)
                            except Exception as e:
                                got, saw = "error", repr(e)
                            t = totals.setdefault(f"{app} | reader {reader} | {check} | {way}", {})
                            t[got] = t.get(got, 0) + 1
                            print(json.dumps([app, reader, check, way, got, saw], ensure_ascii=False), flush=True)
            finally:
                c.close()
    print("TOTALS", json.dumps(totals, indent=1))


if __name__ == "__main__":
    sys.exit(main())
