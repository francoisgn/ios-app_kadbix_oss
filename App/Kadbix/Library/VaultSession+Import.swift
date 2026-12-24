// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The session's side of an import into the open vault (#252).
extension VaultSession {
    func connectImports() {
        imports.save = { [weak self] in await self?.save() ?? .nothingToSave }
        imports.isOpenVault = { [weak self] in self?.isOpenVault($0) == true }
        imports.announce = { [weak self] in self?.announce($0) }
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
