# LOT-013: Streaming XML writer and serialiser

- **Module / layer:** engine (`Packages/KDBXKit/Sources/KDBXKit/Database/`, then the KDBX 4 file writer)
- **Model:** Claude Opus (kadbix.cloud.lot.013) → reviewer: Fable 5.2 (kadbix.cloud.rev.013), round 1 changes requested, round 2 approved
- **Difficulty:** hard (one layer, the engine; delivered in two parts)
- **Issue:** #22  ·  **Depends on:** LOT-010 (#19, merged)

## Summary
Kadbix can read a database; it must write one back without losing anything (AGENTS.md §0: data loss is the worst
bug). Part 1 writes the model as the KeePass XML document: every modelled element, the unknown content where it was
read, the protected values masked again in document order. Part 2 wraps it into a KDBX 4 file (inner header, GZip,
outer cipher, HMAC block stream, outer header) and chooses 4.0 or 4.1 by G8. LOT-014 (edits), LOT-015 (round-trip gate
with KeePass and KeePassXC) and LOT-041 (write protocol: verify, backup, replace) build on it.

## Sources
- The official XML schema https://keepass.info/help/download/KDBX_XML.xsd ("KDBX 4.1 XML Schema", 23 342 bytes,
  SHA-256 4080746b…2028, the same file LOT-010 read; re-fetched 2026-12-07): the sequences of `TMeta`, `TRoot`,
  `TGroup`, `TEntry`, `TTimes`, `TAutoType`, `TCustomIcon`, `TCustomDataWithTimes`, `TDeletedObjects`; the comments
  "This is actually unordered except for the Entry and Group child elements" (`TGroup`), "…except for the String,
  Binary and History child elements" (`TEntry`), "…except for the Association child elements" (`TAutoType`);
  `Association/Window` and `KeystrokeSequence`, `String/Key` and `Value`, `Binary/Key` and `Value` required.
- https://keepass.info/help/kb/kdbx.html "Inner encryption" (one stream, document order), docs/specs/README.md §1.2,
  §3 (4.1 items), kdbx_4.1.html (when KeePass writes 4.1: G8).
- KDBX-NOTES G4 (unknown content), G8 (version), G9 (times), G10 (protected set and order); lessons K1, K4, K5, K10.
- XML 1.0 (Fifth Edition) https://www.w3.org/TR/xml/: §2.2 `Char` (what no document can carry), §2.3 `Name`, §2.4 and
  §3.3.3 (what to escape in text and in attribute values, attribute-value normalisation), §2.11 (line ends: a parser
  turns CR and CRLF into LF), §4.1 (character references).
