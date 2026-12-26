"""The required check of the app tests (#365): the final job of ci.yml, read from the file, case by case. A skipped
required check counts as passed on GitHub, so what matters is when the job is skipped. Run: python3 -m unittest discover
-s scripts/tests. Standard library only, so the workflow is read as text."""

import importlib.util
import itertools
import json
import pathlib
import re
import subprocess
import textwrap
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
GITHUB = ROOT / ".github"
DEVICES = {"iPhone": "app-tests-iphone", "iPad": "app-tests-ipad"}
CI = (GITHUB / "workflows" / "ci.yml").read_text(encoding="utf-8")


def job(name, text=CI):
    return re.search(rf"^  {name}:\n(.*?)(?=^  \S|\Z)", text, re.M | re.S).group(1)


def step(name):
    """A step of the device jobs (the iPad job repeats the iPhone's, checked below)."""
    return re.search(rf"^      - name: {name}\n((?:        .*\n|      #.*\n)+)", job("app-tests-iphone"), re.M).group(1)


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


def verdict(iphone, ipad):
    """Exit code of the final job's script for the results of the device jobs."""
    script = re.search(r"^        run: \|\n((?:          .*\n)+)", job("app"), re.M).group(1)
    return subprocess.run(["bash", "-e", "-c", textwrap.dedent(script)], env={"IPHONE": iphone, "IPAD": ipad},
                          capture_output=True, check=False).returncode


class RequiredCheck(unittest.TestCase):
    def test_the_final_job_carries_the_name_the_ruleset_requires(self):
        name = re.search(r"^    name: (.+)$", job("app"), re.M).group(1)
        settings = json.loads((GITHUB / "repo-settings.json").read_text(encoding="utf-8"))
        required = [c["context"] for r in settings["rulesets"] for rule in r["rules"]
                    if rule["type"] == "required_status_checks" for c in rule["parameters"]["required_status_checks"]]
        self.assertIn(name, required)
        self.assertEqual(CI.count(f"name: {name}\n"), 1)

    def test_it_waits_for_the_device_jobs_and_reads_each(self):
        self.assertIn("    needs: [changes, app-tests-iphone, app-tests-ipad]\n", job("app"))
        self.assertIn("          IPHONE: ${{ needs.app-tests-iphone.result }}\n", job("app"))
        self.assertIn("          IPAD: ${{ needs.app-tests-ipad.result }}\n", job("app"))

    def test_app_touched_it_runs_whatever_the_device_jobs_did(self):
        # `always()`: neither a failed nor a cancelled device job can skip it.
        self.assertTrue(condition("app").startswith("always() && "))
        self.assertTrue(runs("app", "success", "true"))
        for device in DEVICES.values():
            self.assertTrue(runs(device, "success", "true"))

    def test_draft_promotion_and_app_untouched_skip_everything(self):
        for changes, app in (("skipped", ""), ("success", "false")):
            with self.subTest(changes=changes, app=app):
                self.assertFalse(runs("app", changes, app))
                for device in DEVICES.values():
                    self.assertFalse(runs(device, changes, app))

    def test_a_broken_gate_runs_it_and_it_is_red(self):
        # `changes` failed or was cancelled: the device jobs are skipped, the required check must not be.
        for changes in ("failure", "cancelled"):
            for app in ("", "true"):
                with self.subTest(changes=changes, app=app):
                    for device in DEVICES.values():
                        self.assertFalse(runs(device, changes, app))
                    self.assertTrue(runs("app", changes, app))
        self.assertNotEqual(verdict("skipped", "skipped"), 0)

    def test_a_failed_detection_runs_the_device_jobs(self):
        self.assertIn("app: ${{ steps.diff.outputs.app || 'true' }}", job("changes"))
        self.assertRegex(job("changes"), r"(?m)^        continue-on-error: true$")

    def test_only_two_successes_are_green(self):
        for iphone, ipad in itertools.product(("success", "failure", "cancelled", "skipped", ""), repeat=2):
            with self.subTest(iphone=iphone, ipad=ipad):
                self.assertEqual(verdict(iphone, ipad) == 0, iphone == ipad == "success")


