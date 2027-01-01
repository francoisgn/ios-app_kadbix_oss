# LOT-043: Create a vault

- **Module / layer:** engine (`Database+NewVault`, `VaultCreator`, `PasswordEstimate`), app (sheet from My Vaults)
- **Model:** Claude Opus 5.6 (kadbix.cloud.lot.043) → reviewer: Claude Fable 5.2
- **Difficulty:** easy by its label; it writes a user's file and handles a master password, so it is reviewed at the highest tier
- **Issue:** #42  ·  **Depends on:** LOT-041 (#40, merged), LOT-013 (`KDBXDatabase.save`)

## Summary
From My Vaults, a person creates a KDBX 4 vault, puts it where they want in Files, protects it with a master password (it can be
left empty, after a warning; a key file is optional), and it is open at once. KeePass and KeePassXC open the same file. Part of 1.0 (owner, 2026-12-26, #42).

## Sources
- ADR 0004: "serialise → decrypt and verify the new bytes in memory → … → read back and verify → only then report success".
  A new vault has no previous file, so no conflict check and no backup (note of 2026-12-15 on #42).
- [`fileMover`](https://developer.apple.com/documentation/swiftui/view/filemover(ispresented:file:oncompletion:oncancellation:)):
  "allowing the user to move an existing file to a new location"; "This dialog provides security-scoped URLs".
  [`UIDocumentPickerViewController`](https://developer.apple.com/documentation/uikit/uidocumentpickerviewcontroller): "The open
  and move operations provide security-scoped URLs for all external documents", which it does not say of a copy. The page
  of [`fileExporter`](https://developer.apple.com/documentation/swiftui/view/fileexporter(ispresented:document:contenttype:defaultfilename:oncompletion:))
  says nothing of access to the new file, which Kadbix needs to read it back and to save later. (Read 2026-12-26.)
- KDBX_XML.xsd: `MasterKeyChangeRec` / `MasterKeyChangeForce` "-1 means never"; `RecycleBinUUID` "Zero UUID = create new group
  when necessary". What it leaves open: KDBX-NOTES G40.
- Argon2: [RFC 9106 §4](https://www.rfc-editor.org/rfc/rfc9106#section-4), "If much less memory is available, a uniformly safe
  option is Argon2id with t=3 iterations, p=4 lanes, m=2^(16) (64 MiB of RAM), 128-bit salt, and 256-bit tag size. This is the
  SECOND RECOMMENDED option." The first one takes 2 GiB.
  [keepass.info, Security](https://keepass.info/help/base/security.html): KeePass recommends Argon2d for a database file, and
  Argon2id when side-channel attacks are a concern.
- An empty master password: owner, 2026-12-29 (#42; `vault.empty_password`); which key it makes: KDBX-NOTES G41.
- Strength: docs/research/PASSWORD-RECOMMENDATIONS.md, ANSSI-PG-078 v2.0 table 3; `generator.strength_reference`.

## Defaults
| What | Value | Why |
|---|---|---|
| Format | KDBX 4.0 | Nothing in the file needs 4.1 (KDBX-NOTES G8) |
| Cipher, compression | AES-256, GZip | What KeePass takes by default (Fixtures/keepass-2.62/MANIFEST.md); AES runs in hardware on an iPhone |
| KDF | Argon2id 0x13, 64 MiB, 3 iterations, 4 lanes | RFC 9106 §4, second option. Argon2id, not KeePass's Argon2d: the RFC's choice when the attacker may run code on the device. 64 MiB is KeePass's own default memory, and 1/12 of what the app accepts on a 3 GB iPhone (1/4 of the memory, K1). AutoFill is an open risk: see Pending |
| Salt, seed, IV, inner key | 32, 32, 16, 64 bytes from the system's random source | New at each save (`KDBXDatabase.save`); the salt is drawn at creation too |
| Top group | named as the vault, random UUID, no sample group | The name of the vault is in `DatabaseName` |
| Recycle bin | on, no group yet | Made at the first deletion, in the app's language |
| Memory protection | password only | KDBX-NOTES G26, G40 |
| History | 10 items, 6 MiB per entry | KDBX-NOTES G40 |
| Key change | never asked for | −1 |

## Behaviour
1. **Entry points.** "New Vault…" in the empty state, and as the last row of the list. Not a fifth toolbar button: four stay
   visible (#131, #193). With unsaved changes in the open vault, the existing refusal shows and nothing starts.
2. **The sheet.** Name (filled in), master password with the eye and the generator, its strength, "Advanced" with the key file.
   The password is typed twice, or once if it was in clear since its last change. A generated one counts as seen. The two are
   compared byte for byte, as the key is made. A weak password is allowed: the meter says so.
   **Left empty**, it is allowed too. In place of the strength, the form says what that means: without a key file, anyone who
   has the vault's file can open it; with one, only the key file protects it. "Choose Where to Save…" then asks, in the same
   words, and goes on with "Continue Without Password" only. An alert, not a confirmation dialog (#295). Something typed in
   the second field alone is still a mistake.
3. **Strength.** Exact for a generated password. For a typed one, "about", counted as if it were drawn at random, with a
   sentence saying that words, names and dates make it weaker (common passwords: #99).
4. **"Choose Where to Save…"**: `VaultCreator.prepare` encrypts, then checks the bytes in memory. The file goes to a folder of its
   own in the temporary folder, with the vault's name, and the system's dialog moves it. Kadbix writes nothing in the
   user's folders itself, so only the system can replace a file. Its question before it does
   is to be checked by hand (Tests). A file replaced that way has no backup: Kadbix never had it.
5. **`VaultCreator.check`**, inside one coordinated access: read, compare byte for byte. Then, after that
   access, `LandedVaultFile.open`: decrypt with the typed credentials.
   Two key derivations in all.
6. **The key of a vault without a master password** (`CompositeKey(forNewVault:keyFile:)`, KDBX-NOTES G41): an empty password
   without a key file, the key file alone with one. The unlock screen opens both on an empty field: its button was never off
   there, and with a key file it tries "no password", then the empty one (LOT-023).
7. The sheet closes, then the vault opens without a third one, is listed, and Face ID / Touch ID is offered as after any
   first unlock with a password; without one there is nothing to put behind them. If the file takes the place of a listed vault's, what was kept for that row (password in the
   Keychain, key file, "Always Merge Automatically", record of a save) goes as soon as the dialog ends.

| Case | What happens |
|---|---|
| Key file unreadable or invalid | Said; no file is made |
| Master password left empty | Said in the form, then asked; Cancel, a lock or leaving the app: nothing starts |
| Dialog cancelled | Back to the sheet, fields kept, temporary file deleted |
| The system cannot put the file there | Said by its cause; temporary file deleted |
| What landed is a part of our file, or starts with our header and goes on otherwise | Deleted, and said, when our random seed is in it, which no other file has. Shorter than that (empty, or what every vault starts with), it could be anybody's: said, not deleted |
| What landed is anything else | Not touched: it may be the user's own file, which the service kept. Said |
| Not readable, no answer, stopped, or locked meanwhile | "Could not read it back. It may be complete": nothing deleted, not called created |
| Cancel while something runs | Ends the wait at once (`SaveControl`), except while a part of the file is being deleted, as a save cannot be stopped in its replace |

The app also locks by itself after 5 minutes without a touch (#331): what was typed in the sheet goes then too, and its key, even
with no vault open. The system's dialog counts as no touch: more than 5 minutes in it, and the file that lands is said not to be
read back, as after any lock. What's New and Languages (#302) wait until the sheet, and the vault it created, are gone.

If the app locks between the check and the moment the vault is open, it is listed, not opened. When it
cannot be listed then, that is tried again at each lock and each time the app comes back, off the main thread: the lock never waits
for a storage service. The vault is listed first, its key file remembered next: one that does not answer does not keep the vault out
of the list, and an answer that comes once another vault took that place is dropped (#391). A vault not listed yet whose file is
replaced by another new one is not listed any more. While something runs, the
app keeps its short background task, as for an open vault, so that it hears the device lock and drops the key.

**Secrets.** The typed passwords are erased when the app goes to the background, when it locks, when the sheet closes and once
the vault is created. This is stricter than the unlock screen, which keeps them until the auto-lock. A lock also drops the key and
stops what runs. A key file that its storage service does not give holds the encryption, not the password: Cancel, a
lock or leaving the app erases it at once, and no vault is made if the answer comes later.

**The key** made from them is in one holder (`ErasableSecret`) from the end of the encryption until the file is read back from its
place. What waits, for the dialog or for a storage service, has the holder, not the key. A lock or Cancel empties it at once (#408),
also while a save that does not end keeps the read-back waiting: nothing opens when the service answers, and the file stays where
it is. One exception: Cancel does nothing while the system's dialog is asked for or up (#412); the key then goes with the end of the
dialog, or with a lock. `VaultCreator.check` takes no key. The two key derivations do use the key itself, in memory, with no storage service to wait
for: a lock or Cancel ends them at their next step. Leaving the app does not erase the key: the creation goes on, and the lock that
follows erases it. The save of an open vault that is under way at a lock keeps its own key (`security.autolock_unsaved`).

The temporary file is encrypted. Nothing is logged; `Request` shows no password when printed. The pasteboard is
only used by the generator's own Copy, under its rules.

## Intended differences
- KeePass creates sample groups; Kadbix does not.
- Kadbix does not let the user choose the cipher or the KDF, and does not create a key file.

## Data and compatibility
None persisted. A vault that opens without a password forgets the one stored behind Face ID / Touch ID for it, if any. The empty-state sentence of My Vaults changed.

## Tests
- Engine (Linux): `NewVaultTests` (defaults, fresh randomness, round trip with and without a key file, which key opens a vault
  whose password was left empty, first use),
  `VaultCreatorTests` (each way to land), `PasswordEstimateTests`.
- Other apps: `gate.py` (LOT-015) now also has both apps read two empty vaults as Kadbix creates them, and runs its six steps
  on one with an entry. Run on 2026-12-26 with KeePassXC 2.7.6 and with KeePass 2.62 on Mono: 0 differences.
- App: `CreateVaultTests` (fields, whole way on real files, failures, lock), `CreateVaultKeyTests` (what a lock or Cancel does to the key),
  `CreateVaultEmptyPasswordTests.swift` (warning, question,
  both vaults opened again), `CreateVaultSessionTests` (list, key file, the vault open before, biometrics, locks at each step),
  `VaultRecordingTests` (a storage service that is slow, silent or refuses, for every vault that opens, #399).
- By hand, on an iOS 26.5 simulator, not done yet: the save dialog and the key file picker show. They are on two views side by side, as a
  file dialog below another one never showed there (#252).
- By hand, on a simulator or a device: the system's dialog itself (its question before it replaces a file, the access it gives
  to iCloud Drive and to other providers), VoiceOver, the largest text sizes.

## Pending
- AutoFill and the memory of the KDF (LOT-030). Apple gives no figure. KeePassium reports about 120 MB for the extension and
  advises Argon2 at 32 MB or less; Strongbox advice is 64 MB or less (PLATFORM.md §3, vendor and forum figures). The 64 MiB
  of a new vault may not fit. To measure on a device; if it does not fit, vaults created before then need a way to change
  their KDF, or AutoFill a key kept from the app's unlock.
- iPhone and iPad screenshots: from the Mac session.

## Lessons
None yet.
