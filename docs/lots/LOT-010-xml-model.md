# LOT-010: XML model and streaming parser

- **Module / layer:** engine (`Packages/KDBXKit/Sources/KDBXKit/Database/`)
- **Model:** Claude Opus 5.5 (kadbix.orc.lot.010) → reviewer: another model, pending
- **Difficulty:** hard
- **Issue:** #19  ·  **Depends on:** LOT-009 (inner header, stream), LOT-018 (3.1 payload) (merged)

## Summary
The first usable `Database` from a file: `KDBXDatabase.open(_:key:options:)` verifies, decrypts and parses a KDBX 4.x
or 3.1 file into a value-type model of the KeePass XML document (groups, entries, history, meta, the 4.1 items), with
everything the model does not know kept for the writer (LOT-013), protected values unmasked in document order, and the
KDBX 3.1 `Meta/HeaderHash` checked (acceptance criterion of #19).

## Sources
- The official XML schema https://keepass.info/help/download/KDBX_XML.xsd ("KDBX 4.1 XML Schema", fetched 2026-12-02,
  23 342 bytes, SHA-256 4080746b…2028): every element, its type (`TBool`, `TNullableBoolEx`, `TUuid`, `TDateTime`,
  `TColor`, `TNonNegativeInt`, the -1 minimums), `GProtectedData` (`Protected`), `ProtectInMemory`, `Binary/Value/@Ref`,
  `Meta/Binaries/Binary` (`ID`, `Compressed`, `Protected`), `HeaderHash` "used only in KDBX files prior to version 4",
  the comments that `TGroup`, `TEntry` and `TAutoType` are "actually unordered" except for their lists, history entries
  sharing their entry's UUID.
- docs/specs/README.md §1.2 (inner encryption, document order), §1.4, §1.8 (3.1 deltas: HeaderHash, Base64 attachments in
  the XML), §3 (4.1 items: group Tags, entry QualityCheck, PreviousParentGroup, custom icon Name/LastModificationTime,
  CustomData item LastModificationTime).
- docs/specs/KDBX-NOTES.md G1, G4, G9, G10, G11/G12 (TOTP and passkey attributes are plain strings here), G15–G19;
  derived/KEEFORGE-132966f.md §G1.6 (HeaderHash range), §G1.7 (3.1 ISO times, 0001→2001 offset), §G10, "Unknown-element
  and unknown-field preservation" (prose).
- Lessons K1 (streaming, no DOM), K4 (TOTP fields byte for byte), K5 (every protected value in document order), K8,
  K9 (docs/agents/LESSONS.md); docs/PERFORMANCE.md (300 ms, 3× XML).
- Date arithmetic: H. Hinnant, "chrono-Compatible Low-Level Date Algorithms", `days_from_civil`; Base64: RFC 4648 §4;
  UTF-8: RFC 3629 §4.

