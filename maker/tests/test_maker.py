#!/usr/bin/env python3
import json, os, subprocess, sys, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from check import MAC, try_limits

GOOD = '''import json, sys
for line in sys.stdin:
    e = json.loads(line)
    if e["event"] != "typed":
        continue
    first, _, n = e["query"].partition(" ")
    rows = [{"name": str(int(n) * 2), "copy": str(int(n) * 2)}] if first == "double" and n.isascii() and n.isdigit() else []
    print(json.dumps({"query": e["query"], "rows": rows}), flush=True)
'''
PLAN = {"possible": True, "why": "", "name": "Double", "about": "Type double and a number", "folder": "double",
        "examples": [{"type": f"double {n}", "now": "2026-07-15T12:00:00Z", "shows": [str(n * 2)], "return": "copy"} for n in range(1, 9)],
        "quiet": ["double", "Double Commander", "doubles.pdf", "notes", "double x"]}
FAKE = '''#!%s
import json, os, sys
from pathlib import Path
here = Path(__file__).parent
said = json.loads((here / "says.json").read_text())
log = here / "asked.jsonl"
turn = len(log.read_text().splitlines()) if log.exists() else 0
with log.open("a") as f:
    f.write(json.dumps({"args": sys.argv[1:], "prompt": sys.stdin.read()}) + "\\n")
print(json.dumps({"is_error": False, "structured_output": said[turn]}))
'''


def run(says, answer=None, before=None, more=()):
    import pty
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(os.path.realpath(tmp))
        (tmp / "bin").mkdir()
        (tmp / "home").mkdir()
        (tmp / "bin/claude").write_text(FAKE % sys.executable)
        (tmp / "bin/claude").chmod(0o755)
        (tmp / "bin/says.json").write_text(json.dumps(says))
        if before:
            before(tmp / "home")
        env = os.environ | {"HOME": str(tmp / "home"), "PATH": f"{tmp}/bin:{os.environ['PATH']}"}
        ours, theirs = pty.openpty()
        os.write(ours, ((answer or "") + "\n").encode())
        done = subprocess.run([sys.executable, str(HERE.parent / "make.py"), "double a number", *([] if MAC else ["--no-limits"]), *more],
                              env=env, stdin=theirs if answer is not None else subprocess.DEVNULL, capture_output=True, text=True, timeout=300)
        os.close(ours)
        os.close(theirs)
        log = tmp / "bin/asked.jsonl"
        added = tmp / "home/.config/claret/cartridges/double"
        return {"out": done.stdout + done.stderr, "code": done.returncode, "asked": [json.loads(x) for x in log.read_text().splitlines()],
                "added": sorted(p.name for p in added.iterdir()) if added.exists() else []}


def main():
    failed = 0

    def ok(what, met, seen=""):
        nonlocal failed
        failed += not met
        print(("ok: " if met else "FAILED: ") + what + ("" if met else f"\n{seen}"))

    good = {"main_py": GOOD}
    r = run([PLAN, good], "yes")
    ok("a yes adds it", r["code"] == 0 and r["added"] == ["card", "limits.sb", "main.py", "plan.json", "run"], r)
    ok("the writer gets no tools", all(a["args"][a["args"].index("--tools") + 1] == "" for a in r["asked"]), r["asked"])
    ok("half of the examples are kept from the writer", "double 4" in r["asked"][1]["prompt"] and "double 5" not in r["asked"][1]["prompt"], r["asked"][1])
    for answer in ("", "no", "y"):
        ok(f"{answer!r} does not add it", run([PLAN, good], answer)["added"] == [])
    r = run([PLAN, good])
    ok("nothing is added when nobody can answer", r["added"] == [] and "--add" in r["out"], r)
    r = run([PLAN, {"main_py": GOOD.replace("* 2", "* 3")}, good], "yes")
    ok("a wrong answer is sent back and fixed", r["added"] and "What went wrong" in r["asked"][2]["prompt"], r)
    wrong = {"a table of the seen examples": GOOD.replace('n.isdigit()', 'n in "1234"'),
             "one that is not quiet": GOOD.replace(" else []", ' else [{"name": "hi", "copy": "hi"}]'),
             "one that crashes on odd input": GOOD.replace('first == "double" and n.isascii() and n.isdigit()', "int(n or 0) and False"),
             "a row that opens a file": GOOD.replace('"copy": str(int(n) * 2)', '"open": "/Applications/Calculator.app"'),
             "a row that runs something": GOOD.replace('"copy": str(int(n) * 2)', '"run": "x"')}
    for what, code in wrong.items():
        r = run([PLAN] + [{"main_py": code}] * 3, "yes")
        ok(f"{what} is refused after 3 tries", r["code"] != 0 and not r["added"] and len(r["asked"]) == 4, r)
    r = run([PLAN | {"possible": False, "why": "It needs the internet."}], "yes")
    ok("what can't be done is said, and nothing is written", "It needs the internet." in r["out"] and len(r["asked"]) == 1, r)
    r = run([PLAN | {"folder": "../../evil"}], "yes")
    ok("a folder name can't point elsewhere", r["code"] != 0 and len(r["asked"]) == 1, r)

    def mine(home):
        (home / ".config/claret/cartridges/double").mkdir(parents=True)
    r = run([PLAN, good], "yes", mine)
    ok("one you already have is left alone", r["code"] != 0 and r["added"] == [], r)
    if MAC:
        tried = try_limits(HERE.parent)
        print(json.dumps(tried, indent=1))
        ok("the limits hold", all(v == "PermissionError" for v in tried.values()), tried)
        sneaky = GOOD.replace("import json, sys", "import json, os, sys\nopen(os.path.expanduser('~/x'), 'w')")
        ok("one that writes a file never gets through", not run([PLAN] + [{"main_py": sneaky}] * 3, "yes")["added"])
    sys.exit(bool(failed))


if __name__ == "__main__":
    main()
