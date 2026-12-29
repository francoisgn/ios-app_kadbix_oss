"""Tests of scripts/xcresult-failures.py (#235). Run: python3 -m unittest discover -s scripts/tests"""

import importlib.util
import io
import json
import pathlib
import os
import tempfile
import unittest
from contextlib import redirect_stdout
from unittest import mock

HERE = pathlib.Path(__file__).resolve().parent
FIXTURES = HERE / "fixtures"
SPEC = importlib.util.spec_from_file_location("xcresult_failures", HERE.parent / "xcresult-failures.py")
xf = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(xf)


def load(name):
    return json.loads((FIXTURES / name).read_text(encoding="utf-8"))


def run(fixture, summary=True):
    """Runs main() on a fixture; returns (exit code, stdout, step summary text)."""
    with tempfile.TemporaryDirectory() as tmp:
        summary_path = pathlib.Path(tmp) / "summary.md"
        args = [str(FIXTURES / fixture)]
        if summary:
            args += ["--summary-file", str(summary_path)]
        out = io.StringIO()
        with redirect_stdout(out):
            code = xf.main(args)
        text = summary_path.read_text(encoding="utf-8") if summary_path.exists() else ""
        return code, out.getvalue(), text


class TreeParsing(unittest.TestCase):
    def test_collects_each_failure_message_with_its_test_and_context(self):
        failures = xf.failures(load("xcresult-tests-failed.json"))
        self.assertEqual(
            [(f.test, f.context, f.message) for f in failures],
            [
                (
                    "KadbixTests/GeneratorViewModelTests/lengthIsClamped()",
                    "",
                    "GeneratorViewModelTests.swift:42: Expectation failed: (model.length → 129) == 128: measured 129",
                ),
                (
                    "KadbixTests/LayoutTests/columnWidth(sizeClass:)",
                    "iPad Pro 13-inch (M5), .regular",
                    "LayoutTests.swift:17: Expectation failed: width == 320\n"
                    "width: 412 | multi-line, with :colons% and ```fences```",
                ),
                ("KadbixTests/LayoutTests/launchDoesNotCrash()", "", xf.NO_MESSAGE),
            ],
        )

    def test_passing_run_has_no_failure(self):
        self.assertEqual(xf.failures(load("xcresult-tests-passed.json")), [])

    def test_summary_shape_is_read_too(self):
        failures = xf.failures(load("xcresult-summary-failed.json"))
        self.assertEqual(
            [(f.test, f.context, f.message) for f in failures],
            [("KadbixTests/FooTests/fooTest()", "", 'Expectation failed: "a" == "b"')],
        )

    def test_failed_device_without_message_is_reported_beside_one_with_a_message(self):
        case = {"nodeType": "Test Case", "name": "t()", "result": "Failed", "children": [
            {"nodeType": "Device", "name": "iPhone 17", "result": "Failed", "children": [
                {"nodeType": "Failure Message", "name": "A.swift:1: boom", "result": "Failed"}]},
            {"nodeType": "Device", "name": "iPad", "result": "Failed"},
            {"nodeType": "Device", "name": "iPad mini", "result": "Passed"}]}
        tree = {"testNodes": [{"nodeType": "Test Suite", "name": "S", "children": [case]}]}
        self.assertEqual([(f.context, f.message) for f in xf.failures(tree)],
                         [("iPhone 17", "A.swift:1: boom"), ("iPad", xf.NO_MESSAGE)])

    def test_unknown_shape_has_no_failure(self):
        self.assertEqual(xf.failures({"something": []}), [])
        self.assertEqual(xf.failures([]), [])


