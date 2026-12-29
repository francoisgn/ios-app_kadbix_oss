// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The empty database of a new vault (LOT-043, docs/lots/LOT-043-create-vault.md): each default and its source, fresh
/// randomness, and the first use of the vault (an entry, a deletion).
struct NewVaultTests {
    static let now = KDBXTimestamp(secondsSinceYearOne: 63_918_000_000)

    static func vault(_ name: String = "Mes coffres & <tests> é") throws -> Database {
        try Database(newVaultNamed: name, now: now)
    }

    static func key(keyFile: Bool = false) throws -> CompositeKey {
        try CompositeKey(
            password: CompositeKeyTests.password(),
            keyFile: keyFile ? CompositeKeyTests.keyFile("keepassxc-2.7.6/password-and-keyfile.keyx") : nil)
    }

    @Test("The settings of a new vault: name, times, bin, protection, history, no forced key change")
    func meta() throws {
        let database = try Self.vault()
        let meta = database.meta
        #expect(meta.generator == "Kadbix")
        #expect(meta.databaseName == "Mes coffres & <tests> é")
        for time in [meta.databaseNameChanged, meta.settingsChanged, meta.masterKeyChanged, meta.recycleBinChanged] {
            #expect(time == Self.now)
        }
        #expect(meta.recycleBinEnabled == true)
        #expect(meta.recycleBinUUID == zeroUUID)
        #expect(meta.memoryProtection?.protectPassword == true)
        let clear = [
            meta.memoryProtection?.protectTitle, meta.memoryProtection?.protectUserName, meta.memoryProtection?.protectURL,
            meta.memoryProtection?.protectNotes
        ]
        #expect(clear == [false, false, false, false])
        #expect(meta.historyMaxItems == 10)
        #expect(meta.historyMaxSize == 6 << 20)
        #expect(meta.maintenanceHistoryDays == 365)
        #expect(meta.masterKeyChangeRecommended == -1)
        #expect(meta.masterKeyChangeForced == -1)
    }

    @Test("One empty top group with the vault's name and its times; nothing else")
    func topGroup() throws {
        let database = try Self.vault()
        #expect(database.root.name == "Mes coffres & <tests> é")
        #expect(database.root.uuid != zeroUUID)
        #expect(database.root.entries.isEmpty && database.root.groups.isEmpty && database.deletedObjects.isEmpty)
        let times = try #require(database.root.times)
        let stamps = [times.creation, times.lastModification, times.lastAccess, times.locationChanged]
        #expect(stamps.allSatisfy { $0 == Self.now })
        #expect(times.expires == false)
    }

    @Test("KDBX 4.0, AES-256, GZip, Argon2id 1.3 with 64 MiB, 3 iterations, 4 lanes (RFC 9106 §4) and a 32-byte salt")
    func fileSettings() throws {
        let database = try Self.vault()
        let settings = try #require(database.saveSettings)
        #expect(settings.cipher == .aes256)
        #expect(settings.compression == .gzip)
        guard case .argon2(let argon2) = try KDFParameters.tests(dictionary: settings.kdfParameters) else {
            Issue.record("not Argon2")
            return
        }
        #expect(argon2.variant == .argon2id)
        #expect(argon2.version == .v13)
        #expect(argon2.memoryKiB == 64 << 10)
        #expect(argon2.iterations == 3)
        #expect(argon2.parallelism == 4)
        #expect(argon2.salt.count == 32)
        #expect(try KDBXDatabase.outputVersion(for: database) == FormatVersion(major: 4, minor: 0))
    }

