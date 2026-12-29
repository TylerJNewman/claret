#!/usr/bin/env python3
import importlib.util, json, shutil, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0, str(ROOT / "eval/goals"))
import claret_probe

TARGET = "late news: Return at the same moment quits the app that was chosen"
CI_FAILURE = "FAILED: [] [] 0"
DELAYS = (0.02, 0.05, 0.1, 0.2)
STARTED = time.time()
LIMIT = 40 * 60


def test(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


TESTS = {"old": test("quit_list_old", HERE / "quit_list_old.py"), "fixed": test("quit_list_fixed", ROOT / "eval/cartridges/quit_list.py")}


def swap(path, old, new):
    text = path.read_text()
    assert text.count(old) == 1, (str(path), old, text.count(old))
    path.write_text(text.replace(old, new))


def build(copy, broken):
    shutil.copytree(ROOT / "blood", copy / "blood", ignore=shutil.ignore_patterns(".blood"))
    shutil.copytree(ROOT / "eval/goals", copy / "eval/goals", ignore=shutil.ignore_patterns("__pycache__"))
    probe = copy / "eval/goals/probe.m"
    swap(probe, "    return bc_ui_cartridge_start(i, il, r, rl);\n",
         '    if ((rl >= 4 && memcmp(r, "quit", 4) == 0) || (rl >= 5 && memcmp(r, "force", 5) == 0)) return 0;\n    return bc_ui_cartridge_start(i, il, r, rl);\n')
    swap(probe, "        ([op hasPrefix:@\"answer\"] ? bc_cartridge_answer : bc_cartridge_news)([c[@\"name\"] UTF8String], c[@\"text\"]);\n"
                "        dispatch_async(dispatch_get_main_queue(), ^{ p_key(36, 0, @\"\\r\"); });\n",
         "        void (^both)(void) = ^{\n"
         "            ([op hasPrefix:@\"answer\"] ? bc_cartridge_answer : bc_cartridge_news)([c[@\"name\"] UTF8String], c[@\"text\"]);\n"
         "            dispatch_async(dispatch_get_main_queue(), ^{ p_key(36, 0, @\"\\r\"); });\n        };\n"
         "        double late = [c[@\"late\"] doubleValue];\n"
         "        if (late > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(late * 1e9)), dispatch_get_main_queue(), both);\n"
         "        else both();\n")
    if broken:
        swap(copy / "blood/mac/bc_panel.m", "    g_selected = -1;\n    for (uint32_t i = 0; i < g_result_count && g_selected < 0; i++) {\n",
             "    g_selected = 0;\n    for (uint32_t i = 0; i < g_result_count && g_selected < 0; i++) {\n")
    claret_probe.ROOT = copy
    here, claret_probe.__file__ = claret_probe.__file__, str(copy / "eval/goals/claret_probe.py")
    try:
        claret_probe.build_probe(copy / "probe.dylib")
    finally:
        claret_probe.__file__ = here
    return copy / "probe.dylib"


class Slow(claret_probe.Claret):
    reader = 0.0
    late = 0.0

    def _send(self, op, kw):
        if self.reader:
            time.sleep(self.reader)
        if self.late and op.endswith("_then_return"):
            kw = {**kw, "late": self.late}
        return super()._send(op, kw)


def once(tmp, dylib, copy, group, version, reader=0.0, late=0.0):
    t = TESTS[version]
    home = Path(tempfile.mkdtemp(prefix="home", dir=tmp))
    claret_probe.make_home(home, [["Documents/Notes.txt", 1], ["Documents/Notes two.txt", 2], ["Documents/Notes three.txt", 3]])
    claret_probe.ROOT = copy
    began = time.time()
    c = Slow(dylib, home, "hotkey\tnone\ncartridges\tquit\n")
    c.reader, c.late = reader, late
    try:
        res = t.jobs(c, None)
        failed = {k: v for k, v in res.items() if v is False or str(v).startswith("FAILED")}
    except Exception as e:
        res, failed = {}, {"the test itself": f"FAILED: {type(e).__name__}: {e}"}
    finally:
        c.close()
    out = {"group": group, "test": version, "reader": reader, "list": late, "passed": not failed, "target": res.get(TARGET), "failed": failed,
           "seconds": round(time.time() - began, 1)}
    print(json.dumps(out, ensure_ascii=False), flush=True)
    return out


def same_as_ci(r):
    return r["target"] == CI_FAILURE


def main():
    tmp = Path(tempfile.mkdtemp(prefix="quit-delay", dir="/private/tmp"))
    runs = []
    good, bad = tmp / "good", tmp / "broken"
    dylibs = {False: build(good, False), True: build(bad, True)}

    def go(group, version, n=1, broken=False, **kw):
        got = []
        for _ in range(n):
            if time.time() - STARTED > LIMIT:
                print(json.dumps({"group": group, "stopped": "out of time"}), flush=True)
                break
            got.append(once(tmp, dylibs[broken], bad if broken else good, group, version, **kw))
        runs.extend(got)
        return got

    go("no delay", "old", 3)
    go("no delay", "fixed", 1)
    picked = None
    for d in DELAYS:
        if all(same_as_ci(r) for r in go("pick the delay", "old", 2, reader=d)):
            picked = d
            break
    late = go("slow list", "old", 2, late=0.5)
    go("slow list", "fixed", 2, late=0.5)
    print(json.dumps({"picked reader delay": picked, "slow list looks like CI": sum(map(same_as_ci, late))}), flush=True)
    if picked is None:
        print("No reader delay gave the CI failure twice, so the main runs are skipped.")
        return 0
    old, fixed, broken = [], [], []
    for i in range(5):
        old += go("main", "old", 1, reader=picked)
        fixed += go("main", "fixed", 4, reader=picked)
        broken += go("main, quit rule broken", "fixed", 1, broken=True, reader=picked)
    print(json.dumps({
        "old: failed like CI": f"{sum(map(same_as_ci, old))} of {len(old)}",
        "old: failed at that check in any way": f"{sum(str(r['target']).startswith('FAILED') for r in old)} of {len(old)}",
        "fixed: passed everything": f"{sum(r['passed'] for r in fixed)} of {len(fixed)}",
        "broken: caught at that check": f"{sum(str(r['target']).startswith('FAILED') for r in broken)} of {len(broken)}",
        "minutes": round((time.time() - STARTED) / 60, 1)}, indent=1), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
