"""Tests of scripts/xcresult-count.py (#365). Run: python3 -m unittest discover -s scripts/tests"""

import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parents[1] / "xcresult-count.py"
# The counters of the Intel trial (run 51758146430, 2026-12-25), as `xcresulttool` printed them.
TRIAL = {"result": "Passed", "totalTestCount": 557, "passedTests": 556, "failedTests": 0, "skippedTests": 0,
         "expectedFailures": 1}


def run(text):
    with tempfile.TemporaryDirectory() as tmp:
        source, summary = pathlib.Path(tmp, "in.json"), pathlib.Path(tmp, "summary.md")
        source.write_text(text, encoding="utf-8")
        done = subprocess.run([sys.executable, SCRIPT, source, "--device", "iPad", "--summary-file", summary],
                              capture_output=True, text=True, check=False)
        return done.returncode, done.stdout, summary.read_text(encoding="utf-8") if summary.exists() else ""


class Count(unittest.TestCase):
    def test_a_run_with_tests_passes_and_says_how_many(self):
        code, out, summary = run(json.dumps(TRIAL))
        self.assertEqual(code, 0)
        self.assertIn("iPad: 557 tests ran (556 passed, 0 failed, 1 expected failures), 0 skipped", out)
        self.assertEqual(out, summary)

    def test_no_test_is_red(self):
        code, out, _ = run(json.dumps(TRIAL | {"totalTestCount": 0, "passedTests": 0, "expectedFailures": 0}))
        self.assertEqual(code, 1)
        self.assertIn("::error title=App tests::iPad: no test ran (0 skipped)", out)

    def test_all_skipped_is_red(self):
        code, out, _ = run(json.dumps(TRIAL | {"passedTests": 0, "expectedFailures": 0, "skippedTests": 557}))
        self.assertEqual(code, 1)
        self.assertIn("(557 skipped)", out)

    def test_what_cannot_be_read_is_red(self):
        without = {k: v for k, v in TRIAL.items() if k != "passedTests"}
        for text in ("", "not json", "[]", "null", json.dumps(without), json.dumps(TRIAL | {"passedTests": "556"})):
            with self.subTest(text=text):
                code, out, _ = run(text)
                self.assertEqual(code, 2)
                self.assertIn("::error", out)


if __name__ == "__main__":
    unittest.main()
