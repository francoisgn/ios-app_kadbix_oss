// SPDX-License-Identifier: MPL-2.0
import Foundation
import KDBXKit

/// A vault that just opened: its content, and what saving it will need.
struct OpenedVault: Sendable {
    let database: Database
    let saving: VaultSaveContext
}

/// What `VaultWriter.save` takes beside the database (LOT-041), recorded when the vault opens. It holds the vault's
/// key: it lives as long as the open database, is dropped with it on lock, and is never stored nor logged
/// (`CompositeKey` shows nothing of itself).
struct VaultSaveContext: Sendable {
    /// The key that opened the vault.
    let key: CompositeKey
    /// The limits it opened with: the save's own check must accept what the open accepted (#40, LOT-013 note).
    let openOptions: KDBXOpenOptions
    /// The file as it was read, then as each save left it: a save over any other content is a conflict (docs/DECISIONS.md
    /// `storage.conflict_rule`).
    var fingerprint: VaultFingerprint
    /// The vault that file holds, or that the last merge found in it: it tells the next merge which side changed what (#41).
    var base: Database?

    /// The options of the save, from those of the open. KDBX 3.1 stays refused (docs/DECISIONS.md `format.kdbx31_save`).
    var saveOptions: KDBXSaveOptions {
        KDBXSaveOptions(
            argon2MemoryCeilingBytes: openOptions.argon2MemoryCeilingBytes, readBack: openOptions,
            shouldCancel: openOptions.shouldCancel)
    }
}

extension VaultFileSnapshot {
    /// The vault at `url`, the URL a file coordinator handed in, as the open reads it: the picker accepts any file, so
    /// one that is not a KDBX file is refused on its preamble, before its content is loaded into memory.
    init(opening url: URL) throws(DatabaseOpenError) {
        let preamble: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            preamble = try handle.read(upToCount: FileSignature.byteCount) ?? Data()
        } catch {
            throw .unreadable
        }
        do throws(FileSignatureError) {
            _ = try FileSignature(bytes: preamble)
        } catch {
            throw DatabaseOpenError(OuterHeaderError.signature(error))
        }
        do throws(VaultStorageError) {
            try self.init(coordinated: url)
        } catch {
            throw error == .tooLarge ? .tooLarge : .unreadable
        }
    }
}
