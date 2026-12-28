#!/usr/bin/env python3
import argparse, json, os, re, shutil, subprocess, sys, tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check import HERE, MAC, check, seconds

CARTRIDGES = Path.home() / ".config/claret/cartridges"
DRAFTS = Path.home() / ".local/state/claret-maker"
FILES = ("card", "run", "limits.sb", "main.py", "plan.json")
ROUNDS = 3
SEEN = 4

LIMITS = """The program runs in a macOS sandbox. It is Python 3.9 with only the standard library, one file, main.py.
It cannot use the internet, read or change the person's files, start other programs, see other apps, or remember anything after it stops. It gets what the person types and the current time, and answers with rows.
On Return a row can only copy text ("copy"), open an https:// link in the browser ("open"), or put words in the search field ("type").
"""

PLAN = LIMITS + """
Claret is a small Mac launcher. The person typed a request for a new cartridge. Decide what it should do, before anyone writes it.
- possible: false if the request needs anything the program cannot do. Say in why, in one plain sentence, what is missing. Never plan a weaker imitation, such as made-up or out-of-date facts.
- name: 1 to 3 words. about: one line under 60 characters that says what to type.
- folder: small letters, digits, _ or -, starting with a letter.
- examples: exactly 8. Each has type (what the person types), now (the UTC time, such as 2026-07-15T12:00:00Z), shows (1 to 3 short pieces of text the first row's name or detail must contain) and return (what Return does: copy, open or type). Vary them: usual cases first, then different wording, then hard cases. Work each answer out with care, because the program is judged by them. They must not depend on the Mac's own time zone or language, and shows must not depend on formatting the request leaves open.
- quiet: 8 searches that look close but must give no rows, such as app names, file names and ordinary words. People use Claret to find apps and files, so the cartridge must stay quiet unless it was clearly asked for.
Put empty text and empty lists where possible is false. Write for the person, in plain words."""

CODE = LIMITS + """
Write main.py for the cartridge described below. Follow this contract:

{contract}

Use only the row fields name, detail, icon, place, copy, open and type. The program must keep running on any input. Cover the whole request, not only the examples: it is also tested with examples you have not seen, with hundreds of ordinary searches that must give no rows, and with every beginning of each example. Write clear code without comments."""

TEXT = {"type": "string"}
TEXTS = {"type": "array", "items": TEXT}


def shape(**fields):
    return {"type": "object", "properties": fields, "required": list(fields), "additionalProperties": False}


EXAMPLE = shape(type=TEXT, now=TEXT, shows=TEXTS, **{"return": {"type": "string", "enum": ["copy", "open", "type"]}})
PLAN_SHAPE = shape(possible={"type": "boolean"}, why=TEXT, name=TEXT, about=TEXT, folder=TEXT, examples={"type": "array", "items": EXAMPLE}, quiet=TEXTS)


def ask(system, prompt, answer_shape):
    command = ["claude", "-p", "--safe-mode", "--tools", "", "--strict-mcp-config", "--no-session-persistence",
               "--output-format", "json", "--json-schema", json.dumps(answer_shape), "--system-prompt", system]
    with tempfile.TemporaryDirectory() as empty:
        done = subprocess.run(command, input=prompt, capture_output=True, text=True, cwd=empty, timeout=900)
    try:
        said = json.loads(done.stdout)
    except ValueError:
        sys.exit("Claude did not answer. " + (done.stderr or done.stdout)[-500:])
    if said.get("is_error") or not isinstance(said.get("structured_output"), dict):
        sys.exit("Claude did not answer. " + str(said.get("result"))[-500:])
    return said["structured_output"]


def bad_plan(plan):
    if not re.fullmatch(r"[a-z][a-z0-9_-]{0,31}", plan["folder"]):
        return "folder has a name that is not allowed"
    if any(not t.strip() or len(t) > 60 or not t.isprintable() for t in (plan["name"], plan["about"])):
        return "name and about have to be one line of 1 to 60 characters"
    if len(plan["examples"]) != 8 or len(plan["quiet"]) < 5:
        return "there have to be 8 examples and at least 5 quiet searches"
    for e in plan["examples"]:
        if not e["type"].strip() or len(e["type"]) > 200 or not e["type"].isprintable() or not any(s.strip() for s in e["shows"]):
            return "an example needs one line to type and something to show"
        try:
            seconds(e["now"])
        except ValueError:
            return "now has to look like 2026-07-15T12:00:00Z"
    return None


def contract():
    doc = (HERE.parent / "docs/cartridges.md").read_text()
    return doc[doc.index("Claret starts `run` once"):doc.index("### What keeps drop-ins safe")]


