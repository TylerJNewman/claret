#!/usr/bin/env python3
import argparse, ctypes, json, math, os, shutil, subprocess, sys, tempfile, threading, time
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent / "goals"))
from claret_probe import CMD, SHIFT, Claret, build_probe, make_home
from run import STUCK, test_app

LIBPROC = ctypes.CDLL("/usr/lib/libproc.dylib")
FILES = [["Documents/Trips/Lisbon Plan.txt", 1], ["Documents/Trips/Lisbon Photos/Tram.txt", 3], ["Documents/Invoices/Studio Rent.txt", 2], ["Desktop/Packing List.txt", 1], ["Downloads/Old.txt", 9]]


def names(s):
    return [r["name"] for r in s["rows"]]


def shown_keys(s):
    return [t for t in s["text"] if t.startswith("⌘") and len(t) == 2]


def find(c, q, name, within=""):
    c.fresh()
    s = c.do("type", text=q)
    return next(i for i, r in enumerate(s["rows"]) if r["name"] == name and within in r["target"]), s


def mouse(c, do, row, x, y=20):
    s = c._send("mouse", {"do": do, "row": row, "x": x, "y": y})
    time.sleep(0.15)
    after = c._send("state", {})
    return after | {"did": s["did"] + after["did"]}


def dragging(c, home, shot):
    res = {}
    plan = str(home / "Documents/Trips/Lisbon Plan.txt")
    i, s = find(c, "lisbon plan", "Lisbon Plan.txt")
    shot("rows")
    mouse(c, "down", i, 80, 20)
    s = mouse(c, "move", i, 82, 21)
    res["drag: pressing a row does nothing until the button is let go"] = s["did"] == [] and s["visible"]
    s = mouse(c, "up", i, 82, 21)
    res["drag: a click that wobbles still opens the file"] = s["did"] == [f"open_path:{plan}"] and not s["visible"]
    i, _ = find(c, "lisbon plan", "Lisbon Plan.txt")
    mouse(c, "down", i, 80, 20)
    s = mouse(c, "up", i, 80, 200)
    res["drag: letting go away from the row opens nothing"] = s["did"] == [] and s["visible"]
    i, _ = find(c, "lisbon plan", "Lisbon Plan.txt")
    c.do("key_window", on=True)
    mouse(c, "down", i, 80, 20)
    s = mouse(c, "move", i, 95, 25)
    res["drag: a file drags out as a copy or a link, never a move"] = s["did"] == [f"drag:3 {plan}"] and s["visible"]
    s = c.do("key_window", on=False, wait=0.3)
    res["drag: Claret stays open while the file is over another app"] = s["visible"]
    s = c._send("drop", {"as": 1}) and c.do(wait=0.2)
    res["drag: a drop closes Claret and clears the search"] = not s["visible"] and s["query"] == "" and s["did"] == [] and Path(plan).exists()
    i, _ = find(c, "lisbon plan", "Lisbon Plan.txt")
    c.do("key_window", on=True)
    mouse(c, "down", i, 80, 20)
    mouse(c, "move", i, 95, 25)
    c._send("drop", {"as": 0})
    s = c.do()
    res["drag: a cancelled drag leaves the search as it was"] = s["visible"] and s["query"] == "lisbon plan"
    c.do("flags", mods=CMD, wait=0.5)
    c.do("held", mods=CMD)
    mouse(c, "down", i, 80, 20)
    mouse(c, "move", i, 95, 25)
    s = c._send("drop", {"as": 0})
    res["drag: still holding Command after a drag keeps the numbers"] = len(shown_keys(s)) == len(s["rows"])
    c.do("held", mods=0)
    mouse(c, "down", i, 80, 20)
    mouse(c, "move", i, 95, 25)
    s = c._send("drop", {"as": 0})
    on = shown_keys(s)
    c.do("held", mods=0)
    res["drag: letting go of Command during a drag leaves no numbers behind"] = s["visible"] and on == []
    mouse(c, "down", i, 80, 20)
    mouse(c, "move", i, 95, 25)
    c.do("key_window", on=False)
    c._send("drop", {"as": 0})
    s = c.do(wait=0.2)
    res["drag: a cancelled drag closes Claret if another app is in use"] = not s["visible"]
    i, _ = find(c, "lisbon photos", "Lisbon Photos")
    mouse(c, "down", i, 80, 20)
    s = mouse(c, "move", i, 95, 25)
    res["drag: a folder drags out"] = s["did"] == [f"drag:3 {home}/Documents/Trips/Lisbon Photos"]
    c._send("drop", {"as": 0})
    c.fresh()
    s = c.do("type", text="")
    app = s["rows"][0]["target"]
    mouse(c, "down", 0, 80, 20)
    s = mouse(c, "move", 0, 120, 22)
    quiet = s["did"] == []
    s = mouse(c, "up", 0, 120, 22)
    res["drag: an app row does not drag, and still opens"] = quiet and s["did"] == [f"open_app:{app}"]
    i, _ = find(c, "lisbon plan", "Lisbon Plan.txt")
    c.key("k", CMD)
    mouse(c, "down", 1, 80, 20)
    s = mouse(c, "move", 1, 95, 25)
    res["drag: an action in the Command K list does not drag"] = s["did"] == []
    return res


