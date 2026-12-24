#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""The live round-trip gate (LOT-015): Kadbix <-> KeePassXC (`keepassxc-cli`) or KeePass 2.62 (`exchange.cs.txt` on
Mono), black boxes (ADR 0002).

    gate.py keepassxc <new empty folder outside the repository> [--update]
    KEEPASS_DIR=<unpacked KeePass-2.62.zip> gate.py keepass <new empty folder outside the repository>

1. Kadbix writes `k-*.kdbx` (every version, KDF, cipher, key type; special vaults) and the records of its model.
2. The app opens each one; its XML export must hold the same records, its attachments the same bytes.
3. The app edits and saves a copy, `x-*.kdbx`; Kadbix opens it: what the app did not edit must not have changed.
4. Kadbix's records of `x-*` must be those of the app's own export.
5. Kadbix edits and saves it, `kk-*.kdbx`: the app's export must hold the same records.
6. The app saves a copy of that, `y-*.kdbx`; Kadbix opens it: nothing but the app's edit may have changed. This is where
   an attachment of a history item is seen as the app read it from Kadbix's second save.

A difference fails the gate unless a rule of the app's list accepts it, in that step and that direction. Nothing but the
files of the given folder is opened. `--update` copies the files of `names.txt` here once everything passed (then update
MANIFEST.md). Needs `swift`, Python 3 and the app (KEEPASSXC_CLI, or the macOS application); throwaway passwords only.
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

sys.dont_write_bytecode = True  # this folder is copied into the test bundle
from records import Records, hex_uuid, pool  # noqa: E402

