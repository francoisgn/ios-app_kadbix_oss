#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""The live round-trip gate (LOT-015): Kadbix <-> KeePassXC (`keepassxc-cli`) or KeePass 2.62 (`exchange.cs.txt` on
Mono), black boxes (ADR 0002).

    gate.py keepassxc <new empty folder outside the repository> [--update]
    KEEPASS_DIR=<unpacked KeePass-2.62.zip> gate.py keepass <new empty folder outside the repository>

`--update` copies the files of `RoundTripFixtureTests` here once everything passed (then update MANIFEST.md). The text
below says KeePassXC; the KeePass run does the same with the edits KeePassLib offers.

1. Kadbix writes `k-*.kdbx` (every version, KDF, cipher, key type; special vaults) and the records of its model.
2. KeePassXC opens each one; its XML export must hold the same records, its attachments the same bytes.
3. KeePassXC edits a copy, `x-*.kdbx`; what it did not edit must not have changed.
4. Kadbix opens `x-*`: same records as KeePassXC's export. It edits and saves `kk-*.kdbx`.
5. KeePassXC opens `kk-*`: same records again.

A difference not in ACCEPTED fails the gate. Nothing but the files of the given folder is opened. Needs `swift`,
Python 3 and KeePassXC (KEEPASSXC_CLI, or the macOS application); throwaway passwords only.
"""
import collections
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ElementTree

from records import Records, hex_uuid, pool

HERE = pathlib.Path(__file__).resolve().parent
PACKAGE = HERE.parents[3]
CLI = os.environ.get("KEEPASSXC_CLI", "/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
PASSWORD = "kadbix-fixture-1"  # throwaway, the password of every fixture (keepassxc-2.7.10/MANIFEST.md)
XML_KEY = HERE.parent / "keepass-2.62/kdbx40-argon2d-aes-keyfile.keyx"
RAW_KEY = HERE.parent / "pykeepass/kdbx40-argon2d-chacha20-keyfile.key"
ZERO = "0" * 32
RETRIED = []  # rare refusals of KeePassXC to save, see `KeePassXC.cli`
TEAM = "Équipe 🚀 & <Ops>/"  # RoundTripScenario's group

# (path pattern, test, reason). The test gets the value Kadbix holds (None when it has none), the other app's, the path,
# and all of Kadbix's records. Only these differences pass; docs/lots/LOT-015-round-trip.md explains each.
DEFAULTS = {
    "IconID": {"0", "48"}, "UsageCount": {"0"}, "Expires": {"false"}, "IsExpanded": {"true"}, "EnableAutoType": {"null"},
    "EnableSearching": {"null"}, "LastTopVisibleEntry": {ZERO}, "AutoTypeEnabled": {"true"}, "DataTransferObfuscation": {"0"},
    "HistoryMaxItems": {"10"}, "HistoryMaxSize": {"6291456"}, "MaintenanceHistoryDays": {"365"}, "MasterKeyChangeForce": {"-1"},
    "MasterKeyChangeRec": {"-1"}, "ProtectTitle": {"false"}, "ProtectUserName": {"false"}, "ProtectPassword": {"true"},
    "ProtectURL": {"false"}, "ProtectNotes": {"false"}, "RecycleBinEnabled": {"true"}, "RecycleBinUUID": {ZERO},
    "EntryTemplatesGroup": {ZERO}, "LastSelectedGroup": {ZERO}, "LastTopVisibleGroup": {ZERO},
}
def lines(text):
    return text.replace("\r\n", "\n").replace("\r", "\n")


ACCEPTED = [
    (r"/(" + "|".join(DEFAULTS) + r")$", lambda k, o, p, _: k is None and o in DEFAULTS[p.rsplit("/", 1)[1]],
     "absent in Kadbix's file, KeePassXC shows its default"),
    (r"/(\w+Time|\w+Changed)$", lambda k, o, p, _: k is None, "absent time in Kadbix's file, KeePassXC shows the time it opened it"),
    (r"^meta/CustomDataTime/", lambda k, o, p, _: k is None, "vault custom data without a time: KeePassXC gives it one (a 4.1 feature)"),
    (r"/unknown/", lambda k, o, p, _: o is None, "content no KDBX schema knows: kept by Kadbix, dropped by KeePassXC"),
    (r"^file/(Outer|Inner)Field/", lambda k, o, p, _: o is None, "header field no specification knows: kept by Kadbix, dropped by KeePassXC"),
    (r"^file/Version$", lambda k, o, p, _: (k, o) == ("4.0", "4.1"), "saved as 4.1 by KeePassXC, which adds a 4.1 feature"),
    (r"/IconID$", lambda k, o, p, records: o == "0" and p.replace("/IconID", "/CustomIconUUID") in records, "an object with a custom icon: KeePassXC drops the standard icon number"),
    (r"/String/(Title|UserName|Password|URL|Notes)$", lambda k, o, p, _: k is None and o in ("plain:", "protected:"),
     "absent standard field, KeePassXC shows it empty"),
    (r"/CustomData/(_LAST_MODIFIED|KPXC_RANDOM_SLUG)$", lambda k, o, p, _: o, "KeePassXC's own custom data, new at each open or save"),
    (r"/(String/|Notes$)", lambda k, o, p, _: k and o and "\r" in k and "protected:" not in k and lines(k) == o,
     "KeePassXC's save turns the carriage returns of an unprotected value into line feeds"),
    (r"/String/", lambda k, o, p, _: k and o and o.startswith("protected:") and re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f]", "", k) == o,
     "control characters of a protected value: left out of KeePassXC's export, kept by its save (step 3)"),
]


def paths(group, prefix=""):
    """Each entry element with the path keepassxc-cli takes for it."""
    for entry in group.findall("Entry"):
        title = next((s.findtext("Value") or "" for s in entry.findall("String") if s.findtext("Key") == "Title"), "")
        yield entry, prefix + title
    for child in group.findall("Group"):
        yield from paths(child, prefix + (child.findtext("Name") or "") + "/")


def compare(name, kadbix, other, tally, ignore=lambda path: False, saved=False):
    """Number of differences that nothing accepts, printed. `saved`: `other` is a file the other app saved, read by
    Kadbix, and not an export."""
    count = 0
    for path in sorted(set(kadbix) | set(other)):
        left, right = kadbix.get(path), other.get(path)
        if left == right or ignore(path):
            continue
        if path.endswith("/fieldCount"):  # every field is compared by itself; the count only catches a repeated key
            shown = len([p for p in other if p.startswith(path[:-10] + "String/")])
            if right == str(shown):
                continue
        if right == "<not exported>":
            tally["attachment of a history item: not exportable, compared in step 3"] += 1
            continue
        reason = next((why for pattern, test, why in ACCEPTED
                       if re.search(pattern, path) and test(left, right, path, kadbix) and not (saved and "export" in why)), None)
        if reason:
            tally[reason] += 1
        else:
            count += 1
            print(f"KO {name}: {path}\n     kadbix {left!r:.150}\n     other  {right!r:.150}")
    return count


def titled(records, title):
    """The record path of the current entry with this title."""
    return next((path[:-len("/String/Title")] for path, value in records.items()
                 if path.endswith("/String/Title") and "/history/" not in path and value == "plain:" + title), None)


class KeePassXC:
    """KeePassXC through its command line."""
    name = "KeePassXC"

    def version(self):
        return subprocess.run([CLI, "--version"], capture_output=True, text=True, check=True).stdout.strip()

    def cli(self, command, database, *arguments, key, stdin="", options=()):
        keys, before = [], database.read_bytes()
        if "keyx" in key:
            keys += ["-k", str(XML_KEY)]
        if key == "pwraw":
            keys += ["-k", str(RAW_KEY)]
        typed = {"keyx": "", "emptykeyx": "\n"}.get(key, PASSWORD + "\n")
        if key == "keyx":
            keys.append("--no-password")
        run = subprocess.run([CLI, command, "-q", *keys, *options, str(database), *arguments], input=(typed + stdin).encode(),
                             capture_output=True, env={**os.environ, "LC_ALL": "en_US.UTF-8"}, check=False)
        if run.returncode != 0:
            RETRIED.append(f"{command} {database.name}: {run.stderr.decode(errors='replace').strip()}")
            if len(RETRIED) <= 3 and database.read_bytes() == before:
                return self.cli(command, database, *arguments, key=key, stdin=stdin, options=options)
            raise SystemExit(f"KO {command} {database.name} {arguments}: {run.stderr.decode(errors='replace').strip()}")
        return run.stdout

    def export(self, database, key):
        """KeePassXC's records of a file. The export writes a carriage return as is, which an XML parser would turn into a
        line feed: made a character reference first. Attachments: exported one by one, since the export gives `Ref="0"` to
        all of them; keepassxc-cli cannot export a history item's, which step 3 compares once KeePassXC has saved it."""
        xml = self.cli("export", database, key=key, options=["-f", "xml"]).replace(b"\r", b"&#13;")
        contents = {}
        scratch = database.with_suffix(".attachment")
        for entry, path in paths(ElementTree.fromstring(xml).find("Root/Group")):
            for name in [binary.findtext("Key") for binary in entry.findall("Binary")]:
                self.cli("attachment-export", database, path, name, str(scratch), key=key)
                contents["entry/" + hex_uuid(entry.findtext("UUID")), name] = scratch.read_bytes()
                scratch.unlink()
        return Records(xml, lambda value, path, name: contents.get((path, name))).records

    def edit(self, database, key, before):
        """Edits a copy as a user would, with every kind of write keepassxc-cli has."""
        def has(title):
            return titled(before, title) is not None
        attachment = database.with_suffix(".import")
        attachment.write_bytes(bytes(range(255, -1, -1)))
        self.cli("mkdir", database, "XC group", key=key)
        self.cli("add", database, "XC group/XC entry", key=key, stdin="xc pass é\n",
            options=["-u", "xc user", "--url", "https://xc.invalid", "--notes", "xc notes é", "-p"])
        self.cli("add", database, "XC group/XC gone", key=key, options=["-u", "gone"])
        self.cli("rm", database, "XC group/XC gone", key=key)
        target = edited_title(before)
        path = (TEAM if target == "One-time codes" else "") + target
        self.cli("edit", database, path, key=key, stdin="changed in xc ü\n", options=["-u", "xc renamed user", "-p"])
        self.cli("attachment-import", database, path, "from xc.bin", str(attachment), key=key)
        attachment.unlink()
        if has("Rich entry"):
            self.cli("attachment-rm", database, TEAM + "Rich entry", "same content.bin", key=key)
            self.cli("mv", database, TEAM + "Restored", "XC group", key=key)
            self.cli("rm", database, "Recycle Bin/In the bin", key=key)  # in the bin already: removed for good
            self.cli("rmdir", database, TEAM + "Empty group", key=key)