def cmd_keys(c, shot):
    res = {}
    c.fresh()
    before = c.do("type", text="lisbon")
    s = c.do("flags", mods=CMD, wait=0.1)
    res["keys: nothing shows at first, so Command C does not flash them"] = shown_keys(s) == []
    s = c.do(wait=0.4)
    shot("keys")
    res["keys: holding Command numbers every row"] = shown_keys(s) == [f"⌘{i + 1}" for i in range(len(s["rows"]))] and len(s["rows"]) > 1
    s = c.do("flags", mods=0)
    res["keys: letting go puts the screen back exactly"] = s["text"] == before["text"]
    c.do("flags", mods=CMD, wait=0.05)
    c.key("k", CMD)
    s = c.do(wait=0.5)
    res["keys: Command K does not flash them"] = shown_keys(s) == []
    c.do("flags", mods=0)
    c.do("toggle")
    c.do("held", mods=CMD | SHIFT)
    c.do("open")
    c.do("held", mods=0)
    s = c.do("flags", mods=CMD | SHIFT, wait=0.5)
    s2 = c.do("flags", mods=CMD, wait=0.5)
    res["keys: Command still down from opening Claret shows nothing"] = shown_keys(s) == [] and shown_keys(s2) == []
    c.do("flags", mods=0)
    s = c.do("flags", mods=CMD, wait=0.5)
    on = len(shown_keys(s)) > 0
    s = c.do("flags", mods=CMD | SHIFT)
    res["keys: adding Shift hides them, because those keys do something else"] = on and shown_keys(s) == []
    c.do("flags", mods=0)
    c.do("flags", mods=CMD, wait=0.5)
    c.do("toggle")
    s = c.do("open")
    res["keys: closing with Command down leaves none behind"] = shown_keys(s) == []
    c.do("flags", mods=0)
    c.do("key_window", on=True)
    c.do("flags", mods=CMD, wait=0.5)
    s = c._send("key_window", {"on": False})
    res["keys: losing the keyboard clears them"] = s["visible"] and shown_keys(s) == []
    c.fresh()
    c.do("type", text="")
    s = c.do("flags", mods=CMD, wait=0.5)
    want = s["rows"][1]["target"]
    s = c.key("2", CMD)
    res["keys: the number shown opens that row"] = s["did"] == [f"open_app:{want}"]
    want = c.fresh()["rows"][1]["target"]
    s = c.do("key", code=19, mods=CMD, ch="é")
    res["keys: it also works on a French keyboard"] = s["did"] == [f"open_app:{want}"]
    return res