HERE = pathlib.Path(__file__).resolve().parent
PACKAGE = HERE.parents[3]
CLI = os.environ.get("KEEPASSXC_CLI", "/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
PASSWORD = "kadbix-fixture-1"  # throwaway, the password of every fixture (keepassxc-2.7.10/MANIFEST.md)
XML_KEY = HERE.parent / "keepass-2.62/kdbx40-argon2d-aes-keyfile.keyx"
RAW_KEY = HERE.parent / "pykeepass/kdbx40-argon2d-chacha20-keyfile.key"
# Key type -> password (None: no password), key file. As `RoundTripCase.KeyType`.
KEYS = {"pw": (PASSWORD, None), "pwkeyx": (PASSWORD, XML_KEY), "keyx": (None, XML_KEY), "pwraw": (PASSWORD, RAW_KEY),
        "emptykeyx": ("", XML_KEY), "unipw": ("é 日本 " + PASSWORD, None)}
ZERO = "0" * 32
STANDARD = ("Title", "UserName", "Password", "URL", "Notes")

# What KeePassXC shows for an element the file does not have.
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


def keys_of(order):
    return order.split(" | ") if order else []


def reordered(k, o, p):
    """KeePassXC orders each list its own way, by key or not; it adds the standard fields an entry lacks, and its own custom data."""
    added = {"String": STANDARD, "Binary": (), "CustomData": ("_LAST_MODIFIED", "KPXC_RANDOM_SLUG")}[p.rsplit("/", 1)[1]]
    before, after = keys_of(k), keys_of(o)
    return sorted(before) == sorted(key for key in after if key in before or key not in added) and after != before


def shows_meta_flag(k, o, p, records):
    """A standard field stored in clear, shown protected because `Meta/MemoryProtection` says so."""
    name = p.rsplit("/", 1)[1]
    return bool(k and o) and k.startswith("plain:") and o == "protected:" + k[6:] and records.get("meta/Protect" + name) == "true"


# Rules of KeePassXC: (steps, path pattern, test, reason). The test gets the value on Kadbix's side (None when there is
# none), the other one, the path, and all records of Kadbix's side. Steps 2 and 3 compare with the model Kadbix wrote:
# None there means that the file has no such element. In steps 4 to 6 nothing may be missing on Kadbix's side.
# docs/lots/LOT-015-round-trip.md, "Intended differences", has one row for each.
KEEPASSXC = [
    ({2, 3}, r"/(" + "|".join(DEFAULTS) + r")$", lambda k, o, p, _: k is None and o in DEFAULTS[p.rsplit("/", 1)[1]],
     "absent in Kadbix's file: KeePassXC gives its default"),
    ({2, 3}, r"/(\w+Time|\w+Changed)$", lambda k, o, p, _: k is None and o, "absent time in Kadbix's file: KeePassXC gives the time it opened it"),
    ({2, 3}, r"^meta/CustomDataTime/", lambda k, o, p, _: k is None, "vault custom data without a time: KeePassXC gives it one (a 4.1 feature)"),
    ({2, 3}, r"/String/(" + "|".join(STANDARD) + ")$", lambda k, o, p, _: k is None and o in ("plain:", "protected:"),
     "absent standard field: KeePassXC gives an empty one"),
    ({2, 3}, r"/order/", lambda k, o, p, _: reordered(k, o, p), "KeePassXC writes fields and attachments sorted by key, custom data in an order of its own"),
    ({2, 3}, r"/IconID$", lambda k, o, p, records: k and o == "0" and p.replace("/IconID", "/CustomIconUUID") in records,
     "an object with a custom icon: KeePassXC drops the standard icon number"),
    ({2, 3}, r"/unknown/", lambda k, o, p, _: o is None, "content no KDBX schema knows: dropped by KeePassXC"),
    ({2, 3}, r"^meta/MasterKeyChangeForceOnce$", lambda k, o, p, _: o is None, "MasterKeyChangeForceOnce: dropped by KeePassXC"),
    ({2, 3}, r"/String/(" + "|".join(STANDARD) + ")$", shows_meta_flag,
     "standard field: KeePassXC protects it as Meta/MemoryProtection says, whatever its own flag"),
    ({3}, r"/BinaryFlag/", lambda k, o, p, _: (k, o) == ("0", "1"), "KeePassXC marks every attachment as protected in memory"),
    ({3}, r"^pool/", lambda k, o, p, _: o is None, "attachment content nothing refers to: dropped by KeePassXC"),
    ({3}, r"^file/(Outer|Inner)Field/", lambda k, o, p, _: o is None, "header field no specification knows: dropped by KeePassXC"),
    ({3}, r"^file/Version$", lambda k, o, p, _: (k, o) == ("4.0", "4.1"), "saved as 4.1 by KeePassXC, which adds a 4.1 feature"),
    ({3}, r"/(String/|Notes$)", lambda k, o, p, records: k and o and "\r" in k and not k.startswith("protected:")
     and (lines(k) == o or shows_meta_flag(lines(k), o, p, records)),
     "carriage returns of an unprotected value: line feeds after KeePassXC's save"),
    ({2, 3, 4, 5, 6}, r"/CustomData/_LAST_MODIFIED$", lambda k, o, p, _: o, "KeePassXC's own custom data, new at each open"),
    ({3, 6}, r"^meta/CustomData(Time)?/KPXC_RANDOM_SLUG$", lambda k, o, p, _: o, "KeePassXC's own custom data, new at each save"),
    ({4, 5, 6}, r"/order/CustomData$", lambda k, o, p, _: k and o and sorted(keys_of(k)) == sorted(keys_of(o)),
     "custom data: KeePassXC writes the items in another order each time"),
    # What its export does not say, which steps 3 and 6 compare in the files it saves.
    ({2, 4, 5}, r"/String/", lambda k, o, p, _: k and k.startswith("protected:") and o == re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f]", "", k) != k,
     "not in the export (steps 3 and 6): control characters of a protected value"),
    ({2, 4, 5}, r"/history/\d+/Binary/", lambda k, o, p, _: k and o == "<not exported>", "not in the export (steps 3 and 6): attachment of a history item"),
    ({2, 4, 5}, r"/BinaryFlag/|^pool/", lambda k, o, p, _: o is None, "not in the export (Kadbix's own read-back, step 1): attachment flag, content nothing refers to"),
]


class Comparison:
    """Compares records under one app's rules; counts what each rule accepted, by step."""

    def __init__(self, rules):
        self.rules = rules
        self.tally = collections.Counter()
        self.shown = collections.Counter()

    def reason(self, step, path, kadbix, left, right):
        return next((why for steps, pattern, test, why in self.rules
                     if step in steps and re.search(pattern, path) and test(left, right, path, kadbix)), None)

    def compare(self, name, step, kadbix, other, ignore=lambda path: False):
        """Number of differences that no rule accepts; of each kind, the first three are printed."""
        count = 0
        for path in sorted(set(kadbix) | set(other)):
            left, right = kadbix.get(path), other.get(path)
            if left == right or ignore(path):
                continue
            reason = self.reason(step, path, kadbix, left, right)
            if reason:
                self.tally[step, reason] += 1
                continue
            count += 1
            kind = step, re.sub(r"[0-9A-F]{32}|/\d+", "*", path)
            self.shown[kind] += 1
            if self.shown[kind] <= 3:
                print(f"KO step {step} {name}: {path}\n     kadbix {left!r:.150}\n     other  {right!r:.150}")
        return count