class KeePass:
    """KeePass 2.62 through our own program on its public KeePassLib API."""
    name = "KeePass"

    def __init__(self, folder):
        source = pathlib.Path(os.environ["KEEPASS_DIR"]) / "KeePass.exe"
        self.program = folder / "keepass" / "exchange.exe"
        self.program.parent.mkdir()
        shutil.copyfile(source, self.program.with_name("KeePass.exe"))
        shutil.copyfile(HERE / "exchange.cs.txt", self.program.with_suffix(".cs"))
        subprocess.run(["mcs", "-nologo", "-out:exchange.exe", "-r:KeePass.exe", "-r:System.Drawing.dll", "exchange.cs"],
                       cwd=self.program.parent, check=True)

    def version(self):
        return "2.62 (check the SHA-256 of the zip, ../keepass-2.62/MANIFEST.md)"

    def run(self, command, database, argument, key):
        keys = {"pw": [f"password:{PASSWORD}"], "pwkeyx": [f"password:{PASSWORD}", f"keyfile:{XML_KEY}"],
                "keyx": [f"keyfile:{XML_KEY}"], "pwraw": [f"password:{PASSWORD}", f"keyfile:{RAW_KEY}"],
                "emptykeyx": ["password:", f"keyfile:{XML_KEY}"]}[key]
        done = subprocess.run(["mono", str(self.program), command, str(database), str(argument), *keys],
                              capture_output=True, text=True, check=False)
        if done.returncode != 0:
            raise SystemExit(f"KO {command} {database.name}: {done.stderr.strip()}")

    def export(self, database, key):
        target = database.with_suffix(".export.xml")
        self.run("export", database, target, key)
        xml = target.read_bytes()
        contents = pool(xml)
        return Records(xml, lambda value, path, name: contents.get(value.get("Ref"))).records

    def edit(self, database, key, before):
        self.run("edit", database, edited_title(before), key)


