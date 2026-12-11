#!/usr/bin/env python3
"""Tests of scripts/merge-gate-latest.py (run: python3 scripts/test_merge_gate_latest.py). Standard library only."""
import importlib.util
import os
import unittest

SPEC = importlib.util.spec_from_file_location(
    "merge_gate_latest", os.path.join(os.path.dirname(os.path.abspath(__file__)), "merge-gate-latest.py"))
gate = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(gate)

HEAD = "a" * 40
TITLE = f"Merge gate of owner/repo#7, head {HEAD}"
CI_ONLY = (f"{TITLE}\nok        PR open\n"
           "missing   CI green on head aaaaaaa: red: App (failure)\n✘ not ready: 1 missing\n")


def run(name, conclusion, started, status="completed"):
    return {"name": name, "status": status, "conclusion": conclusion, "started_at": started}


def api_for(runs, statuses=()):
    def get(path, _token):
        if "/check-runs" in path:
            return {"check_runs": runs if "page=1" in path else []}
        return {"statuses": list(statuses)}
    return get


class Decide(unittest.TestCase):
    def test_draft_failure_superseded_by_green(self):
        runs = [run("App", "failure", "2026-12-11T04:10"), run("App", "success", "2026-12-11T04:43")]
        code, lines = gate.decide(CI_ONLY, 1, "t", api_for(runs))
        self.assertEqual(code, 0)
        self.assertIn(f"expected head {HEAD}", lines[-1])

    def test_latest_real_failure_kept(self):
        runs = [run("App", "success", "2026-12-11T04:10"), run("App", "failure", "2026-12-11T04:43")]
        self.assertEqual(gate.decide(CI_ONLY, 1, "t", api_for(runs))[0], 1)

    def test_later_skipped_never_hides_a_failure(self):
        runs = [run("security", "skipped", "2026-12-11T04:00"), run("security", "failure", "2026-12-11T04:42"),
                run("security", "skipped", "2026-12-11T05:00")]
        self.assertEqual(gate.decide(CI_ONLY, 1, "t", api_for(runs))[0], 1)

    def test_skipped_alone_counts_as_green(self):
        runs = [run("macOS", "skipped", "2026-12-11T04:00"), run("App", "success", "2026-12-11T04:43")]
        self.assertEqual(gate.decide(CI_ONLY, 1, "t", api_for(runs))[0], 0)

    def test_pending_blocks(self):
        runs = [run("App", "failure", "04:10"), run("App", None, "04:43", status="in_progress")]
        self.assertEqual(gate.decide(CI_ONLY, 1, "t", api_for(runs))[0], 1)

    def test_failing_status_blocks(self):
        runs = [run("App", "success", "04:43")]
        self.assertEqual(gate.decide(CI_ONLY, 1, "t", api_for(runs, [{"context": "x", "state": "failure"}]))[0], 1)

    def test_another_missing_line_keeps_the_gate(self):
        out = CI_ONLY.replace("ok        PR open", "missing   adversarial review APPROVED on the head: none")
        self.assertEqual(gate.decide(out, 1, "t", api_for([run("App", "success", "04:43")]))[0], 1)

    def test_unchecked_line_keeps_the_gate(self):
        out = CI_ONLY.replace("ok        PR open", "unchecked no open review thread: error")
        self.assertEqual(gate.decide(out, 1, "t", api_for([run("App", "success", "04:43")]))[0], 1)

    def test_gate_answers_pass_through(self):
        self.assertEqual(gate.decide("", 0, "t")[0], 0)
        self.assertEqual(gate.decide("", 2, "t")[0], 2)

    def test_repo_comes_from_the_gate_line(self):
        seen = []

        def get(path, _token):
            seen.append(path)
            return api_for([run("App", "success", "04:43")])(path, _token)
        gate.decide(CI_ONLY, 1, "t", get)
        self.assertTrue(all(path.startswith("/repos/owner/repo/") for path in seen))

    def test_no_token_or_bad_answer_is_unchecked(self):
        self.assertEqual(gate.decide(CI_ONLY, 1, None, api_for([]))[0], 2)
        self.assertEqual(gate.decide(CI_ONLY, 1, "t", lambda _p, _t: ["not", "an", "object"])[0], 2)


if __name__ == "__main__":
    unittest.main()