def titled(records, title):
    """The record path of the current entry with this title."""
    return next((path[:-len("/String/Title")] for path, value in records.items() if path.endswith("/String/Title")
                 and "/history/" not in path and value in ("plain:" + title, "protected:" + title)), None)


def named(records, name):
    """The record path of the group with this name."""
    return next((path[:-len("/Name")] for path, value in records.items()
                 if path.startswith("group/") and path.endswith("/Name") and value == name), None)


def edited_title(records):
    return next(title for title in ("One-time codes", "References", "Bare entry", "Edge entry", "Sample login") if titled(records, title))


def paths(group, prefix=""):
    """Each entry element with the path keepassxc-cli takes for it."""
    for entry in group.findall("Entry"):
        title = next((s.findtext("Value") or "" for s in entry.findall("String") if s.findtext("Key") == "Title"), "")
        yield entry, prefix + title
    for child in group.findall("Group"):
        yield from paths(child, prefix + (child.findtext("Name") or "") + "/")


class KeePassXC:
    """KeePassXC through its command line."""
    name = "KeePassXC"
    rules = KEEPASSXC

    def __init__(self):
        self.refused = []

    def version(self):
        return subprocess.run([CLI, "--version"], capture_output=True, text=True, check=True).stdout.strip()

    def cli(self, command, database, *arguments, key, stdin="", options=()):
        password, key_file = KEYS[key]
        keys = ["-k", str(key_file)] if key_file else []
        if password is None:
            keys.append("--no-password")
        typed = "" if password is None else password + "\n"
        before = database.read_bytes()
        run = subprocess.run([CLI, command, "-q", *keys, *options, str(database), *arguments], input=(typed + stdin).encode(),
                             capture_output=True, check=False)
        if run.returncode == 0:
            return run.stdout
        said = run.stderr.decode(errors="replace").strip()
        # The rare refusal of a ChaCha20 save, "cannot process data of size 0", in the application's language.
        if re.search(r"\b0\W*$", said) and database.read_bytes() == before and len(self.refused) < 20:
            self.refused.append(f"{command} {database.name}: {said}")
            return self.cli(command, database, *arguments, key=key, stdin=stdin, options=options)
        raise SystemExit(f"KO {command} {database.name} {arguments}: {said}")

    def xml(self, database, key):
        """The export. It writes a carriage return as is, which an XML parser would turn into a line feed: made a
        character reference first."""
        return self.cli("export", database, key=key, options=["-f", "xml"]).replace(b"\r", b"&#13;")

    def export(self, database, key):
        """The records of a file. Attachments are exported one by one, since the export gives `Ref="0"` to all of them;
        keepassxc-cli cannot export a history item's."""
        xml = self.xml(database, key)
        contents = {}
        scratch = database.with_suffix(".attachment")
        for entry, path in paths(ElementTree.fromstring(xml).find("Root/Group")):
            for name in [binary.findtext("Key") for binary in entry.findall("Binary")]:
                self.cli("attachment-export", database, path, name, str(scratch), key=key)
                contents["entry/" + hex_uuid(entry.findtext("UUID")), name] = scratch.read_bytes()
                scratch.unlink()

        def binary(_value, path, name):
            if "/history/" in path:
                return None
            return contents[path, name]
        return Records(xml, binary).records

    def bin_name(self, database, key):
        """The recycle bin's name: KeePassXC names the one it makes in the application's language."""
        document = ElementTree.fromstring(self.xml(database, key))
        uuid = document.findtext("Meta/RecycleBinUUID")
        return next(group.findtext("Name") for group in document.iter("Group") if group.findtext("UUID") == uuid)

    def edit(self, database, key, before):
        """Edits a copy as a user would, with every kind of write keepassxc-cli has: `edits` says what must come out."""
        def run(command, *arguments, stdin="", options=()):
            self.cli(command, database, *arguments, key=key, stdin=stdin, options=options)
        attachment = database.with_suffix(".import")
        attachment.write_bytes(ATTACHMENT)
        located = {"entry/" + hex_uuid(entry.findtext("UUID")): path
                   for entry, path in paths(ElementTree.fromstring(self.xml(database, key)).find("Root/Group"))}
        target = located[titled(before, edited_title(before))]
        run("mkdir", "XC group")
        run("add", "XC group/XC entry", stdin="xc pass é\n",
            options=["-u", "xc user", "--url", "https://xc.invalid", "--notes", "xc notes é", "-p"])
        # An entry and a group, deleted to the bin, then for good.
        run("add", "XC group/XC gone", options=["-u", "gone"])
        run("rm", "XC group/XC gone")
        recycle_bin = self.bin_name(database, key)
        run("rm", recycle_bin + "/XC gone")
        run("mkdir", "XC old")
        run("rmdir", "XC old")
        run("rmdir", recycle_bin + "/XC old")
        run("edit", target, stdin="changed in xc ü\n", options=["-u", "xc renamed user", "-p"])
        run("attachment-import", target, "from xc.bin", str(attachment))
        attachment.unlink()
        run("mv", target, "XC group")
        if rich := titled(before, "Rich entry"):
            run("attachment-rm", located[rich], "same content.bin")
            run("rm", located[titled(before, "In the bin")])  # in the bin already: for good
            run("rmdir", located[rich].rsplit("/", 1)[0] + "/Empty group")

    def touch(self, database, key):
        """One more save, after one small edit."""
        self.cli("mkdir", database, LAST_GROUP, key=key)