def write(plan, code):
    draft = DRAFTS / plan["folder"]
    shutil.rmtree(draft, ignore_errors=True)
    draft.mkdir(parents=True, mode=0o700)
    (draft / "card").write_text(f"{plan['name']}\n{plan['about']}\n")
    (draft / "plan.json").write_text(json.dumps(plan, indent=1, ensure_ascii=False) + "\n")
    (draft / "main.py").write_text(code)
    for name in ("run", "limits.sb"):
        shutil.copy(HERE / name, draft / name)
    return draft


def make(request, limits):
    print("This usually takes 3 to 7 minutes. Working out what it should do…", flush=True)
    plan = ask(PLAN, request, PLAN_SHAPE)
    if not plan["possible"]:
        sys.exit("This can't be made yet: " + plan["why"])
    wrong = bad_plan(plan)
    if wrong:
        sys.exit("The plan was not usable: " + wrong)
    plan["request"] = request
    told = {k: plan[k] for k in ("request", "name", "about", "quiet")} | {"examples": plan["examples"][:SEEN]}
    prompt = json.dumps(told, indent=1, ensure_ascii=False)
    more = ""
    for turn in range(1, ROUNDS + 1):
        print(f"Writing it, try {turn} of {ROUNDS}…", flush=True)
        code = ask(CODE.format(contract=contract()), prompt + more, shape(main_py=TEXT))["main_py"]
        draft = write(plan, code)
        print("Testing it…", flush=True)
        result = check(draft, plan, limits)
        if not result["problems"]:
            return draft
        print("  " + "\n  ".join(result["problems"][:5]), flush=True)
        more = "\n\nYour last main.py:\n" + code + "\n\nWhat went wrong:\n" + "\n".join(result["problems"][:10])
    sys.exit(f"It did not pass its tests in {ROUNDS} tries, so nothing was added. The last try is in {draft}")


def add(draft, limits):
    files = {name: (draft / name).read_bytes() for name in FILES}
    plan = json.loads(files["plan.json"])
    wrong = bad_plan(plan)
    if wrong:
        sys.exit("The plan was not usable: " + wrong)
    with tempfile.TemporaryDirectory() as tmp:
        copy = Path(os.path.realpath(tmp)) / plan["folder"]
        put(copy, files)
        result = check(copy, plan, limits)
    if result["problems"]:
        sys.exit("It did not pass its tests, so it was not added:\n  " + "\n  ".join(result["problems"]))
    home = CARTRIDGES / plan["folder"]
    print(f"\n{plan['name']}: {plan['about']}\nYou asked for: {plan['request']}\n\nWhat it does:")
    for e in result["examples"]:
        row = e["row"]
        act = next(a for a in ("copy", "open", "type") if row.get(a))
        print(f"  {e['type']}\n    {row['name']}  {row.get('detail', '')}\n    Return: {act} {row[act]}")
    print("\nIt sees what you type in Claret while it is on. It can't use the internet, your files or other programs." if limits else "\nIts limits were NOT tested, because this is not a Mac.")
    print(f"The code: {draft / 'main.py'}")
    if home.exists():
        sys.exit(f"\nYou already have a cartridge in {home}. Move it away first.")
    if not sys.stdin.isatty():
        sys.exit(f"\nNot added. To add it, run: python3 {Path(__file__).resolve()} --add {draft}")
    if input("\nType yes to add it to Claret: ").strip().lower() != "yes":
        sys.exit("Not added.")
    put(home, files)
    print("Added, switched off. In Claret, type cartridges and turn it on.")


def put(folder, files):
    folder.mkdir(parents=True)
    for name, data in files.items():
        (folder / name).write_bytes(data)
    (folder / "run").chmod(0o755)


def main():
    p = argparse.ArgumentParser(description="Make a Claret cartridge by asking for it.")
    p.add_argument("request", nargs="?", help="what it should do, in your own words")
    p.add_argument("--add", type=Path, metavar="FOLDER", help="test, show and add one that was already made")
    p.add_argument("--no-limits", action="store_true", help="for trying the maker on a computer that is not a Mac")
    a = p.parse_args()
    if bool(a.request) == bool(a.add):
        p.error("say what to make, or use --add")
    if a.no_limits and MAC:
        p.error("--no-limits is not for a Mac")
    if not MAC and not a.no_limits:
        p.error("this needs a Mac, because the limits are macOS's")
    add(a.add.resolve() if a.add else make(a.request, not a.no_limits), not a.no_limits)


if __name__ == "__main__":
    main()
