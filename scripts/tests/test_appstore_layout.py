"""The App Store layout (LOT-054, design/appstore/layout.py): where the close-ups come from, and both languages complete.
Run: python3 -m unittest discover -s scripts/tests. Standard library only."""

import importlib.util
import pathlib
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("layout", ROOT / "design" / "appstore" / "layout.py")
layout = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(layout)

# A list behind a sheet: a cell of the list crosses the middle of the sheet's meter without holding it.
TREE = """
Cell, 0x1, {{20.0, 400.0}, {400.0, 40.0}}
StaticText, 0x2, {{40.0, 410.0}, {80.0, 20.0}}, label: 'Other Vaults'
Cell, 0x3, {{100.0, 380.0}, {200.0, 80.0}}
StaticText, 0x4, {{100.0, 380.0}, {200.0, 80.0}}, label: 'Very Strong, 137 bits'
Cell, 0x5, {{100.0, 460.0}, {200.0, 60.0}}
Button, 0x6, {{110.0, 470.0}, {90.0, 40.0}}, label: 'Passwords'
Cell, 0x7, {{20.0, 600.0}, {400.0, 74.0}}
SecureTextField, 0x8, {{40.0, 620.0}, {300.0, 22.0}}, placeholderValue: 'Password', value: x
"""


class CloseUps(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        captures = pathlib.Path(folder.name)
        (captures / "iphone" / "en").mkdir(parents=True)
        (captures / "iphone" / "en" / "gen.txt").write_text(TREE, encoding="utf-8")
        self.page = layout.Layout(captures, "iphone", "en")

    def test_the_cell_holds_the_whole_element(self):
        self.assertEqual(self.page.cell_of("gen", "Very Strong"), (100, 380, 200, 80))

    def test_a_label_is_matched_as_a_whole_word(self):
        self.assertEqual(self.page.cell_of("gen", "Password"), (20, 600, 400, 74))

    def test_a_range_goes_from_the_first_cell_to_the_last(self):
        self.assertEqual(self.page.cell_of("gen", "Very Strong", "Passwords"), (100, 380, 200, 140))

    def test_a_missing_element_stops_the_build(self):
        with self.assertRaises(SystemExit):
            self.page.cell_of("gen", "Nowhere")

    def test_the_close_up_is_centred_on_the_place_it_comes_from(self):
        x, y, w = 180, 730, 960
        loupe = self.page.loupe("gen", (20, 600, 400, 74), 1.28, (x, y, w))
        scale = (w - 32) / 1320
        self.assertAlmostEqual(loupe["x"] + loupe["w"] / 2, x + 16 + 220 * 3 * scale, delta=1)
        self.assertAlmostEqual(loupe["y"] + loupe["h"] / 2, y + 16 + 637 * 3 * scale, delta=1)
        self.assertEqual((loupe["cx"], loupe["cy"], loupe["cw"]), (60, 1800, 1200))


class Texts(unittest.TestCase):
    def test_the_languages_have_the_same_texts_and_none_is_empty(self):
        english, french = layout.TEXT["en"], layout.TEXT["fr"]
        self.assertEqual(english.keys(), french.keys())
        self.assertEqual(len(english["claims"]), len(french["claims"]))
        for texts in (english, french):
            for key, value in texts.items():
                self.assertTrue(value[0] if isinstance(value, tuple) else value, key)


if __name__ == "__main__":
    unittest.main()