class KeePass:
    """KeePass 2.62 through our own program on its public KeePassLib API. Not run yet. No rule: every difference is
    printed, to be classified (a bug, a gap for KDBX-NOTES, or a rule with its steps and its reason)."""
    name = "KeePass"
    rules = []
    refused = ()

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
        password, key_file = KEYS[key]
        keys = ([] if password is None else [f"password:{password}"]) + ([f"keyfile:{key_file}"] if key_file else [])
        done = subprocess.run(["mono", str(self.program), command, str(database), str(argument), *keys],
                              capture_output=True, text=True, check=False)
        if done.returncode != 0:
            raise SystemExit(f"KO {command} {database.name}: {done.stderr.strip()}")

    def export(self, database, key):
        target = database.with_suffix(".export.xml")
        self.run("export", database, target, key)
        xml = target.read_bytes()
        contents = pool(xml)
        # Every attachment is in KeePass's export: one it does not have is lost, never "not exported".
        return Records(xml, lambda value, path, name: contents.get(value.get("Ref"), b"<missing in KeePass's export>")).records

    def edit(self, database, key, before):
        self.run("edit", database, edited_title(before), key)

    def touch(self, database, key):
        self.run("touch", database, LAST_GROUP, key)


ATTACHMENT = bytes(range(255, -1, -1))
LAST_GROUP = "Last group"


def problems(name, checks):
    """Prints each message whose check is false; their number."""
    failed = [message for passed, message in checks if not passed]
    print(*[f"KO step 3 {name}: {message}" for message in failed], sep="\n", end="\n" if failed else "")
    return len(failed)


