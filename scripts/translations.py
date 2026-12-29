#!/usr/bin/env python3
"""Writes the translations of docs/l10n/<language>.json into the app's String Catalogs (#305).

Usage: translations.py apply|check [--strict] [--applied] [--root DIR]
  apply      write every translation, list what is missing; nothing is written when a translation is wrong
  check      the same lists, nothing written
  --strict   a missing translation fails
  --applied  a catalog that differs from the files fails
Exit codes: 0 done; 1 a translation is wrong (placeholders, empty), or --strict / --applied failed.

One file per language, `{"InfoPlist": {key: text}, "Localizable": {key: text}}`, is what a translator edits. The catalogs
are the build's input: running it again after other strings landed writes the same thing. French and English live in
the catalogs only. In a right-to-left language each value (%@) is isolated, so that a user name, a URL or a file name
keeps its own direction (Unicode UAX #9, FSI U+2068 and PDI U+2069); not in a text that is stored in the vault (STORED).
"""

import argparse
import json
import pathlib
import re
import sys

CATALOGS = {
    "InfoPlist": pathlib.Path("App/Kadbix/InfoPlist.xcstrings"),
    "Localizable": pathlib.Path("App/Kadbix/Localizable.xcstrings"),
}
SOURCES = pathlib.Path("docs/l10n")
RIGHT_TO_LEFT = {"ar"}
# Written in the vault, not only shown: no invisible character. The name proposed for the group of an import (#252).
STORED = {"Import %@ %@"}
PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?(@|l{0,2}[du]|\.?\d*l?f)|%%")


def placeholders(text):
    """The arguments a format reads, by position: {1: "@", 2: "@"}; None when one is read twice."""
    found = {}
    for index, match in enumerate((m for m in PLACEHOLDER.finditer(text) if m.group(0) != "%%"), start=1):
        position = int(match.group(1) or index)
        if position in found:
            return None
        found[position] = match.group(2)
    return found


def isolated(text):
    return PLACEHOLDER.sub(lambda m: m.group(0) if m.group(0) == "%%" else f"\u2068{m.group(0)}\u2069", text)


def english(key, entry):
    return entry.get("localizations", {}).get("en", {}).get("stringUnit", {}).get("value", key)


def dump(catalog, like):
    """The catalog as text, laid out as `like` was: Xcode writes `"key" : value`, other tools `"key": value`."""
    colon = " : " if '"strings" : {' in like else ": "
    text = json.dumps(catalog, ensure_ascii=False, indent=2, separators=(",", colon))
    return text + ("\n" if like.endswith("\n") else "")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Writes docs/l10n/<language>.json into the String Catalogs.")
    parser.add_argument("action", choices=["apply", "check"])
    parser.add_argument("--strict", action="store_true", help="a missing translation fails")
    parser.add_argument("--applied", action="store_true", help="a catalog that differs from the files fails")
    parser.add_argument("--root", type=pathlib.Path, default=pathlib.Path(__file__).resolve().parent.parent)
    args = parser.parse_args(argv)

    before = {name: (args.root / path).read_text(encoding="utf-8") for name, path in CATALOGS.items()}
    catalogs = {name: json.loads(text) for name, text in before.items()}
    wrong = missing = 0
    for source in sorted((args.root / SOURCES).glob("*.json")):
        language = source.stem
        texts = json.loads(source.read_text(encoding="utf-8"))
        for name, catalog in catalogs.items():
            strings, translated = catalog["strings"], texts.get(name, {})
            for key in sorted(translated.keys() - strings.keys()):
                print(f"{language}: not in the catalog: {name}: {key}")
            for key, entry in strings.items():
                text = translated.get(key)
                if text is None:
                    missing += 1
                    print(f"{language}: missing: {name}: {key}")
                elif not text.strip() or placeholders(text) != placeholders(english(key, entry)):
                    wrong += 1
                    print(f"{language}: wrong placeholders or empty: {name}: {key}")
                else:
                    value = isolated(text) if language in RIGHT_TO_LEFT and key not in STORED else text
                    places = entry.setdefault("localizations", {})
                    places[language] = {"stringUnit": {"state": "translated", "value": value}}
                    entry["localizations"] = dict(sorted(places.items()))

    print(f"{missing} missing, {wrong} wrong")
    if wrong:
        return 1
    after = {name: dump(catalog, before[name]) for name, catalog in catalogs.items()}
    changed = [name for name in catalogs if after[name] != before[name]]
    if args.action == "apply":
        for name in changed:
            (args.root / CATALOGS[name]).write_text(after[name], encoding="utf-8")
    elif args.applied and changed:
        print(f"run scripts/translations.py apply: {', '.join(changed)}")
        return 1
    return 1 if args.strict and missing else 0


if __name__ == "__main__":
    sys.exit(main())
