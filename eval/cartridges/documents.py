#!/usr/bin/env python3
import argparse, json, math, os, shutil, subprocess, sys, tempfile, time, zipfile
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parent / "goals"))
from claret_probe import CMD, Claret, build_probe

W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
WORDS = "ledger harbor violet timber quarterly margin orchard signal copper meadow invoice northern packet lantern review summit budget carbon".split()


def docx(path, paragraphs, age):
    path.parent.mkdir(parents=True, exist_ok=True)
    body = "".join(f"<w:p><w:r><w:t>{p}</w:t></w:r></w:p>" for p in paragraphs)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("[Content_Types].xml", '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>')
        z.writestr("_rels/.rels", '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="r1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>')
        z.writestr("word/document.xml", f'<?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="{W}"><w:body>{body}</w:body></w:document>')
    os.utime(path, (time.time() - age * 86400,) * 2)


def pdf(path, text, age):
    path.parent.mkdir(parents=True, exist_ok=True)
    src = path.with_suffix(".txt")
    src.write_text(text)
    path.write_bytes(subprocess.run(["cupsfilter", str(src)], capture_output=True, check=True).stdout)
    src.unlink()
    os.utime(path, (time.time() - age * 86400,) * 2)


def filler(i, n):
    return [" ".join(WORDS[(i * 7 + j * 5 + k * k) % len(WORDS)] for k in range(60)) + "." for j in range(n)]


def docs_in(s):
    return [Path(r["target"]).name for r in s["rows"] if r["kind"] == 2]


def memory_mb(pid):
    out = subprocess.check_output(["footprint", "-p", str(pid), "-f", "bytes"], text=True)
    return round(int(out.split("Footprint:")[1].split()[0]) / 1e6, 1)


def cpu_secs(pid):
    t = subprocess.check_output(["ps", "-o", "time=", "-p", str(pid)], text=True).strip().split(":")
    return sum(float(x) * 60 ** i for i, x in enumerate(reversed(t)))


