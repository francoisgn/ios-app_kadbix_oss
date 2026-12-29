// SPDX-License-Identifier: MPL-2.0
import Foundation

// The empty database of a new vault (LOT-043). Each value and its source: docs/lots/LOT-043-create-vault.md, "Defaults".
extension Database {
    /// The generator name Kadbix writes (XSD `Meta/Generator`).
    static let generatorName = "Kadbix"

    /// An empty vault named `name`, made at `now`: one top group, a recycle bin made at the first deletion, passwords
    /// protected, 10 history items and 6 MiB per entry, no key change asked for, the file settings of `newVault()`.
    /// Its UUID and salt come from the system's random source; `KDBXSaveError.backendFailure` when that fails.
    public init(newVaultNamed name: String, now: KDBXTimestamp) throws(KDBXSaveError) {
        var meta = Meta()
        meta.generator = Self.generatorName
        meta.settingsChanged = now
        meta.databaseName = name
        meta.databaseNameChanged = now
        meta.masterKeyChanged = now
        // XSD: "-1 means never".
        meta.masterKeyChangeRecommended = -1
        meta.masterKeyChangeForced = -1
        // KeePass's and KeePassXC's own defaults, black box: Fixtures/roundtrip/gate.py `DEFAULTS`.
        meta.maintenanceHistoryDays = 365
        meta.historyMaxItems = 10
        meta.historyMaxSize = 6 << 20
        meta.memoryProtection = MemoryProtection(
            protectTitle: false, protectUserName: false, protectPassword: true, protectURL: false, protectNotes: false)
        // XSD: "Zero UUID = create new group when necessary".
        meta.recycleBinEnabled = true
        meta.recycleBinUUID = zeroUUID
        meta.recycleBinChanged = now
        var root = Group(uuid: UUID(), name: name)
        root.times = Self.filled(Times(expires: false), now: now)
        root.isExpanded = true
        self.init(
            formatVersion: FormatVersion(major: 4, minor: 0), meta: meta, root: root, deletedObjects: [], binaries: [],
            unknown: UnknownXML(), saveSettings: try .newVault())
    }
}

extension CompositeKey {
    /// The key of a new vault, whose master password may be left empty (KDBX-NOTES G36). With a key file, it is then no
    /// component at all: the key file alone. Without one, it is an empty password, the only component there is: the key is
    /// never made of nothing.
    public init(forNewVault password: String, keyFile: KeyFile?) throws(CompositeKeyError) {
        try self.init(password: password.isEmpty && keyFile != nil ? nil : password, keyFile: keyFile)
    }
}

extension KDBXSaveSettings {
    /// RFC 9106 §4, "SECOND RECOMMENDED option", for when "much less memory is available" than 2 GiB: Argon2id, 3
    /// iterations, 4 lanes, 64 MiB. That is 1/48 of the memory of a 3 GB iPhone, where the app accepts up to 1/4 (K1), and
    /// the memory KeePass takes by default (Fixtures/keepass-2.62/MANIFEST.md), so other devices open the file too.
    static let newVaultIterations: UInt64 = 3
    static let newVaultMemoryBytes: UInt64 = 64 << 20
    static let newVaultLanes: UInt32 = 4
    /// kdbx.html, Argon2 `S`: 32 bytes recommended (docs/specs/README.md §1.2); RFC 9106 asks for 16.
    static let newVaultSaltLength = 32

    /// The file settings of a new vault: AES-256 (in hardware on every iPhone), GZip, Argon2id version 0x13. Every save
    /// draws another salt (`KDBXDatabase.resalted`).
    static func newVault() throws(KDBXSaveError) -> KDBXSaveSettings {
        let salt = try KDBXDatabase.random(newVaultSaltLength)
        do {
            return KDBXSaveSettings(cipher: .aes256, compression: .gzip, kdfParameters: try VariantDictionary(items: [
                .init(key: "$UUID", value: .bytes(KDFParameters.argon2idUUID)),
                .init(key: "I", value: .uint64(newVaultIterations)),
                .init(key: "M", value: .uint64(newVaultMemoryBytes)),
                .init(key: "P", value: .uint32(newVaultLanes)),
                .init(key: "S", value: .bytes(salt)),
                .init(key: "V", value: .uint32(0x13))
            ]))
        } catch {
            // Unreachable: six distinct, well-formed items.
            throw .kdf(.invalidParameter("$UUID"))
        }
    }
}