    @Test("Two vaults share no salt, seed, IV nor UUID, and neither do two saves of one")
    func freshRandomness() throws {
        let first = try Self.vault(), second = try Self.vault()
        #expect(first.root.uuid != second.root.uuid)
        #expect(first.saveSettings?.kdfParameters != second.saveSettings?.kdfParameters)
        let key = try Self.key()
        let headers = try [first, first, second].map { try OuterHeader(bytes: Array(KDBXDatabase.save($0, key: key, options: .tests()))) }
        let salts = headers.map { header -> [UInt8]? in
            guard case .bytes(let salt)? = header.kdfParameters?["S"] else { return nil }
            return salt
        }
        for values in [headers.map(\.masterSeed), headers.map(\.encryptionIV), salts.compactMap(\.self)] {
            #expect(Set(values).count == 3)
            #expect(!values.contains { $0.allSatisfy { $0 == 0 } })
        }
    }

    @Test("Saved, a new vault opens again to the same model, with a password and with a key file too", arguments: [false, true])
    func roundTrip(keyFile: Bool) throws {
        let database = try Self.vault()
        let key = try Self.key(keyFile: keyFile)
        let reopened = try KDBXDatabase.reopened(database, key: key)
        #expect(ModelDump.text(reopened) == ModelDump.text(database))
    }

    /// The keys a vault with an empty master password could have: which one opens it says which one was written.
    enum EmptyForm: Equatable { case emptyPassword, keyFileAlone, emptyPasswordAndKeyFile }

    @Test("Left empty, the master password is an empty one without a key file, and no password at all with one (G36)",
          arguments: [false, true])
    func emptyPassword(hasKeyFile: Bool) throws {
        let keyFile = try CompositeKeyTests.keyFile("keepassxc-2.7.6/password-and-keyfile.keyx")
        let database = try Self.vault()
        let key = try CompositeKey(forNewVault: "", keyFile: hasKeyFile ? keyFile : nil)
        let new = try VaultCreator.prepare(database, key: key, options: .tests())
        // Opened with keys made the other way: from their components.
        let forms: [(EmptyForm, CompositeKey)] = try [
            (.emptyPassword, CompositeKey(password: "", keyFile: nil)),
            (.keyFileAlone, CompositeKey(password: nil, keyFile: keyFile)),
            (.emptyPasswordAndKeyFile, CompositeKey(password: "", keyFile: keyFile))
        ]
        var opening: [EmptyForm] = []
        for (form, candidate) in forms {
            do {
                let reopened = try KDBXDatabase.open(new.contents, key: candidate, options: .tests())
                #expect(ModelDump.text(reopened) == ModelDump.text(database))
                opening.append(form)
            } catch KDBXError.wrongKeyOrCorrupted {
                continue
            }
        }
        #expect(opening == [hasKeyFile ? .keyFileAlone : .emptyPassword])
    }

    @Test("A typed master password is always a part of the key, a space alone included", arguments: ["a", " ", "\u{0}"])
    func typedPassword(password: String) throws {
        let keyFile = try CompositeKeyTests.keyFile("keepassxc-2.7.6/password-and-keyfile.keyx")
        for file in [nil, keyFile] {
            let key = try CompositeKey(forNewVault: password, keyFile: file)
            #expect(key.rawKey == (try CompositeKey(password: password, keyFile: file)).rawKey)
        }
    }

    @Test("First use: a new entry's password is protected, and a deletion makes the recycle bin")
    func firstUse() throws {
        var database = try Self.vault()
        var draft = EntryDraft(newEntryIn: database.root.uuid, of: database)
        draft.title.text = "First"
        draft.password.text = "one"
        try draft.apply(to: &database, now: Self.now)
        let entry = try #require(database.root.entries.first)
        #expect(entry.field("Password")?.value.isProtected == true)
        #expect(entry.field("Title")?.value.isProtected == false)
        #expect(try database.deleteEntry(entry.uuid, recycleBinName: "Bin", now: Self.now) == .recycled)
        #expect(database.root.groups.map(\.uuid) == [database.meta.recycleBinUUID])
    }

    @Test("A name the format cannot store is refused by the save, before anything is written")
    func unwritableName() throws {
        let database = try Self.vault("a\u{1}b")
        #expect(throws: KDBXSaveError.self) { try KDBXDatabase.save(database, key: Self.key(), options: .tests()) }
    }
}