class DeviceJobs(unittest.TestCase):
    def test_same_steps_on_each_device_under_a_fixed_name(self):
        for device, name in DEVICES.items():
            self.assertIn(f"    name: App tests ({device})\n", job(name))
            self.assertIn(f"    env: {{ DEVICE: {device} }}\n", job(name))
            self.assertNotIn("matrix", re.sub(r"#.*", "", job(name)))
        steps = [[line for line in job(name).split("    steps:\n", 1)[1].splitlines()
                  if line.strip() and not line.lstrip().startswith("#")] for name in DEVICES.values()]
        self.assertGreater(len(steps[0]), 40)
        self.assertEqual(*steps)
        self.assertEqual(*(re.search(r"^    timeout-minutes: \d+$", job(n), re.M).group(0) for n in DEVICES.values()))

    def test_no_clone_of_the_simulator(self):
        # A single destination and a scheme that allows parallel tests: xcodebuild clones the simulator unless told not to.
        self.assertIn(" -parallel-testing-enabled NO ", step("Build and test the app, unsigned"))

    def test_a_ready_run_after_a_cancelled_one_is_green_for_the_merge_gate(self):
        # Ready, back to draft before `changes` ends, ready again on the same head: names must match across the runs.
        spec = importlib.util.spec_from_file_location("flow_metrics", ROOT / ".harness" / "scripts" / "flow-metrics.py")
        flow = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(flow)
        names = [re.search(r"^    name: (.+)$", job(j), re.M).group(1) for j in (*DEVICES.values(), "app")]
        checks = [{"id": 10 * run + i, "name": name, "status": "completed", "conclusion": conclusion,
                   "app": {"id": 1}, "check_suite": {"id": run},
                   "started_at": f"2026-12-26T1{run}:00:00Z", "completed_at": f"2026-12-26T1{run}:30:00Z"}
                  for run, conclusion in enumerate(("cancelled", "skipped", "success")) for i, name in enumerate(names)]
        self.assertEqual({c["conclusion"] for c in flow.latest_runs(checks)}, {"success"})
        self.assertFalse([name for name in names if "$" in name])

    def test_nothing_hides_a_red_step(self):
        for name in (*DEVICES.values(), "app"):
            self.assertNotIn("continue-on-error", job(name))

    def test_each_device_counts_its_tests(self):
        count = step("Tests that ran")
        self.assertIn('python3 scripts/xcresult-count.py "$json" --device "$DEVICE"\n', count)
        self.assertNotIn(" if:", count)

    def test_a_red_count_uploads_the_result_bundle_too(self):
        self.assertIn("        if: failure() && steps.test.outcome != 'skipped'\n", step("Upload the result bundle"))

    def test_the_artifact_and_its_name_in_the_summary_agree(self):
        self.assertIn("          name: AppTests-xcresult-${{ env.DEVICE }}\n", step("Upload the result bundle"))
        self.assertIn('--artifact "AppTests-xcresult-$DEVICE"', step("Failing tests and their messages"))


class Runners(unittest.TestCase):
    def test_the_app_and_codeql_run_on_intel_the_rest_on_arm64_each_with_its_variable(self):
        intel, arm = "${{ vars.MACOS_APP_RUNNER || 'macos-26-intel' }}", "${{ vars.MACOS_RUNNER || 'macos-26' }}"
        for file, name, label in (("ci.yml", "app-tests-iphone", intel), ("ci.yml", "app-tests-ipad", intel),
                                  ("codeql.yml", "swift", intel), ("ci.yml", "kdbxkit-apple", arm),
                                  ("compile-check.yml", "compile", arm)):
            with self.subTest(file=file, job=name):
                text = (GITHUB / "workflows" / file).read_text(encoding="utf-8")
                self.assertIn(f"    runs-on: {label}\n", job(name, text))


if __name__ == "__main__":
    unittest.main()
