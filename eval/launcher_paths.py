import tempfile
from pathlib import Path

from goals import claret_probe as probe


def check_paths(c):
    def chord(code, char):
        return c.do("key", code=code, ch=char, mods=probe.CMD)

    def query(text):
        s = c.do("type", text=text)
        assert s["visible"] and not s["did"]
        return s

    assert not c.fresh()["owns_keyboard"]
    menu = c.do("send_click", row=0, x=60, right=True)
    assert not menu["owns_keyboard"] and not menu["did"]
    c.fresh()
    for words in ("rel check", "check rel"):
        hits = query(words)["rows"]
        assert hits[0]["name"] == "Release Checklist.md"
        assert sum(r["name"] == "Release Checklist.md" for r in hits) == 1
    assert query("re con")["rows"][0]["target"] == "reload config"
    assert query("hotkey")["rows"][0]["target"] == "change shortcut"
    for words, target in (("browse folders", "~/"), ("saved scripts", "!"), ("web search", "g "), ("search github", "gh ")):
        c.fresh()
        assert query(words)["rows"][0]["target"] == "help:" + target
        opened = c.key("return")
        assert opened["visible"] and not opened["did"]
        if target == "~/":
            assert "Documents" in [r["name"] for r in opened["rows"]]
        else:
            assert opened["query"] == target
    c.fresh()
    query("files only")
    assert "Files only" in c.key("return")["text"]
    assert not c.fresh()["owns_keyboard"]
    scoped = c.do("key", code=49, ch=" ")
    assert scoped["visible"] and not scoped["did"] and "Files only" in scoped["text"]
    assert scoped["query"] == ""
    assert "Clear search" not in scoped["text"] and scoped["hint"] == "File name"
    assert scoped["rows"] and all(r["kind"] in (2, 3) for r in scoped["rows"])
    c.fresh()
    legacy = query("> seed plan")
    assert legacy["query"] == "seed plan" and "Files only" in legacy["text"]
    assert legacy["rows"][0]["name"] == "Seed Plan.txt"
    assert "Documents" in chord(34, "i")["whole"]
    closed = c.key("esc")
    assert closed["query"] == "seed plan" and not closed["whole"]
    assert "Files only" in closed["text"] and not closed["did"]
    home = chord(11, "b")
    assert home["query"] == "" and not home["did"] and not home["owns_keyboard"]
    assert home["hint"] == "Filter this folder"
    assert "Documents" in [r["name"] for r in home["rows"]]
    assert chord(37, "l")["query"] == "~/"
    assert c.key("esc")["query"] == ""
    restored = c.key("esc")
    assert restored["query"] == "seed plan" and "Files only" in restored["text"]
    assert restored["rows"][0]["name"] == "Seed Plan.txt"
    mixed = chord(3, "f")
    assert mixed["query"] == restored["query"] and not mixed["did"]
    assert query("hotkey")["rows"][0]["target"] == "change shortcut"
    c.fresh()
    query("seed plan")
    help_page = c.do("key", code=44, ch="?", mods=probe.SHIFT | probe.CMD)
    choices = [r["name"] for r in help_page["rows"]]
    assert choices == [
        "Try a search", "Browse folders", "Search files only",
        "Change Claret’s shortcut", "Settings", "Web search and scripts",
    ]
    more = c.do("click", row=choices.index("Web search and scripts"))
    assert [r["name"] for r in more["rows"]] == ["Search Google", "Search GitHub", "Run a saved script"]
    assert not more["did"] and c.key("esc")["rows"] == help_page["rows"]
    settings = c.do("click", row=choices.index("Settings"))
    assert [r["target"] for r in settings["rows"]] == ["change look", "choose cartridges", "open config"]
    assert not settings["did"]
    assert c.key("esc")["rows"] == help_page["rows"]
    assert c.key("esc")["query"] == "seed plan"
    c.fresh()
    hits = query("help")["rows"]
    assert hits[0]["target"] == "show help" and any(r["name"] == "Help wanted.txt" for r in hits)
    assert c.do("key", code=44, ch="?", mods=probe.SHIFT | probe.CMD)["rows"] == help_page["rows"]
    assert c.key("esc")["query"] == "help"
    assert chord(3, "f")["query"] == "help"
    assert chord(3, "f")["rows"][0]["target"] == "show help"
    assert c.key("return")["rows"] == help_page["rows"]
    example = c.key("return")
    assert example["query"] == "Notes" and not example["did"]
    c.fresh()
    query("help")
    c.do("key", code=14, ch="e")
    assert c.do("key", code=15, ch="r")["rows"][0]["name"] == "Helper Cards.txt"
    for suffix in ("", "rep"):
        reports = Path(c.home) / ("Reports" + suffix)
        reports.mkdir()
        for i in range(257):
            (reports / f"Report {i:03}.txt").touch()
        c.fresh()
        first = query(f"~/{reports.name}/{suffix}")["rows"]
        assert first[0]["name"] == "Report 000.txt"
        last = c.key("up")
        assert last["rows"][last["selected"]]["name"] == "Report 256.txt"
        assert c.key("down")["rows"] == first
        c.key("up")
        assert c.key("return")["did"] == ["open_path:" + str(reports / "Report 256.txt")]
    c.fresh()
    query("seed plan")
    files = chord(3, "f")
    assert files["query"].endswith("seed plan")
    assert files["rows"][0]["name"] == "Seed Plan.txt"
    assert all(r["kind"] in (2, 3) for r in files["rows"])
    assert "Files only" in files["text"] and "⌘K" in " ".join(files["text"])
    assert chord(3, "f")["query"] == "seed plan"
    garden = Path(c.home) / "Documents/Garden"
    contents = [str(garden / "Sage"), str(garden / "Seed Plan.txt")]

    def browse(direction):
        s = c.key(direction, probe.CMD)
        assert s["visible"] and not s["did"]
        return [r["target"] for r in s["rows"]]

    def go_to_folder():
        return c.do("key", code=5, ch="G", mods=probe.CMD | probe.SHIFT)

    c.do("repeat", on=True)
    assert go_to_folder()["query"] == "seed plan"
    c.do("repeat", on=False)
    address = go_to_folder()
    assert address["query"] == "~/" and not address["did"] and not address["owns_keyboard"]
    assert "Documents" in [r["name"] for r in address["rows"]]
    assert query("~/Documents/Gar")["rows"][0]["name"] == "Garden"
    assert [r["target"] for r in c.key("return")["rows"]] == contents
    assert c.do("key", code=1, ch="s")["query"] == "s"
    assert go_to_folder()["query"] == "~/Documents/Garden/s"
    assert c.key("esc")["query"] == "s"
    assert c.key("esc")["query"] == "seed plan"
    assert browse("up") == contents
    entered = c.do("key", code=124, ch="\uf703")
    assert [r["target"] for r in entered["rows"]] == [str(garden / "Sage/Guide.txt")] and not entered["did"]
    parent = c.do("key", code=123, ch="\uf702")
    assert [r["target"] for r in parent["rows"]] == contents and not parent["did"]
    assert c.key("tab")["rows"] == entered["rows"]
    assert c.key("tab", probe.SHIFT)["rows"] == parent["rows"]
    c.do("key", code=1, ch="s")
    c.do("key", code=0, ch="a")
    filtered = c.do("key", code=5, ch="g")
    assert filtered["query"] == "sag"
    for code, key in [(123, "\uf702"), (124, "\uf703")]:
        moved = c.do("key", code=code, ch=key)
        assert moved["query"] == "sag" and moved["rows"] == filtered["rows"] and not moved["did"]
    assert [r["target"] for r in filtered["rows"]] == [str(garden / "Sage")]
    assert browse("down") == [str(garden / "Sage/Guide.txt")]
    entered = chord(6, "z")
    assert not entered["query"] and entered["rows"][0]["target"] == str(garden / "Sage/Guide.txt")
    assert browse("up") == contents
    assert c.key("esc")["query"] == "seed plan"
    c.do("repeat", on=True)
    assert c.key("esc")["query"] == "seed plan"
    c.do("repeat", on=False)
    assert not c.key("esc")["query"]
    restored = chord(6, "z")
    assert restored["query"] == "seed plan" and restored["rows"][0]["target"] == contents[1]
    assert not c.do("key", code=6, ch="Z", mods=probe.CMD | probe.SHIFT)["query"]
    assert chord(6, "z")["rows"] == restored["rows"]
    assert c.key("return")["did"] == ["open_path:" + contents[1]]
    c.fresh()
    query("seed plan")
    apps = chord(31, "o")
    assert apps["rows"] and all(r["kind"] == 0 for r in apps["rows"])
    assert c.key("esc")["query"] == "seed plan"
    menu = c.key("k", probe.CMD)
    assert [r["target"] for r in menu["rows"][:3]] == ["act:open", "act:reveal", "act:openwith"]
    assert any(r["name"] == "Quick Look" and r["target"] == "act:quicklook" for r in menu["rows"])
    assert c.key("return")["did"] == ["open_path:" + str(garden / "Seed Plan.txt")]
    c.fresh()
    query("seed plan")
    c.key("k", probe.CMD)
    c.key("down")
    assert c.key("return")["did"] == ["reveal_path:" + str(garden / "Seed Plan.txt")]
    c.fresh()
    query("seed plan")
    menu = c.key("k", probe.CMD)
    assert "⌘O" in " ".join(menu["text"])
    c.key("down")
    assert chord(31, "o")["rows"] == apps["rows"]
    assert c.key("esc")["query"] == "seed plan"
    miss = query("qzxvkw")
    assert not miss["rows"] and not miss["did"]
    assert "Clear search" in miss["text"]
    assert "Search for “qzxvkw” in Finder" in " ".join(miss["text"])
    assert c.key("return")["did"] == ["search_finder:qzxvkw"]
    c.fresh()

    for keyword in ("g", "gh"):
        query(keyword)
        s = c.key("tab")
        assert s["query"] == keyword + " " and not s["did"]
        assert not c.key("return")["did"]
    query("café & c++")
    s = chord(5, "g")
    assert s["rows"][0]["name"] == "Search Google" and not s["did"]
    assert c.key("return")["did"] == ["open_url:https://www.google.com/search?q=caf%C3%A9%20%26%20c%2B%2B"]
    c.fresh()
    query("gh a/b#3")
    assert c.key("return")["did"] == ["open_url:https://github.com/search?q=a%2Fb%233"]
    c.fresh()
    query("g " + "a" * 4200)
    assert not c.key("return")["did"]

    s = query("!")
    assert [r["name"] for r in s["rows"]] == ["Build site", "Build"]
    assert c.key("down")["selected"] == 1
    after = c.do("answer", name="documents", text="late")
    launched = c.key("return")["did"]
    assert launched == ["run_shell_cmd:printf exact"], launched
    assert after["selected"] == 1
    c.fresh()
    query("!build; printf extra")
    assert not c.key("return")["did"]
    query("!build")
    assert c.do("burst", n=5)["did"] == ["run_shell_cmd:printf exact"]
    c.fresh()
    assert query("!site")["rows"][0]["name"] == "Build site"
    assert not c.do("mark", text="!build")["did"]
    confirmed = c.key("return")
    assert confirmed["visible"] and not confirmed["did"]
    assert confirmed["query"] == "!build" and confirmed["rows"][0]["name"] == "Build"
    assert c.key("return")["did"] == ["run_shell_cmd:printf exact"]
    c.fresh()
    query("!site")
    c.key("k", probe.CMD)
    config = Path(c.home) / ".config/claret/config.tsv"
    config.write_text("hotkey\tnone\ncmd\tBuild site\tshell\tprintf changed\n")
    s = c.key("return")
    assert s["visible"] and not s["did"] and "script changed" in " ".join(s["text"])
    assert "script changed" in " ".join(c.do(wait=.3)["text"])
    for replacement in ("cmd\tBuild site\tshell\tprintf different\n", ""):
        assert query("!site")["rows"][0]["name"] == "Build site"
        config.write_text(replacement)
        c.do(wait=.35)
        s = c.key("return")
        assert s["visible"] and not s["did"] and "script changed" in " ".join(s["text"])
    assert query("!")["rows"][0]["name"] == "Add a script in Edit Config"


def run(dylib, home):
    probe.make_home(home, [
        ("Documents/Garden/Seed Plan.txt", 0), ("Documents/Garden/Sage/Guide.txt", 0),
        ("Documents/Release Checklist.md", 1), ("Documents/Re Con Notes.txt", 1), ("Documents/Hotkey.txt", 1),
        ("Documents/Help wanted.txt", 0), ("Documents/Helper Cards.txt", 1),
    ])
    config = ("hotkey\tnone\nwidth\t480\ncmd\tBuild site\tshell\tprintf site\n"
              "cmd\tBuild\tshell\tprintf exact\ncmd\tBuild link\topen\thttps://example.org\n")
    c = probe.Claret(dylib, home, config)
    try:
        check_paths(c)
    finally:
        c.close()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as folder:
        probe_path = Path(folder) / "probe.dylib"
        probe.build_probe(probe_path)
        run(probe_path, Path(folder) / "home")
    print("Launcher paths passed")
