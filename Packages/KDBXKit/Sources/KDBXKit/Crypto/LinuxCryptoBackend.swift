// SPDX-License-Identifier: MPL-2.0
// Linux only (CI and cloud sessions): swift-crypto is linked for Linux alone (Package.swift, ADR 0003).
#if !canImport(CryptoKit)
import Crypto
import _CryptoExtras
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// AES through swift-crypto's `_CryptoExtras` (BoringSSL underneath): `AES._CBC` for CBC, `AES.permute` for the
/// single-block function. Neither is written here: no hand-written AES.
enum LinuxCryptoBackend: CryptoBackend {
    static func rawAES256CBC(
        _ operation: AESOperation, _ data: [UInt8], key: [UInt8], iv: [UInt8]
    ) throws(CryptoError) -> [UInt8] {
        let symmetricKey = SymmetricKey(data: key)
        do {
            let cbcIV = try AES._CBC.IV(ivBytes: iv)
            switch operation {
            case .encrypt:
                return Array(try AES._CBC.encrypt(data, using: symmetricKey, iv: cbcIV, noPadding: true))
            case .decrypt:
                return Array(try AES._CBC.decrypt(data, using: symmetricKey, iv: cbcIV, noPadding: true))
            }
        } catch {
            throw .backendFailure
        }
    }

    /// `AES.permute` expands the key on every call: acceptable on Linux, where AES-KDF runs only in tests.
    static func rawAES256ECBEncrypt(_ data: inout [UInt8], key: [UInt8], rounds: UInt64) throws(CryptoError) {
        let symmetricKey = SymmetricKey(data: key)
        do {
            for _ in 0..<rounds {
                for start in stride(from: 0, to: data.count, by: aesBlockLength) {
                    try AES.permute(&data[start..<start + aesBlockLength], key: symmetricKey)
                }
            }
        } catch {
            throw .backendFailure
        }
    }
}
#endif
