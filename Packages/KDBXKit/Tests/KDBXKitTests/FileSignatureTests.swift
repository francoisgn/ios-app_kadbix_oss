// SPDX-License-Identifier: MPL-2.0
import Testing
@testable import KDBXKit

/// The 12-byte file preamble: two little-endian UInt32 signatures, then the format version as minor/major UInt16.
/// Source: https://keepass.info/help/kb/kdbx_4.html (§File structure) and kdbx_4.1.html.
@Suite("File signature")
struct FileSignatureTests {
    private func preamble(major: UInt16, minor: UInt16, sig2: UInt32 = 0xB54B_FB67) -> [UInt8] {
        var bytes: [UInt8] = []
        for word in [UInt32(0x9AA2_D903), sig2] {
            withUnsafeBytes(of: word.littleEndian) { bytes.append(contentsOf: $0) }
        }
        withUnsafeBytes(of: minor.littleEndian) { bytes.append(contentsOf: $0) }
        withUnsafeBytes(of: major.littleEndian) { bytes.append(contentsOf: $0) }
        return bytes
    }

    @Test("KDBX 4.1 is recognised")
    func kdbx41() throws {
        let sig = try FileSignature(bytes: preamble(major: 4, minor: 1))
        #expect(sig.version == FormatVersion(major: 4, minor: 1))
    }

    @Test("KDBX 3.1 is recognised")
    func kdbx31() throws {
        let sig = try FileSignature(bytes: preamble(major: 3, minor: 1))
        #expect(sig.version == FormatVersion(major: 3, minor: 1))
    }

    @Test("A KeePass 1.x (KDB) file is refused with a dedicated error")
    func kdb() {
        #expect(throws: FileSignatureError.legacyKDB) {
            try FileSignature(bytes: preamble(major: 0, minor: 0, sig2: 0xB54B_FB65))
        }
    }

    @Test("A file that is not KeePass is refused")
    func notKeePass() {
        #expect(throws: FileSignatureError.notKeePass) {
            try FileSignature(bytes: [UInt8](repeating: 0, count: 12))
        }
    }

    @Test("A valid first signature with an unknown second signature is refused")
    func unknownSecondSignature() {
        #expect(throws: FileSignatureError.notKeePass) {
            try FileSignature(bytes: preamble(major: 4, minor: 1, sig2: 0xDEAD_BEEF))
        }
    }

    @Test("A truncated preamble is refused")
    func truncated() {
        #expect(throws: FileSignatureError.truncated) {
            try FileSignature(bytes: Array(preamble(major: 4, minor: 1).prefix(7)))
        }
    }

    @Test("A future major version is refused, a future minor version of a known major is accepted")
    func versions() throws {
        #expect(throws: FileSignatureError.unsupportedVersion(FormatVersion(major: 5, minor: 0))) {
            try FileSignature(bytes: preamble(major: 5, minor: 0))
        }
        #expect(try FileSignature(bytes: preamble(major: 4, minor: 9)).version.major == 4)
    }
}