- Black box (LOT-011 fixtures, observed through KDBXKit's own decryption, no code read): KeePass 2.62 writes the
  children in the XSD sequence order, entries before child groups, the declaration
  `<?xml version="1.0" encoding="utf-8" standalone="yes"?>`, tab indentation, `True`/`False`/`Null`.
- RFC 3629 (UTF-8: U+FFFE and U+FFFF are `EF BF BE` and `EF BF BF`, 0xEF is never a continuation byte).

## Behaviour
### Part 1: XML writer (`DatabaseXMLWriter.swift`, `DatabaseXMLWriter+Schema.swift`)
- `DatabaseXMLWriter.write(_:stream:)` (internal; the public entry point is part 2's save): one pass over the model
  straight to UTF-8 bytes, no DOM (K1). Output: the declaration above, tab indentation, a final LF.
- **Order**: the XSD sequences, as KeePass writes them; lists keep the model's order.
- **What is written**: an optional element when the model has it; a text element when not empty (the reader reads an
  empty element as absent, so nothing is lost); the XSD-required leaves always (`Key`, `Value`, `Window`,
  `KeystrokeSequence`, icon `UUID` and `Data`, item `Key` and `Value`); a list element (`History`, `CustomData`,
  `CustomIcons`, `DeletedObjects`) when it has items or unknown content. So the 4.1 items (group `Tags`,
  `QualityCheck`, `PreviousParentGroup`, icon `Name`/`LastModificationTime`, item `LastModificationTime`) appear only
  when used, which G8 counts on. `Meta/HeaderHash` is never written: KDBX 3.1 only (KDBX 4 authenticates its header with the HMAC), and Kadbix writes
  only KDBX 4.x.
- **Values**: times as Base64 of the little-endian Int64 seconds (G9, whatever form was read); UUIDs and binary data
  Base64; `TBool` `True`/`False`; `TNullableBoolEx` `Null`/`True`/`False`; integers in decimal.
- **Unknown content (G4)**: in each container, an unknown element is written before the first known child whose index
  reaches its `position`, the rest at the end, so it lands at the same index whenever the writer writes the same known
  children as the file had; unknown attributes go back on the element that carried them (`""`, a known child's name, a
  list's container path such as `Root/DeletedObjects`). A kept element is written as read: attributes, text, protected
  text, children inline (no indentation inside it, which would add text).
- **Protected values (G10, K5)**: masked with the caller's fresh inner stream in document order: an entry
  `String/Value` that is `.protected` (`Protected="True"`; a value read as `ProtectInMemory` from plain XML too), a
  known leaf that kept `Protected="True"` as an unknown attribute, protected text inside unknown content.
  `InnerRandomStream.protect` is `unprotect`'s inverse (same XOR, Base64 out).
- **Escaping**: `&`, `<`, `>` always; CR as `&#xD;` (§2.11 would turn it into LF); in attributes also `"`, tab and LF as
  character references (§3.3.3 normalisation). A character outside §2.2 `Char` (controls other than tab, LF, CR;
  U+FFFE; U+FFFF) cannot be written: `DatabaseXMLWriteError.invalidCharacter(path:)`, nothing written. An unknown
  element or attribute name that is not an XML name (a hand-built model) is `invalidName(path:)`.

### Part 2: file serialiser
`KDBXDatabase.save(_:key:options:)` returns the bytes of a KDBX 4.x file (`KDBXSave.swift`, `KDBXSave+Parts.swift`):
- **Settings** (`KDBXSaveSettings`, kept in `Database.saveSettings` when a file is opened): cipher (AES-256-CBC or
  ChaCha20), compression, KDF variant dictionary (every item kept, `S` replaced by fresh random bytes of the same
  length on each save), public custom data, unknown outer fields (ID 1 and IDs above 12; the legacy IDs 5, 6, 8, 9, 10
  mean nothing in KDBX 4 and are dropped), unknown inner fields. A 3.1 header gives AES-KDF with its rounds (fields 5,
  6) and its cipher. No settings (Twofish, #64): `noSettings`.
- **Version** (`outputVersion(for:upgradesKDBX3:)`, G8): 4.1 when the file was 4.1 or a 4.1 feature is used (tagged group,
  `QualityCheck` False in an entry or a history item, named or timestamped custom icon, timestamped custom data item
  anywhere), else 4.0; `PreviousParentGroup` and entry tags alone do not count. A minor above 4.1 is refused
  (`versionNotWritable`: writing 4.1 would downgrade it). A database read from KDBX 3.1 is never saved in place (owner
  decision `format.kdbx31_save`): refused (`kdbx3RequiresUpgrade`) unless `KDBXSaveOptions.upgradesKDBX3`; the app
  writes that 4.x copy to a new file, the original untouched (app flow: #107).
- **Inner header**: stream ID 3 (ChaCha20), fresh 64-byte key, the pool deduplicated (G6: same flags and content;
  references renumbered in entries and history; unreferenced binaries kept; a dangling reference keeps its distance
  past the end), unknown fields, end field with no value. Then the XML (part 1), GZip if the settings say so.
- **Outer layer**: fresh 32-byte master seed and IV (16 bytes AES, 12 ChaCha20), KDF, outer cipher, HMAC block stream
  (1 MiB blocks); header fields in ascending ID order (G5, ties in file order), end field `0D 0A 0D 0A`, then its
  SHA-256 and HMAC-SHA-256.
- **Read back** (ADR 0004): before returning, the bytes are checked with the derived keys (no second KDF): the parsed
  header holds what the keys came from (version, cipher, compression, seed, IV, KDF parameters, public custom data),
  hash and HMAC match, block stream, cipher and compression give back the exact payload, and it parses as a database
  within `KDBXSaveOptions.readBack` (pass the options the vault was opened with); otherwise `verification(KDBXError)`.
  The read-back does not compare models: the tests do. Writing the file and reading it from disk is the app's (LOT-041).
- **Deep trees**: the XML writer recurses once per XML level (about 6 KiB of stack per group level in a debug build).
  A secondary thread on Apple platforms has 512 KiB: the macOS CI crashed (SIGBUS) saving 300 nested groups. The writer
  now runs on its own thread, with a stack sized for `readBack.maximumXMLDepth` levels (1 MiB + 24 KiB per level,
  capped at 4 096 levels). A group tree deeper than that limit is refused before writing (`tooDeep`), since it could not
  be read back. The 4.1 detection walks the tree with an explicit stack. Test: 300 levels saved from a 512 KiB thread.
- **Order**: the XML is written before the KDF, so a character XML cannot carry is refused without the KDF's cost. An
  unknown header field with an ID the format defines (outer 0, 2–12; inner 0–3) is refused (`definedFieldID`).
- **Secrets**: the XML is written into the buffer that holds the inner header and is wiped by the caller; a partial
  output is wiped on a throw. Its size is not known in advance: when the buffer grows, the storage it
  leaves is wiped (`appendSecret`, #363). Limit: best effort (AGENTS.md §3.8), and what the XML parser of the read-back
  and zlib keep is out of reach.

## Intended differences
- Content, not bytes (G4): attribute order, quoting, character-reference spelling, CDATA boundaries and comments are
  not reproduced. Empty elements: the strings KeePass 2.62 always writes (Meta `Generator`, `DatabaseName`,
  `DatabaseDescription`, `DefaultUserName`, `Color`; group `Name`, `Notes`, `DefaultAutoTypeSequence`; entry
  `ForegroundColor`, `BackgroundColor`, `OverrideURL`, `Tags`) are written even when empty, as KeePass does and as
  some readers expect (pykeepass reads `DatabaseDescription` without a fallback; review round 1); other empty
  elements are omitted unless they carry unknown attributes, which are written back on an empty element. An empty
  custom icon `Name` (a 4.1 item) is not written. An unknown element may move by as many places as the file had known children the writer
  does not write (empty or absent ones); it never leaves its container and keeps its order among the unknown ones.
- Outer header: the legacy IDs 5, 6, 8, 9, 10 in a 4.x file are dropped; the end field's value and an inner
  header's end value are written as KeePass writes them (`0D 0A 0D 0A`, empty), not as read. Identical pool binaries
  are merged (G6), so references are renumbered.
- Unknown attributes of a KDBX 3.1 pool binary (`Binaries/Binary#<ID>`) have no place in a KDBX 4 document: not
  written. Only the 3.1 → 4.x upgrade reaches them, and it writes a copy (`format.kdbx31_save`), so the original keeps
  them; neither KeePass 2.62 nor KeePassXC writes any (G20).

## Data and compatibility
Writes KDBX 4.0/4.1 files that every later version must read (persistence rule). New public API:
`KDBXDatabase.save`, `KDBXDatabase.outputVersion`, `KDBXSaveSettings`, `KDBXSaveOptions`, `KDBXSaveError`,
`Database.saveSettings` (nil for a hand-built model), `DatabaseXMLWriteError`. Internal: `DatabaseXMLWriter`,
`InnerRandomStream.protect`.

## Tests
`DatabaseXMLWriterTests` (synthetic): every modelled element written and read back to the same model; the XSD order
from a document in scrambled order; declaration, indentation, ISO times written as Base64, `TBool` spelling; 4.1 items
and empty text omitted, no `HeaderHash`; markup characters, CR, tabs, surrounding spaces, non-ASCII in text and
attributes; refused characters and names with their path; unknown elements at their positions in `""`, list, `Root`
and `Root/DeletedObjects` containers with their attributes; an unknown element past the end written last; protected
values masked by the fresh stream in document order across Meta, history and unknown content, no plaintext in the
output; `ProtectInMemory` written as `Protected`. `DatabaseXMLWriterFixtureTests`: every fixture (pykeepass, KeePassXC
2.7.6 4.0 and 3.1, KeePassXC 2.7.10, KeePass 2.62) written and read back to the same model, and written twice to the
same bytes. Model equality through `ModelDump` (test-only canonical text, protected plaintext included).
Seen red: all 13 against a stub writer (empty output); then one mutation each: a known leaf's `Protected` ignored, no
positional interleaving, CR not escaped, protected unknown text written in clear: each turns its tests red.

`KDBXSaveTests`: both ciphers with and without GZip saved and opened to the same model (wrong key refused); the G8
table (each 4.1 feature, the non-triggers, 4.1 kept, 4.2 refused, 3.1 refused then upgraded); a 4.1 file written;
pool deduplication with protected, unreferenced and dangling binaries and a history reference; unknown outer and inner
fields and public custom data kept, outer IDs ascending; fresh master seed, IV, KDF seed and stream key on each save;
the read-back check refusing a damaged file, another version, another payload; no settings, cancel; the KeePassXC
2.7.6 3.1 file refused, then upgraded to 4.0 with the same model and pool. `KDBXSaveFixtureTests`: every reference
file KDBXKit opens (KeePassXC 2.7.10, KeePass 2.62) saved with its own settings and opened again to the same model,
cipher, compression, KDF items (`S` apart) and unknown fields; KeePass 2.62 files keep their version.
Seen red, one mutation each (the tests were written after a first draft of the code, so each check was mutated):
version always 4.0, no deduplication, no re-salt, no 3.1 guard, fields not sorted, inner unknown fields dropped,
dangling reference not shifted, payload comparison of the read-back removed: each turns its test red. Removing the
flags comparison in deduplication changes nothing: the digest already covers the flags.

## Pending
- KeePass 2.62 and KeePassXC re-opening a Kadbix file: LOT-015 (round-trip gate).

## Lessons
A `case 0xBE, 0xBF where …` guard applies only to the last pattern: the compiler's warning ("'where' only applies to
the second pattern") caught a check that would have refused every character whose UTF-8 holds a 0xBE byte ("ž" is C5 BE); the test now
writes the neighbours of U+FFFE/U+FFFF that share their bytes.

Mutation runs: restoring a source file from a copy gives it an older modification time, and SwiftPM's incremental build
then keeps the mutated object file; the next runs report failures the source no longer has. Touch the restored file
(or rebuild) before trusting the next result.

Stack depth is a platform fact: Linux test threads have 8 MiB of stack, a secondary thread on Apple platforms 512 KiB.
A recursive walk over a user's tree passed every Linux test and crashed on the macOS CI. Run deep-input tests on a
512 KiB thread (`KDBXSaveTests.onSmallStack`), and give recursive writers their own sized stack or an explicit stack.
