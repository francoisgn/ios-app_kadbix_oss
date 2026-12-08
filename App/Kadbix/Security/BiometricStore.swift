// SPDX-License-Identifier: MPL-2.0
import Foundation
import LocalAuthentication
import Security

/// The biometry the device offers, for the words the screens use.
enum BiometryKind: Equatable, Sendable {
    case faceID, touchID, opticID

    /// Apple's product name, the same in every language.
    var name: String {
        switch self {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        }
    }
}

/// Why reading a vault's password with biometrics gave nothing.
enum BiometricReadError: Error, Equatable, Sendable {
    /// The user cancelled, or chose to type the password.
    case cancelled
    /// The item is gone: biometrics were re-enrolled (`.biometryCurrentSet`), or the passcode was removed.
    case invalidated
    /// Biometry is locked out, not enrolled or not available now.
    case unavailable
}

/// Keeps one password per vault behind biometrics (LOT-023 part 3, docs/DECISIONS.md security.biometrics,
/// AGENTS.md §3.8). Injected so the rules are tested without a Keychain.
protocol BiometricStore: Sendable {
    /// The biometry this device can use now; nil when none is enrolled or available.
    func availableKind() -> BiometryKind?
    /// Stores (or replaces) the password of a vault. Never shows a prompt.
    func save(_ password: String, for vault: UUID) throws
    /// Reads the password of a vault; shows the system's biometric prompt.
    func read(for vault: UUID, reason: String) async -> Result<String, BiometricReadError>
    /// Removes the password of a vault, if any.
    func delete(for vault: UUID)
}

/// The Keychain implementation. Sources (iOS 27.2 SDK headers, read 2026-12-08):
/// - `SecAccessControl.h`, `kSecAccessControlBiometryCurrentSet`: "When fingers are added or removed, the item is
///   invalidated. When Face ID is re-enrolled this item is invalidated."
/// - `SecItem.h`, `kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly`: "Item data can only be accessed while the device
///   is unlocked … Items with this attribute will never migrate to a new device … Disabling the device passcode will
///   cause all previously protected items to be deleted."
/// - `SecItem.h`, `kSecUseAuthenticationContext`: "LAContext to be used for keychain item authentication".
/// - `LAContext.h`: "Applications should also supply NSFaceIDUsageDescription key in the Info.plist"; `biometryType`
///   "Indicates the type of the biometry supported by the device."
struct KeychainBiometricStore: BiometricStore {
    static let service = "app.kadbix.biometric-unlock"

    func availableKind() -> BiometryKind? {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else { return nil }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return nil
        }
    }

    func save(_ password: String, for vault: UUID) throws {
        delete(for: vault)
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &error) else {
            throw error.map { $0.takeRetainedValue() as Error } ?? BiometricReadError.unavailable
        }
        var data = Data(password.utf8)
        defer { data.resetBytes(in: 0..<data.count) }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: vault.uuidString,
            kSecAttrAccessControl: access, kSecValueData: data
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    func read(for vault: UUID, reason: String) async -> Result<String, BiometricReadError> {
        // SecItemCopyMatching blocks while the system prompt is up: off the main actor.
        await Task.detached(priority: .userInitiated) {
            let context = LAContext()
            context.localizedReason = reason
            let query: [CFString: Any] = [
                kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: vault.uuidString,
                kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne, kSecUseAuthenticationContext: context
            ]
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            switch status {
            case errSecSuccess:
                guard var data = item as? Data, let password = String(data: data, encoding: .utf8) else {
                    return .failure(.invalidated)
                }
                data.resetBytes(in: 0..<data.count)
                return .success(password)
            case errSecUserCanceled: return .failure(.cancelled)
            case errSecItemNotFound: return .failure(.invalidated)
            default: return .failure(.unavailable)
            }
        }.value
    }

    func delete(for vault: UUID) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: vault.uuidString
        ]
        SecItemDelete(query as CFDictionary)
    }
}