def edited_title(records):
    return next(title for title in ("One-time codes", "Bare entry", "Edge entry", "Sample login") if titled(records, title))


def changed_groups(before, after):
    """The groups KeePassXC's edits took a child from, or gave one: it stamps them as modified."""
    return "|".join({path.split("/")[1] for path in before if path.startswith("group/") and path.endswith(("/entries", "/groups"))
                     and before[path] != after.get(path)} or {"none"})


def edits(before, after):
    """What `edit` changes: patterns of the paths that may differ, and the records that must be there."""
    target = titled(after, edited_title(before))
    added = titled(after, "XC entry")
    size = "256:" + hashlib.sha256(bytes(range(255, -1, -1))).hexdigest()
    must = {target + "/String/UserName": "plain:xc renamed user", target + "/String/Password": "protected:changed in xc ü",
            target + "/Binary/from xc.bin": size, added + "/String/Password": "protected:xc pass é",
            added + "/String/Notes": "plain:xc notes é", added + "/String/URL": "plain:https://xc.invalid"}
    patterns = [r"^deleted/", r"^meta/RecycleBin", r"/(entries|groups)$", "^" + added + "/", r"/LastAccessTime$",
                f"^group/({changed_groups(before, after)})/LastModificationTime$"]
    for path in after:  # the group KeePassXC made, and the bin when there was none
        if path.startswith("group/") and path.endswith("/Name") and path not in before:
            patterns.append("^" + path[:-4])
    gone = titled(after, "XC gone")
    patterns += ["^" + gone + "/"] if gone else []
    count = int(before[target + "/historyCount"])
    patterns.append(f"^{target}/(String/(UserName|Password)|Binary/from xc.bin|LastModificationTime|historyCount|history/[{count}-9]/)")
    for title, changed in (("Rich entry", r"Binary/same content.bin|LastModificationTime|historyCount"),
                           ("Restored", r"PreviousParentGroup|LocationChanged|LastModificationTime|historyCount|history/0/.*"), ("In the bin", "")):
        if entry := titled(before, title):
            patterns.append(f"^{entry}/({changed})" + ("$" if changed else ""))
            if title == "Rich entry":
                patterns.append(f"^{entry}/history/[{before[entry + '/historyCount']}-9]/")
    empty = next((path[:-4] for path, value in before.items() if path.endswith("/Name") and value == "Empty group"), None)
    patterns += ["^" + empty] if empty else []
    return re.compile("|".join(patterns)), must


