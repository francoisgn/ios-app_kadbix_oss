"""The paths that start the engine tests on the optimised build (ci.yml, #403): every crypto source, its tests, the package.
Run: python3 -m unittest discover -s scripts/tests. Standard library only."""

import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
KIT = ROOT / "Packages" / "KDBXKit"
WORKFLOW = (ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")


class ReleaseFilter(unittest.TestCase):
    def setUp(self):
        found = re.search(r"grep -qE '([^']+)' <<< \"\$changed\"; then\n\s+echo \"release=true\"", WORKFLOW)
        self.assertIsNotNone(found, "no release filter in ci.yml")
        self.filter = re.compile(found.group(1))

    def starts(self, path):
        return bool(self.filter.search(path if isinstance(path, str) else path.relative_to(ROOT).as_posix()))

    def test_every_crypto_source_and_the_package_start_it(self):
        sources = sorted((KIT / "Sources" / "KDBXKit" / "Crypto").glob("*.swift"))
        self.assertTrue(sources)
        for path in [*sources, KIT / "Package.swift"]:
            self.assertTrue(self.starts(path), path)

    def test_the_tests_named_after_a_crypto_source_start_it(self):
        names = [p.stem for p in (KIT / "Sources" / "KDBXKit" / "Crypto").glob("*.swift")]
        tests = [p for p in (KIT / "Tests" / "KDBXKitTests").glob("*Tests.swift") if any(p.name.startswith(n) for n in names)]
        self.assertTrue(tests)
        for path in tests:
            self.assertTrue(self.starts(path), path)

    def test_the_test_vectors_start_it(self):
        fixtures = KIT / "Tests" / "KDBXKitTests" / "Fixtures"
        for folder in ("vectors", "argon2-cli"):
            files = [p for p in (fixtures / folder).rglob("*") if p.is_file()]
            self.assertTrue(files, folder)
            for path in files:
                self.assertTrue(self.starts(path), path)

    def test_the_step_follows_this_filter_and_runs_when_the_detection_fails(self):
        self.assertIn("      release: ${{ steps.diff.outputs.release || 'true' }}\n", WORKFLOW)
        step = WORKFLOW.split("- name: Test the optimised build on macOS\n")[1].split("- name:")[0]
        self.assertIn("if: ${{ needs.changes.outputs.release == 'true' }}\n", step)
        self.assertIn("-c release", step)

    def test_other_changes_do_not(self):
        for path in (
            "App/Kadbix/Model/DatabaseOpener.swift",
            "Packages/KDBXKit/Sources/KDBXKit/Merge/MergePlan.swift",
            "Packages/KDBXKit/Tests/KDBXKitTests/MergeEntryTests.swift",
            ".github/workflows/ci.yml",
        ):
            self.assertFalse(self.starts(path), path)


if __name__ == "__main__":
    unittest.main()