def edits(name, app, before, after, comparison):
    """Step 3. What `edit` did: the number of its results that are wrong, and the paths it may have changed."""
    target = titled(before, edited_title(before))
    rich, binned = titled(before, "Rich entry"), titled(before, "In the bin")
    group, added = named(after, "XC group"), titled(after, "XC entry")
    empty = named(before, "Empty group") if rich else None
    if not (target and group and added):
        return problems(name, [(False, f"{app.name}'s group or entry is not there")]), re.compile("^")
    text = {target + "/String/UserName": "xc renamed user", target + "/String/Password": "changed in xc ü",
            added + "/String/Password": "xc pass é", added + "/String/Notes": "xc notes é", added + "/String/URL": "https://xc.invalid",
            added + "/String/UserName": "xc user"}
    checks = [(after.get(path, ":").split(":", 1)[1] == value, f"{path} reads {after.get(path)!r}") for path, value in text.items()]
    content = f"{len(ATTACHMENT)}:{hashlib.sha256(ATTACHMENT).hexdigest()}"
    checks.append((after.get(target + "/Binary/from xc.bin") == content, "the attachment added is wrong"))
    uuid = target.split("/")[1]
    checks.append((uuid in after.get(group + "/entries", "").split(","), "the entry moved is not in the group"))
    # Deletions: the earlier ones first and unchanged, then the ones made here.
    count = len([path for path in before if re.search(r"^deleted/\d+$", path)])
    gone = [after[f"deleted/{index}"][:32] for index in range(count, len([p for p in after if re.search(r"^deleted/\d+$", p)]))]
    expected = 2 + (1 if rich else 0)
    checks.append((len(gone) == len(set(gone)) == expected, f"{len(gone)} new deletions logged, not {expected}"))
    checks.append((not any(f"entry/{one}/UUID" in after or f"group/{one}/Name" in after for one in gone), "a deleted object is still there"))
    checks.append((titled(after, "XC gone") is None and named(after, "XC old") is None, "an object deleted for good is still there"))
    if rich:
        checks.append((binned.split("/")[1] in gone, "the entry deleted from the bin is not logged"))
        checks.append((rich + "/Binary/same content.bin" not in after, "the attachment removed is still there"))
    patterns = [f"^{group}/", f"^{added}/", f"^({changed_groups(before, after)})/(LastModificationTime|LastAccessTime|entries|groups)$"]
    patterns += [rf"^deleted/{index}$" for index in range(count, count + len(gone))]
    patterns += [f"^{binned}/", f"^{empty}/(PreviousParentGroup|LocationChanged|LastModificationTime|LastAccessTime)$"] if rich else []
    if before.get("meta/RecycleBinUUID", ZERO) == ZERO:  # no bin before: the app made one
        made = "group/" + after.get("meta/RecycleBinUUID", ZERO)
        checks.append((made + "/Name" in after, "the recycle bin made is not there"))
        patterns += [r"^meta/RecycleBin(UUID|Changed)$", f"^{made}/"]
    failures = problems(name, checks)
    for entry, changed in ((target, "String/(UserName|Password)|Binary(Flag)?/from xc.bin|order/Binary|PreviousParentGroup|LocationChanged"),
                           (rich, "Binary(Flag)?/same content.bin|order/Binary")):
        if entry:
            items = int(before[entry + "/historyCount"])
            patterns.append(f"^{entry}/({changed}|LastModificationTime|LastAccessTime|historyCount)$")
            patterns += [f"^{entry}/history/{index}/" for index in range(items, int(after[entry + "/historyCount"]))]
            # The first new history item is the entry as it was.
            old = {f"{entry}/{path.removeprefix(entry + '/')}": value for path, value in before.items()
                   if path.startswith(entry + "/") and not path.startswith(entry + "/history")}
            prefix = f"{entry}/history/{items}/"
            new = {f"{entry}/{path.removeprefix(prefix)}": value for path, value in after.items() if path.startswith(prefix)}
            settings = {path: value for path, value in before.items() if path.startswith("meta/")}
            failures += comparison.compare(name + " (new history item)", 3, {**settings, **old}, {**settings, **new},
                                           ignore=lambda path: path.endswith(("/LastAccessTime", "/historyCount")))
            failures += problems(name, [(new, f"{entry} has no new history item")])
            # A later one holds states between the app's edits: each attachment is the entry's, before or after them.
            later = {path: value for path, value in after.items() if (at := re.match(rf"{entry}/history/(\d+)/Binary/", path)) and int(at[1]) > items}
            failures += problems(name, [(value in (before.get(own := f"{entry}/Binary/{path.split('/Binary/', 1)[1]}"), after.get(own)),
                                         f"{path} is not the entry's") for path, value in later.items()])
    return failures, re.compile("|".join(patterns))


def changed_groups(before, after):
    """The groups the edits took a child from, or gave one."""
    return "|".join({path.rsplit("/", 1)[0] for path in set(before) | set(after)
                     if path.startswith("group/") and path.endswith(("/entries", "/groups"))
                     and before.get(path) != after.get(path)} or {"none"})


def misplaced(name, before, after):
    """Groups whose children are not the same, in the same order, once what `edit` adds, moves and removes is left out."""
    known = {path.split("/")[1] for path in before if re.search(r"^(entry|group)/\w+/", path)}
    moved = [titled(before, edited_title(before)), titled(before, "In the bin"), named(before, "Empty group")]
    left = known - {path.split("/")[1] for path in moved if path}
    lists = {path for path in before if path.startswith("group/") and path.endswith(("/entries", "/groups"))}
    checks = []
    for path in sorted(lists):
        old, new = ([uuid for uuid in records.get(path, "").split(",") if uuid in left] for records in (before, after))
        checks.append((old == new, f"{path}: {old} became {new}"))
    return problems(name, checks)


