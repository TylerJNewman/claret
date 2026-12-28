#!/usr/bin/env python3
import argparse, json, os, shutil, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / "goals")]
STATE = Path.home() / ".local/state/claret"
CASES = Path.home() / ".local/share/claret-evals/failed_searches.json"


def rows(name):
    path = STATE / name
    if not path.exists():
        return []
    parts = [line.split("\t") for line in path.read_text().splitlines()]
    return [{"query": p[0], "top": p[1], "times": int(p[2]), "last": int(p[3])} for p in parts if len(p) == 4]


def load():
    return json.loads(CASES.read_text()) if CASES.exists() else {"files": [], "cases": [], "apps": []}


def save(data):
    CASES.parent.mkdir(parents=True, exist_ok=True)
    tmp = CASES.with_suffix(".tmp")
    with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump(data, f, indent=1, ensure_ascii=False)
    tmp.replace(CASES)


def waiting():
    done = {c["query"] for k in ("cases", "apps") for c in load()[k]}
    found = {}
    for r in rows("query_history.tsv"):
        found[r["query"]] = max(r["last"], found.get(r["query"], 0))
    left = [r for r in rows("failed_searches.tsv") if r["query"] not in done and found.get(r["query"], 0) < r["last"]]
    return sorted(left, key=lambda r: (-r["times"], -r["last"]))


def show():
    left = waiting()
    for r in left:
        print(f"{r['times']}x  {time.strftime('%d %b', time.localtime(r['last']))}  {r['query']}  (first result: {r['top']})")
    if not left:
        print("No failed searches are waiting.")


def is_app(row_id):
    return row_id.startswith(("app:", "cmd:"))


def app_name(row_id):
    return Path(row_id[4:]).stem if row_id.startswith("app:") else row_id[4:]


def in_home(path):
    path = Path(path).expanduser()
    if not path.is_absolute():
        path = Path.home() / path
    path = Path(os.path.normpath(path))
    age = max(0, (time.time() - path.stat().st_mtime) / 86400) if path.exists() else 1
    home = Path.home()
    name = str(path.relative_to(home) if path.is_relative_to(home) else path.relative_to("/"))
    return [name + "/" if path.is_dir() else name, round(age, 3)]


def add(query, file, app):
    seen = [r["top"] for r in rows("failed_searches.tsv") if r["query"] == query]
    shown_apps = [app_name(t) for t in seen if is_app(t)]
    shown_files = [in_home(t.split(":", 1)[1]) for t in seen if t != "nothing" and not is_app(t)]
    data = load()
    n = len(data["cases"]) + len(data["apps"]) + 1
    if app or (not file and shown_apps):
        items = list(dict.fromkeys(shown_apps + ([app] if app else [])))
        data["apps"].append({"id": f"real_{n}", "split": "real", "tags": ["real"], "query": query, "items": items, "expected": app})
    if file or not (app or (shown_apps and not shown_files)):
        want = [in_home(file)] if file else []
        have = {f[0] for f in data["files"]}
        data["files"] += [f for f in {f[0]: f for f in shown_files + want}.values() if f[0] not in have]
        data["cases"].append({"id": f"real_{n}", "family": "real", "query": query, "want": [f[0].rstrip("/") for f in want]})
    tops = {Path(f[0]).parts[0] for f in data["files"] if "/" in f[0]}
    data["folders"] = sorted(tops - {"Library"})
    save(data)
    print(f"Added to {CASES}")


def run():
    data = load()
    missed = []
    if data["apps"]:
        from run_eval_v2 import run_quality_cases
        results, errors, _ = run_quality_cases(HERE.parent / "blood/claret", data["apps"])
        if errors:
            raise SystemExit(f"The search could not run: {errors}")
        missed += [r["prompt"] for r in results if r["grade"]["pass"] != 1.0]
    if data["cases"]:
        from claret_probe import build_probe
        from score import find_score
        tmp = Path(tempfile.mkdtemp(prefix="claret-failed", dir="/tmp")).resolve()
        try:
            build_probe(tmp / "probe.dylib")
            missed += [m[1] for m in find_score(tmp / "probe.dylib", CASES, tmp, True)["misses"]]
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
    total = len(data["apps"]) + len(data["cases"])
    print(f"{total - len(missed)} of {total} right")
    for q in missed:
        print(f"  still wrong: {q}")
    return 1 if missed else 0


def main():
    ap = argparse.ArgumentParser(description="Turn searches that failed in real use into tests. Everything stays on this Mac.")
    sub = ap.add_subparsers(dest="do")
    sub.add_parser("list", help="show the searches that failed (the default)")
    sub.add_parser("run", help="try every saved test on the current build")
    a = sub.add_parser("add", help="save one as a test")
    a.add_argument("query")
    want = a.add_mutually_exclusive_group(required=True)
    want.add_argument("--file", help="the file or folder that should come first")
    want.add_argument("--app", help="the app or command that should come first")
    want.add_argument("--nothing", action="store_true", help="nothing should be shown")
    args = ap.parse_args()
    if args.do == "add":
        add(args.query, args.file, args.app)
    elif args.do == "run":
        return run()
    else:
        show()
    return 0


if __name__ == "__main__":
    sys.exit(main())