def send(c, q, name, to, pick):
    i, _ = find(c, q, name, "/Trips/")
    for _ in range(i):
        c.key("down")
    s = c.key("k", CMD)
    for _ in range(names(s).index("Send to…")):
        c.key("down")
    c.key("return")
    s = c.do("type", text=to) if to else c.do()
    for _ in range(names(s).index(pick)):
        c.key("down")
    return s, c.key("return")


def undo(c):
    c.fresh()
    s = c.do("type", text="undo")
    s = c.key("return")
    return c.do(wait=0.8)


def says(s, *words):
    return s["visible"] and any(all(w in t for w in words) for t in s["text"])


def sending(c, home, shot):
    res = {}
    docs = home / "Documents"
    plan, rent = docs / "Trips/Lisbon Plan.txt", docs / "Invoices/Studio Rent.txt"
    plan.write_text("one")
    rent.write_text("rent")
    find(c, "lisbon plan", "Lisbon Plan.txt")
    s = c.key("k", CMD)
    shot("actions")
    res["send: the Command K list ends with Send to"] = names(s)[-1] == "Send to…"
    for _ in range(len(names(s)) - 1):
        c.key("down")
    s = c.key("return")
    shot("send-first")
    res["send: before typing, it offers apps for the file and your folders"] = "Send Lisbon Plan.txt to…" in s["text"] and any(n.startswith("Open in ") for n in names(s)) and "Move to Desktop" in names(s)
    s = c.do("type", text="inv")
    shot("send")
    res["send: a few letters find the folder, and the row says it moves"] = names(s)[0] == "Move to Invoices"
    s = c.do("type", text="dcmnts")
    res["send: a short form finds a folder too"] = "Move to Documents" in names(s)
    s = c.key("esc")
    res["send: Esc goes back to the search"] = s["query"] == "lisbon plan"
    _, s = send(c, "lisbon plan", "Lisbon Plan.txt", "textedit", "Open in TextEdit")
    res["send: an app opens the file, and it stays put"] = s["did"] == [f"open_with:{plan}", "with_app:/System/Applications/TextEdit.app"] and plan.exists()
    _, s = send(c, "lisbon plan", "Lisbon Plan.txt", "inv", "Move to Invoices")
    time.sleep(0.8)
    moved = docs / "Invoices/Lisbon Plan.txt"
    res["send: Return moves the file"] = moved.exists() and not plan.exists() and moved.read_text() == "one" and not s["visible"]
    s = c.fresh()
    shot("send-undo")
    res["send: the opening list offers to put it back"] = names(s)[-1] == "Put Lisbon Plan.txt Back"
    time.sleep(1)
    c.fresh()
    s = c.do("type", text="lisbon plan")
    res["send: search knows the new place"] = str(moved) in [r["target"] for r in s["rows"]] and str(plan) not in [r["target"] for r in s["rows"]]
    s = undo(c)
    res["send: undo puts it back"] = plan.exists() and not moved.exists() and "Put Lisbon Plan.txt Back" not in names(c.fresh())
    time.sleep(1)
    moved.write_text("other")
    time.sleep(0.2)
    send(c, "lisbon plan", "Lisbon Plan.txt", "inv", "Move to Invoices")
    s = c.do(wait=0.8)
    shot("send-taken")
    res["send: a name that is taken stops the move and says so"] = says(s, "Invoices already has Lisbon Plan.txt") and plan.read_text() == "one" and moved.read_text() == "other"
    moved.unlink()
    send(c, "lisbon plan", "Lisbon Plan.txt", "inv", "Move to Invoices")
    time.sleep(1.5)
    plan.write_text("new one")
    s = undo(c)
    res["send: undo stops when the old spot is taken"] = says(s, "Trips already has Lisbon Plan.txt") and plan.read_text() == "new one" and moved.read_text() == "one"
    plan.unlink()
    s = undo(c)
    res["send: undo works once the old spot is free"] = plan.read_text() == "one" and not moved.exists()
    time.sleep(1)
    send(c, "lisbon plan", "Lisbon Plan.txt", "inv", "Move to Invoices")
    time.sleep(1)
    moved.unlink()
    moved.write_text("a different file")
    s = undo(c)
    res["send: undo leaves a different file with the same name alone"] = says(s, "no longer in Invoices") and moved.read_text() == "a different file" and not plan.exists() and "Put Lisbon Plan.txt Back" not in names(c.fresh())
    moved.unlink()
    plan.write_text("one")
    c.fresh()
    pack = home / "Desktop/Packing List.txt"
    c.do("toggle")
    s = c.do("start", name="send", requests=[f"move\t{plan}\t{docs / 'Invoices'}", f"move\t{pack}\t{docs / 'Invoices'}"], wait=1)
    first = moved.exists() and pack.exists() and says(s, "still moving something else")
    s = undo(c)
    res["send: a second move at the same time is refused, and the first can still be undone"] = first and plan.exists() and not moved.exists()
    time.sleep(1)
    os.chmod(docs / "Invoices", 0o555)
    send(c, "lisbon plan", "Lisbon Plan.txt", "inv", "Move to Invoices")
    s = c.do(wait=0.8)
    os.chmod(docs / "Invoices", 0o755)
    res["send: a read-only folder is refused"] = says(s, "Invoices is read-only") and plan.exists()
    find(c, "lisbon plan", "Lisbon Plan.txt")
    s = c.key("k", CMD)
    for _ in range(names(s).index("Send to…")):
        c.key("down")
    c.key("return")
    s = c.do("type", text="inv")
    shutil.move(docs / "Invoices", home / "Gone")
    c.key("return")
    s = c.do(wait=0.8)
    shutil.move(home / "Gone", docs / "Invoices")
    res["send: a folder that has gone is refused"] = says(s, "Invoices is no longer there") and plan.exists()
    c.fresh()
    c.do("key", code=15, mods=CMD, ch="r", wait=1)
    _, s = send(c, "lisbon photos", "Lisbon Photos", "inv", "Move to Invoices")
    time.sleep(1)
    whole = (docs / "Invoices/Lisbon Photos/Tram.txt").exists()
    undo(c)
    res["send: a folder moves whole, and back"] = whole and (docs / "Trips/Lisbon Photos/Tram.txt").exists()
    return res


