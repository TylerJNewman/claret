#!/usr/bin/env python3
import re, unittest
from pathlib import Path

from which_checks import CHECKS, EVERYTHING, JOBS, passed_in, pick, problems

APP = EVERYTHING - {"anydoc"}
WORKFLOW = (Path(__file__).resolve().parents[1] / ".github/workflows/ci.yml").read_text()


def pr(*files):
    return pick("pull_request", "refs/pull/1/merge", files, False)


def needs(picked, **results):
    outputs = {c: "true" if c in picked else "false" for c in CHECKS}
    jobs = {j: {"result": "success" if set(cs) & set(picked) else "skipped"} for j, cs in JOBS.items()}
    jobs["changes"] = {"result": "success", "outputs": outputs}
    for job, result in results.items():
        jobs[job.replace("_", "-")]["result"] = result
    return jobs


class Picking(unittest.TestCase):
    def test_pull_requests(self):
        for files, want in (
            (["README.md", "docs/demo.gif", "Casks/claret.rb"], set()),
            (["drop-ins/terminal/src/run.m"], {"terminal"}),
            (["drop-ins/browser/src/tabs.m", "README.md"], {"browser"}),
            (["Formula/anydoc.rb"], {"anydoc"}),
            (["blood/ui.blood"], APP),
            (["eval/cartridges/drop_in_check.m"], APP),
            (["docs/example-drop-in/count/run"], APP),
            (["docs/example-cartridge/count/notes.md"], APP),
            (["packaging/sign-app.sh"], APP),
            (["something-new/file"], APP),
            (["README.md", "blood/main.blood"], APP),
            (["install-app.sh", "README.md"], EVERYTHING),
            ([".github/workflows/ci.yml"], EVERYTHING),
            ([], EVERYTHING),
        ):
            with self.subTest(files=files):
                self.assertEqual(pr(*files), want)

    def test_only_main_reuses_a_pass(self):
        self.assertEqual(pick("push", "refs/heads/main", [], True), set())
        self.assertEqual(pick("push", "refs/heads/main", [], False), EVERYTHING)
        self.assertEqual(pick("push", "refs/tags/v1.0.0", [], True), EVERYTHING)

    def test_a_pass_must_be_ours_and_exact(self):
        ours = {"name": "passed-abc", "expired": False, "workflow_run": {"repository_id": 1, "head_repository_id": 1}}
        self.assertTrue(passed_in([ours], "abc"))
        self.assertFalse(passed_in([ours], "abd"))
        self.assertFalse(passed_in([{**ours, "expired": True}], "abc"))
        self.assertFalse(passed_in([{**ours, "workflow_run": {"repository_id": 1, "head_repository_id": 2}}], "abc"))
        self.assertFalse(passed_in([{**ours, "workflow_run": None}], "abc"))


class Passing(unittest.TestCase):
    def test_every_picked_job_must_pass(self):
        for picked in (set(), {"terminal"}, {"anydoc"}, APP, EVERYTHING):
            self.assertEqual(problems(needs(picked)), [])
        for result in ("failure", "cancelled", "skipped"):
            self.assertTrue(problems(needs(APP, panels=result)))
            self.assertTrue(problems(needs({"browser"}, drop_ins=result)))
        self.assertTrue(problems(needs(set(), changes="failure")))

    def test_a_missing_answer_is_not_a_pass(self):
        for missing in CHECKS:
            broken = needs(set())
            del broken["changes"]["outputs"][missing]
            self.assertTrue(problems(broken))

    def test_the_workflow_has_the_same_jobs(self):
        listed = re.search(r"needs: \[changes, (.*)\]", WORKFLOW).group(1).split(", ")
        defined = re.findall(r"(?m)^  ([\w-]+):\n(?:    .*\n)*?    runs-on:", WORKFLOW[WORKFLOW.index("jobs:"):])
        self.assertEqual(listed, list(JOBS))
        self.assertEqual(set(defined), {"changes", "check", *JOBS})


if __name__ == "__main__":
    unittest.main()