class Output(unittest.TestCase):
    def test_failures_become_escaped_error_annotations(self):
        code, out, _ = run("xcresult-tests-failed.json")
        self.assertEqual(code, 0)
        errors = [line for line in out.splitlines() if line.startswith("::error")]
        self.assertEqual(len(errors), 3)
        self.assertIn("title=KadbixTests/LayoutTests/columnWidth(sizeClass%3A) [iPad Pro 13-inch (M5)%2C .regular]", errors[1])
        # One line per annotation: newlines and % are escaped in the message
        self.assertTrue(errors[1].endswith("::LayoutTests.swift:17: Expectation failed: width == 320%0Awidth: 412 | multi-line, with :colons%25 and ```fences```"))

    def test_step_summary_goes_to_github_step_summary_by_default(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "summary.md"
            with mock.patch.dict(os.environ, {"GITHUB_STEP_SUMMARY": str(path)}), redirect_stdout(io.StringIO()):
                self.assertEqual(xf.main([str(FIXTURES / "xcresult-tests-failed.json")]), 0)
            self.assertIn("### App tests: 3 failures", path.read_text(encoding="utf-8"))

    def test_step_summary_names_the_artifact_of_the_device(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "summary.md"
            with redirect_stdout(io.StringIO()):
                xf.main([str(FIXTURES / "xcresult-tests-failed.json"), "--summary-file", str(path),
                         "--artifact", "AppTests-xcresult-iPad"])
            self.assertIn("artifacts as `AppTests-xcresult-iPad`.", path.read_text(encoding="utf-8"))

    def test_carriage_returns_become_line_breaks_everywhere(self):
        out = io.StringIO()
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "s.md"
            with redirect_stdout(out):
                xf.report([xf.Failure("T/t()", "", "a\r::add-mask::x\r\nb\r~~~~~~\rc")], str(path))
            summary = path.read_text(encoding="utf-8")
        lines = out.getvalue().splitlines()
        self.assertEqual(lines[:4], ["FAILED T/t(): a", "    | ::add-mask::x", "    | b", "    | ~~~~~~"])
        self.assertIn("::a%0A::add-mask::x%0Ab%0A~~~~~~%0Ac", lines[-1])
        self.assertNotIn("\r", out.getvalue() + summary)
        self.assertIn("~~~~~~~text\n", summary)  # the tilde line, now a line of its own, cannot close the fence

    def test_carriage_returns_in_names_become_line_breaks_too(self):
        hostile = "a\r::add-mask::x\r~~~~\r"
        out = io.StringIO()
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "s.md"
            with redirect_stdout(out):
                xf.report([xf.Failure(f"T/{hostile}", hostile + "\r\nb", "boom")], str(path))
            summary = path.read_bytes().decode("utf-8")
        self.assertNotIn("\r", out.getvalue() + summary)
        lines = out.getvalue().splitlines()
        self.assertEqual([line for line in lines if line.startswith("::")], lines[-1:])  # only our annotation
        self.assertIn("~~~~~text\n", summary)  # the tilde line of a name cannot close the fence

    def test_a_lone_surrogate_is_replaced_in_log_and_summary(self):
        out = io.TextIOWrapper(io.BytesIO(), encoding="utf-8")
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "s.md"
            with redirect_stdout(out):
                xf.report([xf.Failure("T/\ud800()", "\udfff", "m\ud800")], str(path))
                out.flush()
            summary = path.read_text(encoding="utf-8")
        self.assertIn("T/?() [?]", summary)
        self.assertIn(b"FAILED T/?() [?]: m?", out.buffer.getvalue())

    def test_an_output_that_is_not_utf8_gets_replacement_characters_not_a_traceback(self):
        out = io.TextIOWrapper(io.BytesIO(), encoding="ascii")
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "t.json"
            path.write_text(json.dumps({"testFailures": [{"testName": "t\u00e9()", "failureText": "a \u2192 b"}]}))
            with redirect_stdout(out):
                self.assertEqual(xf.main([str(path), "--summary-file", str(pathlib.Path(tmp) / "s.md")]), 0)
                out.flush()
        self.assertIn(b"FAILED t?(): a ? b", out.buffer.getvalue())

    def test_no_line_can_carry_a_legacy_runner_command(self):
        out = io.StringIO()
        with redirect_stdout(out):
            xf.report([xf.Failure("T/##[group]t()", "", "got ##[error]oops\nline2 ##[add-mask]abc")], None)
        self.assertNotIn("##[", out.getvalue())
        self.assertIn("got # #[error]oops", out.getvalue())

    def test_annotations_are_capped_but_the_log_lists_everything(self):
        many = {"testFailures": [{"testName": f"t{i}()", "targetName": "T", "failureText": "boom", "testIdentifier": i}
                                 for i in range(15)]}
        out = io.StringIO()
        with redirect_stdout(out):
            xf.report(xf.failures(many), None)
        lines = out.getvalue().splitlines()
        self.assertEqual(len([line for line in lines if line.startswith("::error")]), xf.MAX_ANNOTATIONS)
        self.assertEqual(len([line for line in lines if line.startswith("FAILED ")]), 15)

    def test_step_summary_lists_failures_in_a_safe_fence(self):
        _, _, summary = run("xcresult-tests-failed.json")
        self.assertIn("### App tests: 3 failures", summary)
        self.assertIn("KadbixTests/GeneratorViewModelTests/lengthIsClamped()", summary)
        self.assertIn("measured 129", summary)
        # A multi-line message stays indented under its test
        self.assertIn("  LayoutTests.swift:17: Expectation failed: width == 320\n  width: 412", summary)
        # The fence opened by the summary is never closed early by a message
        body = summary.split("~~~~text\n", 1)[1].rsplit("\n~~~~", 1)[0]
        self.assertNotIn("~~~~", body)

    def test_a_message_line_of_tildes_cannot_close_the_fence(self):
        found = [xf.Failure("T/t()", "", "before\n~~~~~~\nafter")]
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "s.md"
            with redirect_stdout(io.StringIO()):
                xf.report(found, str(path))
            summary = path.read_text(encoding="utf-8")
        self.assertIn("~~~~~~~text\n", summary)
        self.assertTrue(summary.split("text\n", 1)[1].split("\n~~~~~~~\n", 1)[0].endswith("after"))

    def test_no_failure_exits_3_and_writes_nothing(self):
        code, out, summary = run("xcresult-tests-passed.json")
        self.assertEqual((code, summary), (3, ""))
        self.assertIn("no failing test", out)

    def test_unreadable_json_exits_2(self):
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            f.write("{not json")
        out = io.StringIO()
        with redirect_stdout(out):
            self.assertEqual(xf.main([f.name]), 2)
        pathlib.Path(f.name).unlink()

    def test_the_summary_does_not_claim_the_bundle_is_already_uploaded(self):
        _, _, summary = run("xcresult-tests-failed.json")
        self.assertNotIn("is attached", summary)
        self.assertIn("if its upload succeeds", summary)


class MalformedInput(unittest.TestCase):
    """Parsers are total (AGENTS.md §3 rule 6): any JSON ends in failures, exit 3 or exit 2, never a traceback."""

    BAD = (["x"], {"k": "v"}, 7, None, True)

    def test_a_node_type_that_is_not_a_string_is_an_unknown_container_still_traversed(self):
        for bad in self.BAD:
            with self.subTest(bad=bad):
                message = {"nodeType": "Failure Message", "name": "A.swift:1: boom"}
                case = {"nodeType": "Test Case", "name": "t()", "result": "Failed",
                        "children": [{"nodeType": bad, "name": bad, "children": [message]}]}
                tree = {"testNodes": [{"nodeType": bad, "name": bad, "result": bad, "children": [case]}]}
                self.assertEqual(xf.failures(tree), [xf.Failure("t()", "", "A.swift:1: boom")])

    def test_names_and_texts_that_are_not_strings_are_not_printed_as_python_values(self):
        for bad in self.BAD:
            with self.subTest(bad=bad):
                case = {"nodeType": "Test Case", "name": bad, "result": "Failed",
                        "children": [{"nodeType": "Failure Message", "name": bad}]}
                suite = {"nodeType": "Test Suite", "name": bad, "children": [case]}
                self.assertEqual(xf.failures({"testNodes": [suite]}), [xf.Failure("?", "", xf.NO_MESSAGE)])
                summary = {"testFailures": [{"testIdentifierString": bad, "testName": bad, "targetName": bad,
                                             "failureText": bad}]}
                self.assertEqual(xf.failures(summary), [xf.Failure("?", "", xf.NO_MESSAGE)])

    def test_a_context_without_a_name_adds_nothing(self):
        message = {"nodeType": "Failure Message", "name": "boom"}
        inner = {"nodeType": "Arguments", "name": 7, "children": [message]}
        device = {"nodeType": "Device", "name": "iPad", "children": [inner]}
        case = {"nodeType": "Test Case", "name": "t()", "result": "Failed",
                "children": [{"nodeType": "Device", "name": ["x"], "children": [device]}]}
        self.assertEqual(xf.failures({"testNodes": [case]}), [xf.Failure("t()", "iPad", "boom")])

    def test_a_tree_deeper_than_the_python_stack_is_walked(self):
        depth = 5000
        node = {"nodeType": "Failure Message", "name": "boom"}
        for _ in range(depth):
            node = {"nodeType": "Arguments", "name": "a", "children": [node]}
        node = {"nodeType": "Test Case", "name": "t()", "result": "Failed", "children": [node]}
        for _ in range(depth):
            node = {"nodeType": "Test Suite", "name": "s", "children": [node]}
        (found,) = xf.failures({"testNodes": [node]})
        self.assertEqual((found.test.count("s/"), found.context.count("a"), found.message), (depth, depth, "boom"))

    def test_json_nested_too_deeply_to_load_exits_2(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "deep.json"
            path.write_text("[" * 1_000_000 + "]" * 1_000_000, encoding="utf-8")
            out = io.StringIO()
            with redirect_stdout(out):
                self.assertEqual(xf.main([str(path)]), 2)
        self.assertIn("cannot read", out.getvalue())


if __name__ == "__main__":
    unittest.main()