def misplaced(name, before, after):
    """Groups whose children are not the same, in the same order, once what `edit` adds, moves and removes is left out."""
    known = {path.split("/")[1] for path in before if path.count("/") == 2}
    left_out = {(titled(before, title) or "/").split("/")[1] for title in ("Restored", "In the bin")}
    left_out |= {path.split("/")[1] for path, value in before.items() if path.endswith("/Name") and value == "Empty group"}
    count = 0
    for path in before:
        if path.startswith("group/") and path.endswith(("/entries", "/groups")) and path.split("/")[1] not in left_out:
            old, new = ([uuid for uuid in records.get(path, "").split(",") if uuid in known - left_out] for records in (before, after))
            if old != new:
                count += 1
                print(f"KO {name}: {path}: {old} became {new}")
    return count


def swift(step, folder):
    run = subprocess.run(["swift", "test", "--package-path", str(PACKAGE), "--filter", f"RoundTripExchangeTests/{step}"],
                         env={**os.environ, "KADBIX_ROUNDTRIP_DIR": str(folder)}, capture_output=True, text=True, check=False)
    if run.returncode != 0 or "with 1 test" not in run.stdout + run.stderr:
        raise SystemExit(f"KO swift {step}\n" + (run.stdout + run.stderr)[-3000:])
    print(f"ok Kadbix: {step}")


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def probe(name, kadbix, other):
    """A protected element no schema knows: an app that does not unmask it reads every later protected value wrong
    (KDBX-NOTES G10). Reported, not a failure: only a third application could have put it in the vault."""
    wrong = [path for path, value in kadbix.items() if "/String/" in path and other.get(path) != value]
    print(f"probe {name}: {len(wrong)} values misread by the other app after an unknown protected element")