QUITTER = """
#import <AppKit/AppKit.h>
@interface D : NSObject <NSApplicationDelegate>
@end
@implementation D
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)a { return REPLY; }
- (void)applicationWillTerminate:(NSNotification *)n { usleep(LINGER); }
@end
int main(void) {
    [NSApplication sharedApplication];
    static D *d;
    NSApp.delegate = d = [D new];
    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(0); });
    [NSApp run];
}
"""


def alive(pid):
    info = ctypes.create_string_buffer(136)
    return LIBPROC.proc_pidinfo(pid, 3, ctypes.c_uint64(0), info, len(info)) > 0


def cpu_secs(pid):
    t = subprocess.check_output(["ps", "-o", "cputime=", "-p", str(pid)], text=True).strip().split(":")
    return sum(float(x) * m for x, m in zip(t[::-1], (1, 60, 3600)))


def idle_use(c):
    a = cpu_secs(c.p.pid)
    time.sleep(8)
    return round((cpu_secs(c.p.pid) - a) / 8 * 100, 2)


def heartbeat(c, tmp, shots):
    res = {}
    rest = idle_use(c)
    apps = {"Fasttest": ("NSTerminateNow", 0), "Slowtest": ("NSTerminateNow", 1_500_000), "Staytest": ("NSTerminateCancel", 0), "Calmtest": ("NSTerminateNow", 700_000), "Backtest": ("NSTerminateNow", 1_500_000)}
    built = {n: test_app(tmp, n, QUITTER.replace("REPLY", r).replace("LINGER", str(us))) for n, (r, us) in apps.items()}
    built["Frozentest"] = test_app(tmp, "Frozentest", STUCK)
    for app in built.values():
        subprocess.run(["open", "-g", str(app)], check=True)
    time.sleep(3)
    pids = {n: int(subprocess.check_output(["pgrep", "-x", n], text=True).split()[0]) for n in built}

    def shot(name):
        if shots:
            shots.mkdir(parents=True, exist_ok=True)
            c._send("card_shot", {"path": str((shots / f"{name}.png").resolve())})

    def watch(name, secs, force=False, shoot=None, first=False):
        c.fresh()
        c.do("type", text=f"{'force ' if force else ''}quit {name.lower()}", wait=0.3)
        c.key_now("return")
        seen, start, card = [], time.time(), {}
        while time.time() - start < (secs * 3 if card else secs) and not (first and card):
            before = alive(pids[name])
            card = c._send("state", {})["card"]
            seen.append((before, alive(pids[name]), card))
            if shoot and card and len(seen) == 3:
                shot(f"{shoot}-beating")
            if shoot and card and card["height"] == 0 and f"{shoot}-flat" not in done:
                done.add(f"{shoot}-flat")
                time.sleep(0.4)
                shot(f"{shoot}-flat")
            time.sleep(0.04)
        return seen

    done = set()
    beat = lambda seen: [k for _, _, k in seen if k and k["height"] > 0]
    flat = lambda seen: [k for _, _, k in seen if k and k["height"] == 0]
    honest = lambda seen: all(not still for _, still, k in seen if k and k["height"] == 0)
    s = watch("Fasttest", 3.5)
    res["heartbeat: an app that quits goes flat, says so, and the line leaves"] = honest(s) and len(flat(s)) > 5 and flat(s)[0]["text"] == ["Fasttest has quit"] and s[-1][2] == {}
    s = watch("Slowtest", 5, shoot="heartbeat")
    during = [k for was, still, k in s if was and still]
    res["heartbeat: it beats for as long as the app is really running"] = honest(s) and len(during) > 10 and all(k and k["height"] > 0 and k["moves"] and k["clicks_pass"] and k["text"] == ["Quitting Slowtest"] for k in during) and len(flat(s)) > 5
    s = watch("Staytest", 6)
    res["heartbeat: an app that refuses to quit never goes flat"] = alive(pids["Staytest"]) and flat(s) == [] and beat(s)[-1]["text"] == ["Staytest is still open"] and s[-1][2] == {}
    s = watch("Frozentest", 3, force=True)
    res["heartbeat: a force quit goes flat once the app is gone"] = honest(s) and len(flat(s)) > 5
    c.do("reduce_motion", on=True)
    s = watch("Calmtest", 4)
    res["heartbeat: Reduce Motion keeps the line still, and it still goes flat"] = honest(s) and beat(s) != [] and flat(s) != [] and not any(k["moves"] for k in beat(s) + flat(s))
    c.do("reduce_motion", on=False)
    s = watch("Backtest", 3, first=True)
    was = s[-1][2] != {}
    after = c.do("open")["card"]
    res["heartbeat: opening Claret again clears it"] = was and after == {}
    c.do("toggle")
    time.sleep(2)
    used = min(idle_use(c) for _ in range(2))
    res["heartbeat: processor use before, percent"] = rest
    res["heartbeat: processor use afterwards, percent"] = used
    res["heartbeat: nothing keeps running afterwards"] = used <= 0.5 and c.do()["card"] == {}
    for n, pid in pids.items():
        if alive(pid) and str(tmp) in subprocess.run(["ps", "-o", "command=", "-p", str(pid)], capture_output=True, text=True).stdout:
            os.kill(pid, 9)
    return res


