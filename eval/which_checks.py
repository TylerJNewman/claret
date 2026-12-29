#!/usr/bin/env python3
import json, os, subprocess, sys

CHECKS = ("app", "terminal", "browser", "anydoc")
JOBS = {
    "core": ("app",),
    "panels": ("app",),
    "cartridges": ("app",),
    "capture-and-anydoc": ("app", "anydoc"),
    "drop-ins": ("terminal", "browser"),
}
EVERYTHING = frozenset(CHECKS)
NO_CHECK = ("Casks/", "docs/")
NO_CHECK_FILES = ("LICENSE", "cask_renames.json")


def checks_for(path):
    if path == "install-app.sh" or path.startswith(".github/"):
        return EVERYTHING
    if path.startswith("docs/example-"):
        return EVERYTHING - {"anydoc"}
    if path.endswith(".md") or path.startswith(NO_CHECK) or path in NO_CHECK_FILES:
        return frozenset()
    if path.startswith(("Formula/", "packaging/anydoc/")):
        return frozenset({"anydoc"})
    for name in ("terminal", "browser"):
        if path.startswith(f"drop-ins/{name}/"):
            return frozenset({name})
    return EVERYTHING - {"anydoc"}


def pick(event, ref, files, already_passed):
    if event == "pull_request":
        return frozenset().union(*map(checks_for, files)) if files else EVERYTHING
    if event == "push" and ref == "refs/heads/main" and already_passed:
        return frozenset()
    return EVERYTHING


def passed_in(artifacts, tree):
    for a in artifacts:
        run = a.get("workflow_run") or {}
        ours = run.get("repository_id") is not None and run.get("repository_id") == run.get("head_repository_id")
        if a.get("name") == f"passed-{tree}" and ours and not a.get("expired"):
            return True
    return False


def problems(needs):
    found = []
    picked = needs["changes"].get("outputs") or {}
    if needs["changes"]["result"] != "success":
        found.append(f"changes: {needs['changes']['result']}")
    found += [f"{c}: no answer" for c in CHECKS if picked.get(c) not in ("true", "false")]
    for job, checks in JOBS.items():
        wanted = any(picked.get(c) == "true" for c in checks)
        result = needs[job]["result"]
        if result != ("success" if wanted else "skipped"):
            found.append(f"{job}: {result}, {'picked' if wanted else 'not picked'}")
    return found


def run(*command):
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout


def main():
    if "--passed" in sys.argv:
        found = problems(json.loads(os.environ["NEEDS"]))
        print("\n".join(found) or "Every picked check passed.")
        return 1 if found else 0
    event, ref = os.environ["GITHUB_EVENT_NAME"], os.environ["GITHUB_REF"]
    tree = run("git", "rev-parse", "HEAD^{tree}").strip()
    files, already = [], False
    if event == "pull_request":
        files = run("git", "diff", "--no-renames", "--name-only", "-z", "HEAD^1", "HEAD").split("\0")[:-1]
    elif event == "push" and ref == "refs/heads/main":
        try:
            path = f"repos/{os.environ['GITHUB_REPOSITORY']}/actions/artifacts?per_page=100&name=passed-{tree}"
            already = passed_in(json.loads(run("gh", "api", path))["artifacts"], tree)
        except (subprocess.CalledProcessError, ValueError, KeyError) as error:
            print(f"Could not look for an earlier pass, so everything runs: {error}", file=sys.stderr)
    picked = pick(event, ref, files, already)
    for check in CHECKS:
        print(f"{check}={'true' if check in picked else 'false'}")
    print(f"tree={tree}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
