"""The App Store layout (LOT-054, design/appstore/layout.py): where the close-ups come from, and both languages complete.
Run: python3 -m unittest discover -s scripts/tests. Standard library only."""

import importlib.util
import json
import pathlib
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("layout", ROOT / "design" / "appstore" / "layout.py")
layout = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(layout)

# A list behind a sheet: a cell of the list crosses the middle of the sheet's meter without holding it, a large cell holds
# the whole sheet, a short text elsewhere has the same label, and a wider button starts with the letters of "Password".
TREE = """
Cell, 0x9, {{20.0, 700.0}, {400.0, 40.0}}
StaticText, 0xa, {{40.0, 710.0}, {50.0, 20.0}}, label: 'Very Strong'
Cell, 0xb, {{0.0, 300.0}, {440.0, 290.0}}
Cell, 0xc, {{20.0, 530.0}, {400.0, 40.0}}
Button, 0xd, {{30.0, 540.0}, {380.0, 20.0}}, label: 'Passwordless'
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

    def test_the_strength_close_up_leaves_room_under_its_text(self):
        self.assertEqual(self.page.strength(), (100, 384, 200, 88))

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
    def test_the_languages_fill_the_same_texts(self):
        def shape(value):
            if isinstance(value, dict):
                return {key: shape(v) for key, v in value.items()}
            if isinstance(value, (list, tuple)):
                return [shape(v) for v in value]
            return bool(value.strip())

        english, french = shape(layout.TEXT["en"]), shape(layout.TEXT["fr"])
        self.assertEqual(english, french)
        for key, value in english.items():
            self.assertTrue(value[0] if isinstance(value, list) else value, key)
        for claim in english["claims"]:
            self.assertEqual(claim, [True, True])


class Sets(unittest.TestCase):
    """The whole set of each device and language, from captures whose trees hold the elements the layout looks for."""

    # Capture and close-ups of each image, in order (storyboard of docs/lots/LOT-054-app-store.md).
    DRAWN = [
        [],
        [("shot", "vaults")],
        [("shot", "vaults"), ("loupe", "vaults")],
        [("shot", "unlock"), ("loupe", "unlock"), ("loupe", "unlock")],
        [("shot", "copied"), ("loupe", "copied")],
        [("shot", "gen"), ("loupe", "gen")],
        [("shot", "phrase")],
        [],
    ]

    def test_every_set_is_complete(self):
        with tempfile.TemporaryDirectory() as name:
            for device in layout.DEVICES:
                for lang, text in layout.TEXT.items():
                    with self.subTest(device=device, lang=lang):
                        spec = self.spec(pathlib.Path(name), device, lang, text)
                        frames = spec["series"]["frames"]
                        self.assertEqual(len(frames), 8)
                        in_use = [f for f in frames if any(i["type"] in ("shot", "loupe") for i in f["items"])]
                        self.assertEqual(len(in_use), 6)
                        drawn = [[(i["type"], i["src"]) for i in f["items"] if i["type"] in ("shot", "loupe")] for f in frames]
                        self.assertEqual(drawn, self.DRAWN)
                        for key, frame in zip(("vaults", "files", "unlock", "copied", "gen", "phrase"), frames[1:7]):
                            self.assertIn(text[key][0], json.dumps(frame, ensure_ascii=False))
                        self.assertEqual([a["id"] for a in spec.get("assets", [])], ["header", "search"] if device == "iphone" else [])
                        written = json.dumps(spec, ensure_ascii=False)
                        for claim in text["claims"]:
                            self.assertIn(claim[0], written)

    def spec(self, captures, device, lang, text):
        folder = captures / device / lang
        folder.mkdir(parents=True)
        labels = [text[key] for key in ("main", "password", "code", "keyfile", "strength")]
        tree = "".join(
            f"Cell, 0x{n}, {{{{20.0, {100 * n}.0}}, {{300.0, 60.0}}}}\nStaticText, 0x{n}a, {{{{30.0, {100 * n + 10}.0}}, {{200.0, 20.0}}}}, label: '{label}'\n"
            for n, label in enumerate(labels, 1)
        )
        for screen in ("vaults", "unlock", "copied", "gen", "phrase"):
            prefix = "inner-" if device == "duo" else ""
            (folder / f"{prefix}{screen}.txt").write_text(tree, encoding="utf-8")
        return layout.Layout(captures, device, lang).spec()


class Listing(unittest.TestCase):
    """docs/app-store/fiche.<locale>.json. Limits: https://developer.apple.com/help/app-store-connect/reference/app-information/
    (keywords counted in bytes, the others in characters)."""

    LIMITS = {"name": 30, "subtitle": 30, "promotionalText": 170, "description": 4000}

    def setUp(self):
        self.files = {p.name: json.loads(p.read_text(encoding="utf-8")) for p in (ROOT / "docs" / "app-store").glob("fiche.*.json")}

    def fields(self, listing):
        return {**listing["appInfoLocalization"], **listing["appStoreVersionLocalization"]}

    def test_both_languages_fill_the_same_fields_of_the_same_version(self):
        self.assertEqual(self.files.keys(), {"fiche.en-US.json", "fiche.fr-FR.json"})
        filled = [({k: bool(v) for k, v in self.fields(f).items()}, f["version"]) for f in self.files.values()]
        self.assertEqual(filled[0], filled[1])
        for name, listing in self.files.items():
            self.assertEqual(name, f"fiche.{listing['locale']}.json")

    def test_the_texts_are_within_apples_limits(self):
        for name, listing in self.files.items():
            fields = self.fields(listing)
            for key, limit in self.LIMITS.items():
                with self.subTest(file=name, field=key):
                    self.assertTrue(0 < len(fields[key]) <= limit, len(fields[key]))
            self.assertTrue(0 < len(fields["keywords"].encode()) <= 100, name)

    def test_the_two_languages_have_the_same_sections_and_points(self):
        shapes = [[line[:1] == "•" for line in self.fields(f)["description"].splitlines()] for f in self.files.values()]
        self.assertEqual(shapes[0], shapes[1])


if __name__ == "__main__":
    unittest.main()