def titles(c, home):
    config = home / ".config/claret/config.tsv"
    was = config.read_text()

    def send_to(words=""):
        find(c, "lisbon plan", "Lisbon Plan.txt")
        for _ in range(names(c.key("k", CMD)).index("Send to…")):
            c.key("down")
        c.key("return")
        if words:
            c.do("type", text=words)

    def command_k():
        find(c, "lisbon plan", "Lisbon Plan.txt")
        c.key("k", CMD)

    def chosen(words):
        c.fresh()
        c.do("type", text=words)
        c.key("return")

    def esc():
        c.key("esc")

    def esc_out():
        while c.key("esc")["visible"]:
            pass

    def switched_off():
        config.write_text(was.replace("send,quit", "quit"))
        time.sleep(1)
        c.do("toggle")

    def hint(forgotten=False):
        s = c.do()
        if not s["visible"]:
            s = c.do("open")
        if forgotten and s["query"]:
            return "the last search came back"
        if s["query"]:
            s = c.do("type", text="")
        return s["hint"]

    lists = {
        "Send to": (send_to, "Send Lisbon Plan.txt to…"),
        "Send to, with words typed": (lambda: send_to("textedit"), None),
        "Command K": (command_k, None),
        "the looks": (lambda: chosen("look"), "Choose a look"),
        "the cartridges": (lambda: chosen("cartridges"), "Cartridges"),
    }
    outs = {"Esc": esc, "Esc until it closes": esc_out, "the shortcut": lambda: c.do("toggle"), "a click elsewhere": lambda: c.do("click_away")}
    plain = c.do("open")["hint"]
    res = {"titles: the empty box starts with the usual hint": plain == "Claret"}
    for place, (go, title) in lists.items():
        for way, leave in outs.items():
            for wait in ([0, 3.1] if place == "Send to" and way != "Esc" else [0]):
                go()
                there = c.do()["hint"]
                leave()
                time.sleep(wait)
                after = hint(wait > 0)
                ok = after == plain and (there == title if title else there not in ("", plain))
                res[f"titles: {way} leaves {place} without its title{', after the last search is forgotten' if wait else ''}"] = ok
    send_to("textedit")
    c.key("return")
    res["titles: sending a file leaves no title"] = hint() == plain
    send_to()
    switched_off()
    res["titles: turning Send to off while its list is open leaves no title"] = hint() == plain
    find(c, "lisbon plan", "Lisbon Plan.txt")
    res["titles: Send to was really turned off"] = "Send to…" not in names(c.key("k", CMD))
    config.write_text(was)
    return res