## Behaviour
- **Model** (`Database.swift`): `Database { formatVersion, meta, root, deletedObjects, binaries, unknown }`, `Meta`,
  `MemoryProtection`, `CustomIcon`, `CustomDataItem`, `Times`, `Group`, `Entry` (`history: [Entry]`), `EntryField`
  (`EntryValue.plain(String)` or `.protected(SecretBytes)`), `EntryBinary` (key, pool index), `AutoType`,
  `AutoTypeAssociation`, `DeletedObject`, `KDBXTimestamp` (Int64 seconds since 0001-01-01, the stored value),
  `InheritableSetting` (null/true/false). Missing elements are nil (text: empty); an empty element counts as missing.
  The pool is `[InnerBinary]` (LOT-009's type) for both formats.
- **Unknown content** (`UnknownXML.swift`, G4): unknown elements kept whole as `XMLFragment` with container and position;
  unknown attributes with the name of the element that carried them; content, not bytes (attribute order, quoting,
  comments, CDATA boundaries are not reported by a SAX parser).
- **Reader** (`DatabaseXMLReader*.swift`, `XMLNodeBuilder.swift`, `XMLSchemaBuilders.swift`): Foundation `XMLParser`
  (SAX), fed through an `InputStream`; one builder per modelled element, children in any order; leaves set through
  per-type tables. Protected values are unmasked at their end tag, modelled or not (G10, K5); a protected known scalar
  leaf gets its plaintext in the model field and keeps `Protected` as an unknown attribute, so the writer masks it again.
- **Values** (`XMLValue.swift`): Base64 (one pass, white space anywhere, strict padding), times (Base64 Int64 or ISO text,
  G9), `TBool` and `null` any case, integers with their XSD bounds, UUIDs of 16 bytes.
- **Hostile input**: an allowlist checked on the bytes before parsing, shared with the key file reader
  (`XMLPreScan`, review round 2): UTF-8 without NUL, the declaration only at offset 0 in its strict form, tags with at
  most 64 attributes, text, the five predefined and character references, comments and CDATA; anything else (DTD,
  instructions, misplaced or malformed declarations, other `<!`, undeclared entities, UTF-16/UCS-4) is a typed
  refusal with its offset (the Linux `XMLParser` crashes on several of them); entity callbacks as a second line; an undefined
  entity is malformed; depth (default 256), elements (default n / 6 + 4 096), one text (default n) and kept unknown
  content (default 10 000 + n / 32 items, 1 MiB + n / 2 bytes; n = the XML length) bounded (`KDBXOpenOptions`, G20); `shouldCancel` every 4 096 elements; `parse()` and
  `parserError` both checked (LOT-007 quirk); element after the document element refused. Every error is typed with the
  element path (`DatabaseXMLError`, `KDBXError.xml`).
- **KDBX 3.1**: `Meta/HeaderHash` compared in constant time with `DecryptedPayload.headerHash` when `Meta` ends;
  mismatch `KDBXError.headerHashMismatch`; absent accepted (G1 decision). `Meta/Binaries/Binary` → pool at index `ID`
  (Base64, GZip when `Compressed`, unmasked when `Protected`, flag 0x01 then), IDs 0…n−1.
- **Entry point** (`KDBXDatabase.swift`): `KDBXDatabase.open(_:key:options:)` and `Database(payload:options:)`.
- Refactor: `XMLText.isWhitespace` and `XMLText.decodeBase64` are shared by the key-file reader, the inner stream and the
  database reader (the whitespace helper existed twice).

- **For the writer (LOT-013)**: an unknown element's `position` counts every element child of its container, known
  and unknown, so the writer interleaves it against the number of children it actually writes there (not against the
  known children alone), and puts one whose position is past the end last; attributes of kept elements come back
  sorted by name (content, not bytes); unknown attributes of a 3.1 pool binary are on `Meta` under
  "Binaries/Binary#<ID>". The same note is in `UnknownXML.swift` (`// LOT-013:`).

## Intended differences
- Strict reading of what the XSD does not allow (duplicates, invalid values, 3.1 pool IDs, inline binaries, non-UTF-8):
  typed refusal rather than a guess (G20, retest #71).
- Unknown content is kept by content, not byte for byte (G4).

## Data and compatibility
None persisted. New public API only; `KDBXError` gains cases (`innerHeader`, `innerStream`, `xml`,
`headerHashMismatch`), `KDBXOpenOptions` gains XML limits with defaults.

## Tests
`DatabaseFixtureTests` (every fixture: pykeepass 4.0 ×4, the KeePassXC 4.0 Twofish re-save through LOT-009's payload
helper, the KeePassXC 3.1 file through LOT-018's cached key): tree, every field and its protection (Unicode notes, TOTP
fields byte for byte), tags, attachment content, history, protected plaintexts in document order, KDBX 4 times and Meta,
the public entry point, 3.1 HeaderHash (match, tamper of field 6, any byte off), and the 3.1 model against KeePassXC's own
export `password.expected.xml` parsed as plain XML. `DatabaseXMLReaderTests`, `DatabaseXMLKDBX31Tests` (synthetic):
values and time vectors, Base64, the full model with 4.1 items, any child order, unknown content and positions,
protected order across unknown content and history, protection attributes, 3.1 pool and its errors, HeaderHash, dangling
reference. `DatabaseXMLHostileTests`: DOCTYPE, billion laughs, external entity, undefined entity, depth, text, element
limits, cancellation, malformed documents, non-UTF-8 bytes and declared encodings, schema errors with paths, 500 random
mutations over 4 seeds with markup tokens (instructions, declarations, CDATA, comments, character references, prefixes),
4 000 000 unknown elements refused by the budget, budgets and derived limits, elements after the document element.
`XMLPreScanTests`: processing instructions in database documents (8 placements, offsets, end to end through
`KDBXDatabase.open`) and key files, non-UTF-8 key files. Review round 1 also added: unknown attributes on scalar leaves,
redacted descriptions of entry fields, 3.1 pool binary attributes, all four KeePassXC 3.1 fixtures with HeaderHash.
Review round 2: `XMLAllowlistTests` (malformed declarations hiding an instruction, leading white space, UTF-16LE/BE
and UCS-4 with a PI and a DTD for both readers, wide BOMs, long comments/CDATA/declarations, cancellation, 64/65/300 000
attributes, refused and accepted constructs, 50 000 entries with one plugin element each, key-file fuzz with markup
tokens over 4 seeds); the database fuzz starts with an XML declaration.
`DatabaseParseBenchmark` (opt-in): 5 000 entries, 100 MB pre-scans, the unknown flood. Expected values in `Fixtures/vectors/xml-model.json`
(generator beside it). Seen red: 86 tests against a stub reader; a JSON value altered (Recovery code) turns the field
test red on every fixture; skipping the unmasking of unknown protected content turns the order test red.

## Pending
- KeePass 2.62 files (owner fixtures): G10 set, G20 refusals (#71), HeaderHash absent/present.
- libxml2 refuses an attribute value above 10 MB (#70); text has no such limit through the `InputStream` (16 and 32 MiB
  parse; the first measurement through `XMLParser(data:)` had refused 16 MiB of text, corrected in review round 1).
- Twofish in `KDBXFile.decryptPayload` (#64): the Twofish file is parsed through the test payload helper.
- macOS/iOS figures of the benchmark (Mac session).
- Writer (LOT-013): public initialisers, re-masking, unknown content written back at its positions.

## Lessons
The Linux `XMLParser` also crashes (null pointer in libxml2) on a processing instruction without data, `<?pi?>`
(found by the adversarial review): a mutation test needs markup tokens, not only bytes. A denylist in front of a
parser that crashes keeps missing cases (a malformed declaration hiding an instruction, UTF-16 hiding everything):
allowlist what the format's writers emit instead. The Linux `XMLParser` crashes (illegal instruction in `_NSXMLParserStartElementNs`) on an element name that is not
UTF-8: validate the bytes before parsing (found by the mutation test, not by review).
