#!/usr/bin/env python3
import argparse, json, math, shutil, sys, tempfile
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent / "goals"))
from claret_probe import Claret, build_probe, make_home


def calculator(c, cases):
    out = []
    for split, q, want in cases:
        c.fresh()
        s = c.do("type", text=q)
        got = [r["name"] for r in s["rows"] if r["kind"] == 4]
        out.append((split, q, want, got[0] if got else "", s["type_ms"]))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--held", action="store_true")
    a = ap.parse_args()
    want = "held" if a.held else "dev"
    cases = [(line.split("\t") + [""])[:3] for line in (HERE / "calculator.tsv").read_text().splitlines()]
    cases = [c for c in cases if c[0] == want]
    tmp = Path(tempfile.mkdtemp(prefix="claret-cart", dir="/private/tmp"))
    try:
        build_probe(tmp / "probe.dylib")
        make_home(tmp / "home", [["Documents/2026-12-26 Notes.txt", 1], ["Documents/Report 12-26.txt", 2]])
        c = Claret(tmp / "probe.dylib", tmp / "home", "hotkey\tnone\ncartridges\tcalculator\n")
        try:
            got = calculator(c, cases)
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    good = sum(w == g for _, _, w, g, _ in got)
    ms = sorted(t for *_, t in got)
    res = {"split": want, "right": good, "of": len(got), "type_p95_ms": round(ms[math.ceil(0.95 * len(ms)) - 1], 1)}
    if not a.held:
        res["misses"] = [(q, w, g) for _, q, w, g, _ in got if w != g]
    print(json.dumps(res, indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main()