def speed(c):
    find(c, "lisbon plan", "Lisbon Plan.txt")
    s = c.key("k", CMD)
    for _ in range(names(s).index("Send to…")):
        c.key("down")
    c.key("return")
    words = ["invoices", "trips", "desktop", "preview", "text", "music", "notes", "calendar", "photos", "down"]
    typed = [w[:n] for w in words for n in range(1, len(w) + 1)]
    pick = sorted(c.do("type", text=t, wait=0.03)["type_ms"] for t in typed)
    c.fresh()
    plain = sorted(c.do("type", text=t, wait=0.03)["type_ms"] for t in typed)
    p95 = lambda v: round(v[math.ceil(0.95 * len(v)) - 1], 1)
    return {"speed: Send to, slowest 5% of keystrokes, ms": p95(pick), "speed: normal search, same words, ms": p95(plain), "speed: Send to stays under 25 ms": p95(pick) <= 25}


def found_inside(c, home, shot):
    res = {}
    docs = home / "Documents"
    plan, rent = docs / "Trips/Lisbon Plan.txt", docs / "Invoices/Studio Rent.txt"
    plan.write_text("one")
    told = []

    def answer(words):
        told.append(words)
        c._send("answer", {"name": "documents", "text": f"ok\t{words}\t2\t{len(told)}\t99\t0\n{plan}\t… due net 30 from receipt\n{rent}\tpaid net 30"})

    def look(words="net"):
        c.fresh()
        c.do("type", text=f"inside {words}")
        answer(words)
        return c.do(wait=0.2)

    s = look()
    res["inside: found documents show the words that matched"] = names(s) == ["Lisbon Plan.txt", "Studio Rent.txt"] and any("due net 30" in t for t in s["text"])
    c.key("down")
    answer("net")
    s = c.do(wait=0.2)
    res["inside: a new answer selects the first document"] = s["selected"] == 0
    before = s["text"]
    s = c.do("flags", mods=CMD, wait=0.5)
    shot("inside-keys")
    res["inside: holding Command numbers the documents"] = shown_keys(s) == ["⌘1", "⌘2"]
    s = c.do("flags", mods=0)
    res["inside: letting go brings the words back"] = s["text"] == before
    c.do("key_window", on=True)
    mouse(c, "down", 1, 80, 20)
    s = mouse(c, "move", 1, 95, 25)
    res["inside: a found document drags out"] = s["did"] == [f"drag:3 {rent}"]
    c._send("drop", {"as": 0})
    look()
    s = c.key("k", CMD)
    shot("inside-actions")
    to = names(s).index("Send to…") if "Send to…" in names(s) else 0
    res["inside: the Command K list ends with Send to"] = to == len(names(s)) - 1
    for _ in range(to):
        c.key("down")
    answer("net")
    s = c.do(wait=0.2)
    res["inside: a late answer leaves the Command K list alone"] = s["selected"] == to and names(s)[-1] == "Send to…"
    c.key("return")
    s = c.do("type", text="d")
    want = names(s)
    c.key("down")
    answer("net")
    s = c.do(wait=0.2)
    shot("inside-send")
    res["inside: a late answer leaves the chosen folder alone"] = s["selected"] == 1 and names(s) == want
    s = c.do("type", text="inv")
    ready = names(s)[0] == "Move to Invoices"
    c.key("return")
    s = c.do(wait=0.8)
    moved = docs / "Invoices/Lisbon Plan.txt"
    res["inside: Send to moves the found document"] = ready and moved.exists() and not plan.exists()
    undo(c)
    res["inside: undo puts it back"] = plan.exists() and not moved.exists()
    return res