def swift(step, folder):
    run = subprocess.run(["swift", "test", "--package-path", str(PACKAGE), "--filter", f"RoundTripExchangeTests/{step}"],
                         env={**os.environ, "KADBIX_ROUNDTRIP_DIR": str(folder)}, capture_output=True, text=True, check=False)
    if run.returncode != 0 or "with 1 test" not in run.stdout + run.stderr:
        raise SystemExit(f"KO swift {step}\n" + (run.stdout + run.stderr)[-3000:])
    print(f"ok Kadbix: {step}")


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def misread(kadbix, other):
    return len([path for path, value in kadbix.items() if "/String/" in path and other.get(path) != value])


def gate(app, folder):
    print(f"{app.name} {app.version()}")
    swift("write", folder)
    comparison = Comparison(app.rules)
    every = [(file.stem[1:], file.stem.rsplit("-", 1)[1]) for file in sorted(folder.glob("k-*.kdbx"))]
    files = [(name, key) for name, key in every if "probe" not in name]
    probe = next((name, key) for name, key in every if "probe" in name)

    def records(prefix, name):
        return load(folder / f"{prefix}{name}.records.json")

    def database(prefix, name):
        return folder / f"{prefix}{name}.kdbx"

    def step(number, title, check):
        failures = sum(check(name, key) for name, key in files)
        print(f"{'KO' if failures else 'ok'} step {number}, {title}: {len(files)} files, {failures} differences")
        return failures

    def exported(number, prefix):
        def check(name, key):
            other = app.export(database(prefix, name), key)
            (folder / f"{prefix}{name}.export.json").write_text(json.dumps(other, ensure_ascii=False), encoding="utf-8")
            return comparison.compare(prefix + name, number, records(prefix, name), other, ignore=lambda path: path.startswith("file/"))
        return check

    def edited(name, _key):
        before, after = records("k", name), records("x", name)
        failures, allowed = edits("x" + name, app, before, after, comparison)
        return failures + misplaced("x" + name, before, after) + comparison.compare("x" + name, 3, before, after, ignore=allowed.search)

    def touched(name, _key):
        before, after = records("kk", name), records("y", name)
        last = named(after, LAST_GROUP)
        root = "group/" + next(path.split("/")[1] for path in before if path.endswith("/groups") and not any(
            path.split("/")[1] in value for other, value in before.items() if other.endswith("/groups")))
        wrong = not last or after.get(root + "/groups") != ",".join(filter(None, [before.get(root + "/groups"), last.split("/")[1]]))
        if wrong:
            print(f"KO step 6 y{name}: the last group is not where it was made")
        allowed = re.compile(f"^{last}/|^{root}/(groups|LastModificationTime|LastAccessTime)$")
        return int(wrong) + comparison.compare("y" + name, 6, before, after, ignore=allowed.search)

    def probed():
        """A protected element no schema knows: an app that does not unmask it reads the protected values that follow
        wrong (KDBX-NOTES G10), and saves them so. Reported, never a failure: no Kadbix edit makes such an element."""
        name, key = probe
        try:
            wrong = misread(records("k", name), app.export(database("k", name), key))
            shutil.copyfile(database("k", name), database("x", name))
            app.touch(database("x", name), key)
        except SystemExit as refusal:
            database("x", name).unlink(missing_ok=True)
            return f"refused by {app.name}: {refusal}"
        return f"{wrong} values misread by {app.name}"

    total = step(2, f"{app.name} reads what Kadbix wrote", exported(2, "k"))
    said = probed()
    for name, key in files:
        shutil.copyfile(database("k", name), database("x", name))
        app.edit(database("x", name), key, records("k", name))
    swift("reread", folder)
    if database("x", probe[0]).exists():
        said += f", {misread(records('k', probe[0]), records('x', probe[0]))} wrong in the file it then saved"
    print(f"probe{probe[0]} (an unknown protected element): {said}")
    total += step(3, f"what {app.name} did not edit is unchanged after its save", edited)
    total += step(4, f"Kadbix reads what {app.name} saved", exported(4, "x"))
    total += step(5, f"{app.name} reads it again after Kadbix edited and saved it", exported(5, "kk"))
    for name, key in files:
        shutil.copyfile(database("kk", name), database("y", name))
        app.touch(database("y", name), key)
    swift("lastread", folder)
    total += step(6, f"it is unchanged after {app.name} saved it again", touched)
    for refusal in app.refused:
        print(f"warn {app.name} refused a write, its file unchanged; done again: {refusal}")
    for (number, reason), count in sorted(comparison.tally.items()):
        print(f"accepted step {number} {count:6} {reason}")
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
