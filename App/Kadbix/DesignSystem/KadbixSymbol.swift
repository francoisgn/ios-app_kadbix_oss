// SPDX-License-Identifier: MPL-2.0

/// Every SF Symbol the app shows, in one place (docs/DESIGN.md): screens never spell a symbol name, so a concept keeps
/// one symbol everywhere and a test checks each one exists on the platform.
enum KadbixSymbol: CaseIterable, Sendable {
    /// No database chosen yet (empty state).
    case noDatabase
    /// The action that picks a database in Files.
    case openDatabase
    /// The action that locks the open database.
    case lock
    /// A group of entries.
    case group
    /// An entry.
    case entry
    /// A database with no group and no entry.
    case emptyDatabase
    /// An error the user must read.
    case warning

    /// The SF Symbols name.
    var name: String {
        switch self {
        case .noDatabase: "key.horizontal"
        case .openDatabase: "folder"
        case .lock: "lock"
        case .group: "folder"
        case .entry: "key"
        case .emptyDatabase: "tray"
        case .warning: "exclamationmark.triangle"
        }
    }
}
