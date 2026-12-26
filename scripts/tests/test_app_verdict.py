"""The required check of the app tests (#365): the final job of ci.yml, read from the file, case by case. A skipped
required check counts as passed on GitHub, so what matters is when the job is skipped. Run: python3 -m unittest discover
-s scripts/tests. Standard library only, so the workflow is read as text."""

import json
import pathlib
import re
import subprocess
import textwrap
import unittest

GITHUB = pathlib.Path(__file__).resolve().parents[2] / ".github"
CI = (GITHUB / "workflows" / "ci.yml").read_text(encoding="utf-8")


def job(name):
    return re.search(rf"^  {name}:\n(.*?)(?=^  \S|\Z)", CI, re.M | re.S).group(1)


def condition(name):
    return re.search(r"^    if: \$\{\{ (.*) \}\}$", job(name), re.M).group(1)


def runs(name, changes, app):
    """Whether the `if:` of a job is true, for the result and the `app` output of `changes`. Only the few forms these
    conditions use are translated; anything else raises."""
    expression = condition(name)
    always = "always()" in expression
    for old, new in (("always()", "True"), ("needs.changes.result", repr(changes)),
                     ("needs.changes.outputs.app", repr(app)), ("&&", "and")):
        expression = expression.replace(old, new)
    if not re.fullmatch(r"(?:True|'\w*' [!=]= '\w*')(?: and '\w*' [!=]= '\w*')*", expression):
        raise AssertionError(f"form not translated: {expression}")
    # Without a status function, GitHub adds success(): the job is skipped unless every job it needs succeeded.
    return bool(eval(expression)) and (always or changes == "success")  # noqa: S307 -- checked just above


def verdict(result):
    """Exit code of the final job's script for a result of the device jobs."""
    script = re.search(r"^        run: \|\n((?:          .*\n)+)", job("app"), re.M).group(1)
    return subprocess.run(["bash", "-e", "-c", textwrap.dedent(script)], env={"RESULT": result},
                          capture_output=True, check=False).returncode


class RequiredCheck(unittest.TestCase):
    def test_the_final_job_carries_the_name_the_ruleset_requires(self):
        name = re.search(r"^    name: (.+)$", job("app"), re.M).group(1)
        settings = json.loads((GITHUB / "repo-settings.json").read_text(encoding="utf-8"))
        required = [c["context"] for r in settings["rulesets"] for rule in r["rules"]
                    if rule["type"] == "required_status_checks" for c in rule["parameters"]["required_status_checks"]]
        self.assertIn(name, required)
        self.assertEqual(CI.count(f"name: {name}\n"), 1)

    def test_it_waits_for_both_jobs_and_reads_the_device_jobs(self):
        self.assertRegex(job("app"), r"(?m)^    needs: \[changes, app-tests\]$")
        self.assertRegex(job("app"), r"(?m)^          RESULT: \$\{\{ needs\.app-tests\.result \}\}$")

    def test_app_touched_it_runs_whatever_the_device_jobs_did(self):
        # `always()`: neither a failed nor a cancelled device job can skip it.
        self.assertTrue(condition("app").startswith("always() && "))
        self.assertTrue(runs("app", "success", "true"))
        self.assertTrue(runs("app-tests", "success", "true"))

    def test_draft_promotion_and_app_untouched_skip_everything(self):
        for changes, app in (("skipped", ""), ("success", "false")):
            with self.subTest(changes=changes, app=app):
                self.assertFalse(runs("app", changes, app))
                self.assertFalse(runs("app-tests", changes, app))

    def test_a_broken_gate_runs_it_and_it_is_red(self):
        # `changes` failed or was cancelled: the device jobs are skipped, the required check must not be.
        for changes in ("failure", "cancelled"):
            for app in ("", "true"):
                with self.subTest(changes=changes, app=app):
                    self.assertFalse(runs("app-tests", changes, app))
                    self.assertTrue(runs("app", changes, app))
        self.assertNotEqual(verdict("skipped"), 0)

    def test_a_failed_detection_runs_the_device_jobs(self):
        self.assertIn("app: ${{ steps.diff.outputs.app || 'true' }}", job("changes"))
        self.assertRegex(job("changes"), r"(?m)^        continue-on-error: true$")

    def test_only_success_is_green(self):
        self.assertEqual(verdict("success"), 0)
        for result in ("failure", "cancelled", "skipped", ""):
            with self.subTest(result=result):
                self.assertNotEqual(verdict(result), 0)


class DeviceJobs(unittest.TestCase):
    def test_one_device_does_not_cancel_the_other(self):
        self.assertRegex(job("app-tests"), r"(?m)^      fail-fast: false$")
        self.assertRegex(job("app-tests"), r"(?m)^        device: \[iPhone, iPad\]$")

    def test_each_device_has_its_own_artifact(self):
        self.assertRegex(job("app-tests"), r"(?m)^          name: AppTests-xcresult-\$\{\{ matrix\.device \}\}$")

    def test_each_device_counts_its_tests(self):
        self.assertIn('python3 scripts/xcresult-count.py "$json" --device "$DEVICE"', job("app-tests"))


if __name__ == "__main__":
    unittest.main()
