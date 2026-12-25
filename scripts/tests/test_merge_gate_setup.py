"""The merge gate as a required status (#349): settings file and workflows agree. Run: python3 -m unittest discover -s
scripts/tests. Standard library only, so the workflows are read as text."""

import json
import pathlib
import re
import unittest

GITHUB = pathlib.Path(__file__).resolve().parents[2] / ".github"
WORKFLOWS = GITHUB / "workflows"
FLOW_CHECK = "pr / Flow, issue, changelog"


def rulesets():
    data = json.loads((GITHUB / "repo-settings.json").read_text(encoding="utf-8"))
    return {ref: r for r in data["rulesets"] for ref in r["conditions"]["ref_name"]["include"]}


def parameters(ruleset, rule_type):
    return next(r["parameters"] for r in ruleset["rules"] if r["type"] == rule_type)


def required(branch):
    checks = parameters(rulesets()[f"refs/heads/{branch}"], "required_status_checks")["required_status_checks"]
    return [c["context"] for c in checks]


def harness_pr():
    return (WORKFLOWS / "harness-pr.yml").read_text(encoding="utf-8")


def job(text, name):
    """Lines of a job, comments left out."""
    body = re.search(rf"^  {name}:\n(.*?)(?=^  \S|\Z)", text, re.M | re.S).group(1)
    return "\n".join(line for line in body.splitlines() if not line.lstrip().startswith("#"))


class RequiredChecks(unittest.TestCase):
    def test_develop_requires_the_merge_gate_instead_of_the_flow_check(self):
        self.assertIn("merge-gate", required("develop"))
        self.assertNotIn(FLOW_CHECK, required("develop"))

    def test_promotion_branches_keep_the_flow_check_alone(self):
        # The gate posts no red status on a promotion: requiring it there would block every promotion.
        for branch in ("beta", "master"):
            self.assertEqual(required(branch), [FLOW_CHECK])

    def test_live_pull_request_parameter_is_in_the_file(self):
        # Applying a ruleset replaces its rules: a live parameter missing from the file may be lost.
        for branch in ("develop", "beta", "master"):
            rule = parameters(rulesets()[f"refs/heads/{branch}"], "pull_request")
            self.assertIs(rule.get("require_extra_approval_for_unattributed_changes"), True, branch)


class GateFollowsTheChecks(unittest.TestCase):
    def test_the_end_of_each_workflow_with_a_required_check_starts_the_gate(self):
        listed = re.search(r"^  workflow_run:.*\n(?:    #.*\n)*    workflows: \[(.*)\]\n    types: \[completed\]",
                           harness_pr(), re.M)
        self.assertIsNotNone(listed, "no workflow_run trigger")
        names = {re.search(r"^name: (.+)$", (WORKFLOWS / f).read_text(encoding="utf-8"), re.M).group(1)
                 for f in ("ci.yml", "codeql.yml", "harness.yml")}
        self.assertEqual({n.strip() for n in listed.group(1).split(",")}, names)

    def test_the_gate_starts_only_on_ready_prs_comments_and_runs_that_did_something(self):
        # Whole expression: a wrong operator would run the gate on drafts and promotions, where every job of the three
        # workflows is skipped and the run's conclusion is `skipped`. `pr` is skipped on a comment, hence `!cancelled()`.
        condition = re.search(r"^    if: >-\n((?:      .*\n)+)", job(harness_pr(), "gate") + "\n", re.M).group(1)
        self.assertEqual(" ".join(condition.split()), " ".join("""
            !cancelled() && (
            (github.event_name == 'pull_request' && !github.event.pull_request.draft
            && (github.base_ref == 'develop' || startsWith(github.head_ref, 'hotfix/')))
            || (github.event_name == 'issue_comment' && github.event.issue.pull_request && !github.event.issue.draft)
            || (github.event_name == 'workflow_run' && github.event.workflow_run.event == 'pull_request'
            && contains(fromJSON('["success", "failure"]'), github.event.workflow_run.conclusion)))
            """.split()))

    def test_the_gate_waits_for_the_pr_job_of_its_own_run(self):
        # Side by side, the gate reads `pr` as still running after a body edit, and nothing starts it again.
        self.assertRegex(job(harness_pr(), "gate"), r"(?m)^    needs: pr$")


if __name__ == "__main__":
    unittest.main()
