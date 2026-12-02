// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// Key material held by a reference that overwrites it when released (AGENTS.md §3.8, best effort).
@Suite("Secret bytes")
struct SecretBytesTests {
    @Test("Holds the bytes it was given")
    func holds() {
        let secret = SecretBytes([1, 2, 3])
        #expect(secret.bytes == [1, 2, 3])
    }

    @Test("wipe(), which deinit runs, overwrites every byte with zero and keeps the length")
    func wipe() {
        let secret = SecretBytes([UInt8](1...32))
        secret.wipe()
        #expect(secret.bytes == [UInt8](repeating: 0, count: 32))
    }

    @Test("KeyFile and CompositeKey keep their key in SecretBytes")
    func keyTypesUseSecretBytes() throws {
        let keyFile = try KeyFile(bytes: [UInt8](repeating: 7, count: 32))
        #expect(keyFile.secret.bytes == [UInt8](repeating: 7, count: 32))
        let composite = try CompositeKey(password: nil, keyFile: keyFile)
        #expect(composite.secret.bytes == composite.rawKey)
    }
}