def gate(app, folder):
    print(f"{app.name} {app.version()}")
    swift("write", folder)
    tally, total = collections.Counter(), 0
    files = [(file.stem[1:], file.stem.rsplit("-", 1)[1]) for file in sorted(folder.glob("k-*.kdbx")) if "probe" not in file.stem]

    def records(prefix, name):
        return load(folder / f"{prefix}{name}.records.json")

    def database(prefix, name):
        return folder / f"{prefix}{name}.kdbx"

    def step(title, check):
        failures = sum(check(name, key) for name, key in files)
        print(f"{'KO' if failures else 'ok'} {title}: {len(files)} files, {failures} differences")
        return failures

    def read(prefix):
        return lambda name, key: compare(prefix + name, records(prefix, name), app.export(database(prefix, name), key), tally,
                                         ignore=lambda path: path.startswith("file/"))

    def unchanged(name, key):
        before, after = records("k", name), records("x", name)
        allowed, must = edits(before, after)
        missing = [f"KO x{name}: {app.name}'s edit {path} reads {after.get(path)!r}" for path, value in must.items()
                   if after.get(path) != value]
        print(*missing, sep="\n", end="\n" if missing else "")
        return len(missing) + misplaced("x" + name, before, after) + compare("x" + name, before, after, tally, ignore=allowed.search, saved=True)

    total += step(f"{app.name} reads what Kadbix wrote", read("k"))
    probe("-probesecret-pw", records("k", "-probesecret-pw"), app.export(database("k", "-probesecret-pw"), "pw"))
    for name, key in files:
        shutil.copyfile(database("k", name), database("x", name))
        app.edit(database("x", name), key, records("k", name))
    swift("reread", folder)
    total += step(f"what {app.name} did not edit is unchanged after its save", unchanged)
    total += step(f"Kadbix reads what {app.name} saved", read("x"))
    total += step(f"{app.name} reads it again after Kadbix edited and saved it", read("kk"))
    for refusal in RETRIED:
        print(f"warn KeePassXC refused a write, its file unchanged; done again: {refusal}")
    for reason, count in sorted(tally.items()):
        print(f"accepted {count:6} {reason}")
    return total


def update(folder):
    """The fixed files and their records as Kadbix has them, which the gate has just compared with the other app's."""
    names = [prefix + name for name in (HERE / "names.txt").read_text(encoding="utf-8").split() for prefix in ("k-", "x-")]
    for name in names:
        shutil.copyfile(folder / f"{name}.kdbx", HERE / f"{name}.kdbx")
        text = json.dumps(load(folder / f"{name}.records.json"), ensure_ascii=False, indent=0, sort_keys=True) + "\n"
        (HERE / f"{name}.json").write_text(text, encoding="utf-8")
    print(f"ok {len(names)} fixed files updated: update MANIFEST.md")


def main():
    sys.stdout.reconfigure(line_buffering=True)
    if len(sys.argv) < 3 or sys.argv[1] not in {"keepassxc", "keepass"} or sys.argv[3:] not in ([], ["--update"]):
        raise SystemExit(__doc__)
    work = pathlib.Path(sys.argv[2]).resolve()
    work.mkdir(parents=True, exist_ok=True)
    if any(work.iterdir()):
        raise SystemExit(f"KO {work} is not empty")
    app = KeePassXC() if sys.argv[1] == "keepassxc" else KeePass(work)
    failures = gate(app, work)
    if not failures and sys.argv[3:]:
        update(work)
    raise SystemExit(1 if failures else 0)


if __name__ == "__main__":
    main()
