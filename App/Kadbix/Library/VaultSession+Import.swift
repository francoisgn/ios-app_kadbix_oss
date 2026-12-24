// SPDX-License-Identifier: MPL-2.0
import Foundation
import UniformTypeIdentifiers

/// The session's side of an import into the open vault (#252).
extension VaultSession {
    func connectImports() {
        imports.save = { [weak self] in await self?.save() ?? .nothingToSave }
        imports.isOpenVault = { [weak self] in self?.isOpenVault($0) == true }
        imports.announce = { [weak self] in self?.announce($0) }
    }

    /// The app's file picker is up, for a vault, a key file or an import.
    var isPickingFile: Bool {
        get { isImporting || imports.isPicking }
        set {
            isImporting = newValue && !imports.ownsPicker
            imports.isPicking = newValue && imports.ownsPicker
        }
    }

    /// KDBX has no system UTType: any file (ADR 0004), the engine checks the signature. For an import, by the name.
    var pickedFileTypes: [UTType] { imports.ownsPicker ? ImportModel.fileTypes : [.item] }

    /// The picker returned a file. One picked for an import never opens as a vault, even when it comes too late for the import.
    func pickedFile(_ url: URL) {
        if imports.ownsPicker { imports.picked(url) } else { picked(url) }
    }

    /// The editor, the group picker, the import: whatever is over the vault goes when it locks or is left.
    func closeSheets() {
        editor = nil
        places.close()
        imports.close()
    }

    /// The file is the open vault's own, a symbolic link to it included.
    private func isOpenVault(_ url: URL) -> Bool {
        guard let open = unlock.fileURL else { return false }
        return isUnlockedFile(url) || open.resolvingSymlinksInPath() == url.resolvingSymlinksInPath()
    }
}
