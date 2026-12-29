import json, sqlite3, time
from pathlib import Path

SUPPORT = "Library/Application Support"


def history(path, pages, keep=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(path)
    db.execute("CREATE TABLE urls (id INTEGER PRIMARY KEY AUTOINCREMENT, url LONGVARCHAR, title LONGVARCHAR, visit_count INTEGER DEFAULT 0 NOT NULL, typed_count INTEGER DEFAULT 0 NOT NULL, last_visit_time INTEGER NOT NULL, hidden INTEGER DEFAULT 0 NOT NULL)")
    now = time.time()
    db.executemany("INSERT INTO urls (url, title, visit_count, last_visit_time, hidden) VALUES (?, ?, ?, ?, ?)",
                   [(url, title, visits, int((now - days * 86400 + 11644473600) * 1000000), hidden) for url, title, visits, days, hidden in pages])
    db.commit()
    if keep:
        return db
    db.close()


def bookmarks(path, pages, folder="Work"):
    path.parent.mkdir(parents=True, exist_ok=True)
    links = [{"type": "url", "name": name, "url": url} for name, url in pages]
    path.write_text(json.dumps({"checksum": "x", "version": 1, "roots": {
        "bookmark_bar": {"type": "folder", "name": "Bookmarks bar", "children": links[:1] + [{"type": "folder", "name": folder, "children": links[1:]}]},
        "other": {"type": "folder", "name": "Other bookmarks", "children": []}, "synced": {"type": "folder", "name": "Mobile", "children": []}}}))


def fill(home):
    chrome = Path(home) / SUPPORT / "Google/Chrome"
    bookmarks(chrome / "Default/Bookmarks", [("Garden planner", "https://garden.example/plan"), ("Garden shop", "https://shop.example/garden"), ("Run code", "javascript:alert('garden')")])
    bookmarks(chrome / "Profile 1/AccountBookmarks", [("Work garden", "https://work.example/garden")])
    bookmarks(chrome / "System Profile/Bookmarks", [("System garden", "https://system.example/garden")])
    history(chrome / "Default/History", [("https://shop.example/garden", "Garden shop", 60, 0, 0), ("https://seeds.example/", "Garden seeds", 3, 5, 0), ("https://frame.example/", "Garden frame", 9, 0, 1), (None, None, 1, 0, 0)])
    history(Path(home) / SUPPORT / "Thorium/Default/History", [("https://thorium.example/garden", "Garden in Thorium", 4, 1, 0)])
    (Path(home) / "tabs").write_text("9 1 11\tMy garden\thttps://garden.example/mine\n9 1 12\tTrain times\thttps://trains.example/\n9 1 gone\tLost tab\thttps://lost.example/\n")
