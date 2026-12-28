#!/usr/bin/env python3
import json, os, shutil, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "goals"))
from claret_probe import Claret, build_probe, make_home


def use(probe, home, config):
    make_home(home, [["Documents/Zebra Login Page.html", 1], ["Documents/Oslo Plan.txt", 1]])
    c = Claret(probe, home, config)
    try:
        for query, key in (("zebra login", "esc"), ("qzxvkw", "return"), ("oslo plan", "return"), ("7 * 6", "esc")):
            c.fresh()
            s = c.do("type", text=query, wait=0.5)
            assert s["query"] == query, s["query"]
            c.key(key)
            time.sleep(0.5)
    finally:
        c.close()


def tool(home, *args):
    env = {**os.environ, "HOME": str(home)}
    return subprocess.run([sys.executable, str(HERE / "failed_searches.py"), *args], env=env, text=True, stdout=subprocess.PIPE)


def main():
    tmp = Path(tempfile.mkdtemp(prefix="claret-failed-check", dir="/tmp")).resolve()
    res = {}
    try:
        build_probe(tmp / "probe.dylib")
        off, on = tmp / "off", tmp / "on"
        log = ".local/state/claret/failed_searches.tsv"
        use(tmp / "probe.dylib", off, "hotkey\tnone\ncartridges\tcalculator\n")
        res["off: nothing is saved unless the person asked"] = not (off / log).exists()
        use(tmp / "probe.dylib", on, "hotkey\tnone\ncartridges\tcalculator\nfailed_searches\ton\n")
        saved = [x.split("\t")[:2] for x in (on / log).read_text().splitlines()] if (on / log).exists() else []
        res["on: only the searches that failed are saved"] = saved == [["zebra login", f"file:{on}/Documents/Zebra Login Page.html"], ["qzxvkw", "nothing"]]
        res["on: only this person can read them"] = (on / log).exists() and (on / log).stat().st_mode & 0o777 == 0o600
        res["tool: lists them"] = all(q in tool(on).stdout for q in ("zebra login", "qzxvkw"))
        tool(on, "add", "qzxvkw", "--nothing")
        tool(on, "add", "zebra login", "--nothing")
        tool(on, "add", "zebra app", "--app", "Zebra App")
        res["tool: a test is no longer waiting"] = "No failed searches" in tool(on).stdout
        (on / "Documents/Quokka Trips").mkdir()
        (on / "Documents/Quokka Trips/Notes.txt").touch()
        tool(on, "add", "quokka trips", "--file", "~/Documents/Quokka Trips")
        tool(on, "add", "wombat plan", "--file", "~/Work/Wombat Plan.txt")
        tool(on, "add", "quokka notes", "--file", "~/Documents/Quokka Trips/Notes.txt")
        ran = tool(on, "run")
        res["tool: a search that still fails is reported"] = ran.returncode == 1 and "still wrong: zebra login" in ran.stdout and "still wrong: qzxvkw" not in ran.stdout and ran.stdout.count("still wrong") == 1
        if not all(res.values()):
            print(saved, ran.stdout)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1))
    sys.exit(not all(res.values()))


if __name__ == "__main__":
    main()