def wait_for(c, q, ok, secs=20):
    c.fresh()
    s = c.do("type", text=q)
    end = time.time() + secs
    while not ok(s) and time.time() < end:
        s = c.do(wait=0.1)
    return s


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--anydoc", type=Path, required=True)
    ap.add_argument("--samples", type=Path)
    ap.add_argument("--many", type=int, default=500)
    ap.add_argument("--shots", type=Path)
    a = ap.parse_args()
    tmp = Path(tempfile.mkdtemp(prefix="claret-docs", dir="/private/tmp"))
    home, res, seen = tmp / "home", {}, {}
    docs = home / "Documents"
    store = home / ".local/state/claret/documents"

    def shot(c, name):
        if a.shots:
            a.shots.mkdir(parents=True, exist_ok=True)
            c.do("shot", path=str((a.shots / f"{name}.png").resolve()))

    try:
        build_probe(tmp / "probe.dylib")
        (home / ".local/bin").mkdir(parents=True)
        (home / ".local/bin/anydoc").symlink_to(a.anydoc.resolve())
        pdf(docs / "Leases/Harbour Street.pdf", "Lease agreement\n\nThe tenant pays a deposit of 2,400 dollars.\nPayment is due net 30 from the date of receipt.\n", 3)
        docx(docs / "Terms 2026.docx", ["Our standard terms.", "Payment is due net 30.", "Résumé reviews are free of charge."], 1)
        docx(docs / "Old terms.docx", ["Payment is due net 30."], 300)
        docx(docs / "Partial.docx", ["The network has 30 nodes."], 0)
        (docs / "Broken.pdf").write_bytes(b"%PDF-1.4 nothing here")
        if a.samples:
            for kind in ("pdf", "pptx", "xlsx", "ppt", "xls", "odt", "rtf", "epub"):
                for f in sorted((a.samples / kind).iterdir()):
                    (docs / "Samples").mkdir(exist_ok=True)
                    shutil.copy2(f, docs / "Samples" / f.name)
        for i in range(a.many):
            docx(docs / f"Archive/Report {i:04}.docx", filler(i, 40), 400 + i)
        docx(home / "Downloads/Left out.docx", ["This folder is not on the list."], 1)
        count = sum(1 for p in docs.rglob("*") if p.is_file())

        c = Claret(tmp / "probe.dylib", home, "hotkey\tnone\ndefault_folders\toff\nfolder\t~/Documents\ncartridges\tsend\n")
        try:
            c.fresh()
            c.do("type", text="inside net 30")
            res["off: nothing is read or kept"] = not store.exists() and docs_in(c.do()) == []
            before = memory_mb(c.p.pid)
            began = time.time()
            c.fresh()
            c.do("type", text="cartridges")
            listed = c.key("return")["rows"]
            for _ in range([r["name"] for r in listed].index("Search Inside Documents")):
                c.key("down")
            c.key("return")
            s = wait_for(c, "inside", lambda s: any(f"{count} documents" in t for t in s["text"]), 180)
            seen["seconds to read all"] = round(time.time() - began, 1)
            seen["documents"] = count
            res["reads every document, and says how many it could not"] = any(f"{count} documents" in t and "could not be read" in t for t in s["text"])
            shot(c, "inside")
            s = wait_for(c, "inside net 30", lambda s: len(docs_in(s)) > 0)
            shot(c, "inside-net-30")
            res["finds a phrase in PDF and Word files, newest first"] = docs_in(s)[:3] == ["Terms 2026.docx", "Harbour Street.pdf", "Old terms.docx"]
            res["matches from the start of words only"] = "Partial.docx" not in docs_in(s)[:3]
            res["shows the words it found"] = any("due net 30" in t for t in s["text"])
            res["accents do not matter"] = docs_in(wait_for(c, "inside resume", lambda s: len(docs_in(s)) > 0)) == ["Terms 2026.docx"]
            s = wait_for(c, "inside zebra", lambda s: any("No document has" in t for t in s["text"]), 5)
            shot(c, "inside-nothing")
            res["says so when nothing matches"] = any("No document has" in t for t in s["text"])
            s = wait_for(c, "inside broken", lambda s: len(docs_in(s)) > 0)
            res["a file it cannot read is found by name, with the reason"] = docs_in(s) == ["Broken.pdf"] and any("Only the name was searched" in t for t in s["text"])
            wait_for(c, "inside deposit", lambda s: len(docs_in(s)) > 0)
            s = c.key("return")
            res["Return opens the document"] = s["did"] == [f"open_path:{docs}/Leases/Harbour Street.pdf"]
            wait_for(c, "inside net", lambda s: docs_in(s)[:1] == ["Partial.docx"])
            s = c.do("type", text="inside net due")
            end = time.time() + 5
            while docs_in(s)[:1] != ["Terms 2026.docx"] and time.time() < end:
                s = c.do(wait=0.1)
            s = c.key("return")
            res["Return opens the first result after more words are typed"] = s["did"] == [f"open_path:{docs}/Terms 2026.docx"]
            wait_for(c, "inside quarterly", lambda s: len(docs_in(s)) > 0)
            shot(c, "inside-long")
            wait_for(c, "inside deposit", lambda s: len(docs_in(s)) > 0)
            s = c.key("k", CMD)
            shot(c, "inside-actions")
            res["Command K lists what files can do"] = any("Quick Look" in t or "Preview" in t for t in s["text"])
            s = wait_for(c, "markdown deposit", lambda s: any(r["name"] == "Harbour Street.pdf" for r in s["rows"]))
            shot(c, "markdown")
            c.key("return")
            time.sleep(1)
            res["markdown copies the document"] = "deposit of 2,400 dollars" in c.do()["pasteboard"]
            wait_for(c, "markdown broken", lambda s: any(r["name"] == "Broken.pdf" for r in s["rows"]))
            c.key("return")
            time.sleep(1)
            s = c.do()
            shot(c, "markdown-failed")
            res["a copy that fails says so"] = s["visible"] and any("was not copied" in t for t in s["text"]) and not any("Harbour" in t for t in s["text"])

            wait_for(c, "inside deposit", lambda s: len(docs_in(s)) > 0)
            s = c.key("k", CMD)
            for _ in range([r["name"] for r in s["rows"]].index("Send to…")):
                c.key("down")
            c.key("return")
            s = c.do("type", text="archive")
            moving = s["rows"][0]["name"] == "Move to Archive"
            c.key("return")
            time.sleep(3)
            s = wait_for(c, "inside deposit", lambda s: any("/Archive/" in r["target"] for r in s["rows"]), 5)
            shot(c, "inside-after-send")
            res["after Send to, the same words find the document in its new place"] = moving and [r["target"] for r in s["rows"]] == [f"{docs}/Archive/Harbour Street.pdf"]

            config = home / ".config/claret/config.tsv"
            good = config.read_bytes()
            kept = {p.name for p in store.iterdir()}
            for name, bad in [("unreadable", good + b"placeholder\t\xe9\n"), ("emptied", b""), ("missing", None)]:
                config.write_bytes(bad) if bad is not None else config.unlink()
                time.sleep(1)
                c.fresh()
                s = c.do("type", text="undo")
                time.sleep(2)
                c.fresh()
                time.sleep(1)
                res[f"{name} settings do not add folders that were left out"] = {p.name for p in store.iterdir()} == kept
                res[f"{name} settings keep the documents and the undo"] = store.exists() and any(r["name"].startswith("Put Harbour") for r in s["rows"])
                config.write_bytes(good)
                time.sleep(0.5)

            typed = []
            for q in ["inside quarterly", "inside harbor margin", "inside net 30", "inside carbon budget review", "inside lantern"] * 4:
                c.fresh()
                typed.append(c.do("type", text=q)["type_ms"])
            seen["type_p95_ms"] = round(sorted(typed)[math.ceil(0.95 * len(typed)) - 1], 1)
            found = []
            for q in ["quarterly", "harbor margin", "carbon budget review", "lantern", "zebra"]:
                c.fresh()
                c.do("type", text="inside x" + q)
                t = time.time()
                s = c.do("type", text="inside " + q, wait=0)
                while not (docs_in(s) or any("No document has" in x for x in s["text"])) and time.time() - t < 5:
                    s = c.do(wait=0)
                found.append((time.time() - t) * 1000)
            seen["results_worst_ms"] = round(max(found), 1)
            c.fresh()
            c.key("esc")
            time.sleep(3)
            seen["memory_mb"] = {"off": before, "on": memory_mb(c.p.pid)}
            began = cpu_secs(c.p.pid)
            time.sleep(10)
            seen["idle_cpu_pct"] = round((cpu_secs(c.p.pid) - began) * 10, 2)
            seen["kept_mb"] = round(sum(p.stat().st_size for p in store.iterdir()) / 1e6, 1)
            res["what it keeps is private"] = store.stat().st_mode & 0o777 == 0o700 and all(p.stat().st_mode & 0o777 == 0o600 for p in store.iterdir())
            res["the copies stay out of the usage history"] = not any("Harbour" in p.read_text(errors="ignore") for p in store.parent.glob("*.tsv"))
            c.do("open")
            (home / ".config/claret/config.tsv").write_text("hotkey\tnone\ncartridges\tnone\n")
            time.sleep(2)
            res["turning it off deletes what it kept"] = not store.exists()
        finally:
            c.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps({"jobs": res, "measured": seen}, indent=1, ensure_ascii=False))
    sys.exit(0 if all(res.values()) else 1)


if __name__ == "__main__":
    main()