def attach(tmp, name, fs, size="20m", at=None, ro=False):
    img = tmp / f"{name}.dmg"
    if not img.exists():
        subprocess.run(["hdiutil", "create", "-quiet", "-size", size, "-fs", fs, "-volname", name, str(img)], check=True)
    at.mkdir(parents=True, exist_ok=True)
    subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-owners", "on", "-mountpoint", str(at), *(["-readonly"] if ro else []), str(img)], check=True)


def disks(c, home):
    res = {}
    one, two, small, locked = (home / n for n in ["Stickone", "Sticktwo", "Sticksmall", "Sticklocked"])
    src = one / "Box/Harbor Map.txt"

    def go(q, to):
        c.fresh()
        c.do("type", text=q)
        s = c.key("k", CMD)
        for _ in range(names(s).index("Send to…")):
            c.key("down")
        c.key("return")
        s = c.do("type", text=to)
        c.key("return")
        return c.do(wait=1.5)

    go("~/Stickone/Box/Harbor", "~/Sticktwo")
    there = two / "Harbor Map.txt"
    left = [p.name for p in two.iterdir() if p.name.startswith(".claret")]
    res["disks: a move to another disk arrives whole and leaves nothing behind"] = there.exists() and there.read_text() == "map" * 1000 and not src.exists() and left == []
    res["disks: the original waits in that disk's Trash"] = any(p.name.startswith("Harbor Map") for p in (one / f".Trashes/{os.getuid()}").iterdir())
    undo(c)
    time.sleep(1)
    res["disks: undo brings it back"] = src.exists() and not there.exists()
    (two / "Inside").mkdir()
    (two / "Loose.txt").write_text("loose")
    go("~/Sticktwo/Loose", "~/Sticktwo/Ins")
    res["disks: a move inside a USB-style disk works"] = (two / "Inside/Loose.txt").read_text() == "loose" and not (two / "Loose.txt").exists()
    there.write_text("mine")
    s = go("~/Stickone/Box/Harbor", "~/Sticktwo")
    res["disks: a name that is taken stops the move"] = says(s, "already has Harbor Map.txt") and there.read_text() == "mine" and src.exists()
    s = go("~/Stickone/Box/Harbor", "~/Sticklocked")
    res["disks: a read-only disk is refused"] = says(s, "read-only") and src.exists()
    s = go("~/Stickone/Box/Long", "~/Sticksmall")
    res["disks: a full disk is refused, and the half copy is removed"] = says(s, "enough room") and (one / "Box/Long Film.txt").exists() and not [p for p in small.iterdir() if p.name.startswith(".claret") or p.name == "Long Film.txt"]
    page, stop = one / "Box/Harbor Map.txt", threading.Event()

    def keep_saving():
        n = 0
        while not stop.is_set():
            n += 1
            page.write_text(f"save {n}")
            time.sleep(0.001)
    saver = threading.Thread(target=keep_saving)
    saver.start()
    s = go("~/Stickone/Bo", "~/Sticktwo")
    stop.set()
    saver.join()
    res["disks: a folder that is being changed stays where it is"] = says(s, "changed while it was being copied") and page.exists() and not (two / "Box").exists() and not [p for p in two.iterdir() if p.name.startswith(".claret")]
    stop.clear()

    def keep_saving_quietly():
        n = 0
        while not stop.is_set():
            n += 1
            page.write_text(f"{n:09d}" * 300)
            os.utime(page, (time.time() // 2 * 2,) * 2)
    saver = threading.Thread(target=keep_saving_quietly)
    saver.start()
    s = go("~/Stickone/Bo", "~/Sticktwo")
    stop.set()
    saver.join()
    res["disks: a change that keeps the size and the clock is noticed too"] = says(s, "changed while it was being copied") and page.exists() and not (two / "Box").exists()
    page.write_text("map" * 1000)
    go("~/Stickone/Bo", "~/Sticktwo")
    res["disks: a folder moves whole to another disk"] = (two / "Box/Harbor Map.txt").exists() and (two / "Box/Long Film.txt").stat().st_size == 9_000_000 and not (one / "Box").exists()
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("part", choices=["drag", "keys", "send", "disks", "heartbeat", "speed", "inside", "titles"])
    ap.add_argument("--shots", type=Path)
    ap.add_argument("--config", default="")
    a = ap.parse_args()
    tmp = Path(tempfile.mkdtemp(prefix="claret-moves", dir="/private/tmp"))
    home = tmp / "home"
    mounts = []
    try:
        build_probe(tmp / "probe.dylib")
        make_home(home, FILES)
        if a.part == "disks":
            for name, fs, size, ro in [("Stickone", "APFS", "60m", False), ("Sticktwo", "ExFAT", "60m", False), ("Sticksmall", "HFS+", "4m", False), ("Sticklocked", "HFS+", "4m", True)]:
                attach(tmp, name, fs, size, home / name, ro)
                mounts.append(home / name)
            (home / "Stickone/Box").mkdir()
            (home / "Stickone/Box/Harbor Map.txt").write_text("map" * 1000)
            (home / "Stickone/Box/Long Film.txt").write_bytes(os.urandom(9_000_000))
        c = Claret(tmp / "probe.dylib", home, f"hotkey\tnone\ncartridges\tsend,quit{',documents' if a.part == 'inside' else ''}\n{'resume_secs' + chr(9) + '2' + chr(10) if a.part == 'titles' else ''}{a.config}".replace("\\t", "\t").replace("\\n", "\n"))

        def shot(name):
            if a.shots:
                a.shots.mkdir(parents=True, exist_ok=True)
                c.do("shot", path=str((a.shots / f"{name}.png").resolve()))
        try:
            res = {"drag": lambda: dragging(c, home, shot), "keys": lambda: cmd_keys(c, shot), "send": lambda: sending(c, home, shot), "disks": lambda: disks(c, home), "heartbeat": lambda: heartbeat(c, tmp, a.shots), "speed": lambda: speed(c), "inside": lambda: found_inside(c, home, shot), "titles": lambda: titles(c, home)}[a.part]()
        finally:
            c.close()
    finally:
        for m in mounts:
            subprocess.run(["hdiutil", "detach", "-quiet", "-force", str(m)])
        if any(os.path.ismount(m) for m in mounts):
            raise SystemExit(f"A test disk is still attached under {tmp}")
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps(res, indent=1, ensure_ascii=False))
    if any(v is False for v in res.values()):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
