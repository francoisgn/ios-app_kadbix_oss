"""Tests of scripts/translations.py (#305). Run: python3 -m unittest discover -s scripts/tests"""

import importlib.util
import io
import json
import pathlib
import tempfile
import unittest
from contextlib import redirect_stdout

HERE = pathlib.Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("translations", HERE.parent / "translations.py")
tr = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(tr)


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


class TranslationsTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = pathlib.Path(tmp.name)
        self.catalog = self.root / tr.CATALOGS["Localizable"]
        self.info = self.root / tr.CATALOGS["InfoPlist"]
        self.catalog.parent.mkdir(parents=True)
        (self.root / tr.SOURCES).mkdir(parents=True)
        self.write(self.catalog, {
            "Lock": {"localizations": {"fr": unit("Verrouiller")}},
            "Open %@": {"localizations": {"fr": unit("Ouvrir %@")}},
        })
        self.write(self.info, {"Face": {"localizations": {"en": unit("Use %@ here.")}}})

    def write(self, path, strings, separators=(",", ": ")):
        document = {"sourceLanguage": "en", "strings": strings, "version": "1.0"}
        text = json.dumps(document, ensure_ascii=False, indent=2, separators=separators)
        path.write_text(text + "\n", encoding="utf-8")

    def translate(self, language, localizable, info=None):
        path = self.root / tr.SOURCES / f"{language}.json"
        path.write_text(json.dumps({"InfoPlist": info or {}, "Localizable": localizable}), encoding="utf-8")

    def run_tool(self, *args):
        out = io.StringIO()
        with redirect_stdout(out):
            code = tr.main([*args, "--root", str(self.root)])
        return code, out.getvalue()

    def value(self, key, language, path=None):
        strings = json.loads((path or self.catalog).read_text(encoding="utf-8"))["strings"]
        return strings[key]["localizations"][language]["stringUnit"]["value"]

    def test_apply_writes_both_catalogs_and_keeps_the_other_languages(self):
        self.translate("es", {"Lock": "Bloquear", "Open %@": "Abrir %@"}, {"Face": "Usa %@."})
        self.assertEqual(self.run_tool("apply")[0], 0)
        self.assertEqual(self.value("Lock", "es"), "Bloquear")
        self.assertEqual(self.value("Lock", "fr"), "Verrouiller")
        self.assertEqual(self.value("Face", "es", self.info), "Usa %@.")

    def test_a_second_run_changes_nothing(self):
        self.translate("es", {"Lock": "Bloquear", "Open %@": "Abrir %@"})
        self.run_tool("apply")
        before = self.catalog.read_bytes()
        self.run_tool("apply")
        self.assertEqual(self.catalog.read_bytes(), before)

    def test_each_catalog_keeps_its_own_layout(self):
        for separators in ((",", ": "), (",", " : ")):
            with self.subTest(separators):
                self.write(self.catalog, {"Lock": {"localizations": {"fr": unit("Verrouiller")}}}, separators)
                before = self.catalog.read_text(encoding="utf-8").splitlines()
                self.translate("es", {"Lock": "Bloquear"})
                self.run_tool("apply")
                after = self.catalog.read_text(encoding="utf-8").splitlines()
                self.assertEqual([line for line in before if line not in after], [])

    def test_missing_keys_are_listed_and_fail_only_when_strict(self):
        self.translate("es", {"Lock": "Bloquear"}, {"Face": "%@"})
        code, out = self.run_tool("check")
        self.assertEqual(code, 0)
        self.assertIn("es: missing: Localizable: Open %@", out)
        self.assertEqual(self.run_tool("check", "--strict")[0], 1)

    def test_a_translation_of_no_key_is_listed_and_not_written(self):
        self.translate("es", {"Lock": "Bloquear", "Coming Later": "Más tarde"})
        code, out = self.run_tool("apply")
        self.assertEqual(code, 0)
        self.assertIn("es: not in the catalog: Localizable: Coming Later", out)
        self.assertNotIn("Coming Later", self.catalog.read_text(encoding="utf-8"))

    def test_different_placeholders_are_refused_and_nothing_is_written(self):
        before = self.catalog.read_bytes()
        for wrong in ("Abrir", "Abrir %@ %@", "Abrir %d", ""):
            with self.subTest(wrong):
                self.translate("es", {"Lock": "Bloquear", "Open %@": wrong})
                self.assertEqual(self.run_tool("apply")[0], 1)
                self.assertEqual(self.catalog.read_bytes(), before)

    def test_the_english_value_counts_when_the_key_is_a_name(self):
        self.translate("es", {}, {"Face": "sin marcador"})
        self.assertEqual(self.run_tool("apply")[0], 1)

    def test_positional_placeholders_may_change_order(self):
        self.write(self.catalog, {"%@ in %@": {}})
        self.translate("es", {"%@ in %@": "En %2$@, %1$@"})
        self.assertEqual(self.run_tool("apply")[0], 0)
        self.translate("es", {"%@ in %@": "En %1$@, %1$@"})
        self.assertEqual(self.run_tool("apply")[0], 1)

    def test_values_are_isolated_in_right_to_left_text(self):
        self.translate("ar", {"Lock": "قفل", "Open %@": "فتح %@"})
        self.run_tool("apply")
        self.assertEqual(self.value("Open %@", "ar"), "فتح \u2068%@\u2069")

    def test_a_text_stored_in_the_vault_gets_no_invisible_character(self):
        self.write(self.catalog, {"Import %@ %@": {}, "Open %@": {}})
        self.translate("ar", {"Import %@ %@": "استيراد %@ %@", "Open %@": "فتح %@"})
        self.run_tool("apply")
        self.assertEqual(self.value("Import %@ %@", "ar"), "استيراد %@ %@")

    def test_check_tells_a_catalog_that_was_not_updated(self):
        self.translate("es", {"Lock": "Bloquear"})
        self.assertEqual(self.run_tool("check", "--applied")[0], 1)
        self.run_tool("apply")
        self.assertEqual(self.run_tool("check", "--applied")[0], 0)


if __name__ == "__main__":
    unittest.main()
