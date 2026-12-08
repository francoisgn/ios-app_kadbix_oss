// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Why a protected value cannot be unmasked.
public enum InnerRandomStreamError: Error, Equatable, Sendable {
    /// The stream ID is not one kdbx.html lists (2 Salsa20, 3 ChaCha20).
    case unsupportedStreamID(UInt32)
    /// The protected value is not Base64.
    case invalidBase64
    /// The values are longer than the keystream (2^32 ChaCha20 blocks, 256 GiB): no valid file gets there.
    case keystreamExhausted
    /// The platform crypto library failed on valid input.
    case backendFailure
}

/// The inner random stream that masks the protected values of the XML (docs/specs/README.md §1.2 "Inner encryption",
/// https://keepass.info/help/kb/kdbx.html): one stream cipher instance whose state is never reset, every
/// `Protected="True"` value unmasked in document order (KDBX-NOTES G10, lesson K5: a skipped value garbles every later
/// one).
///
/// Shared by both formats: KDBX 4 takes the ID and key from the inner header (fields 1 and 2, `InnerHeader`), KDBX 3.1
/// from the outer header (fields 10 and 8, LOT-018). One instance per document, used from one thread, in order.
public final class InnerRandomStream {
    /// The stream ciphers kdbx.html lists for the inner encryption.
    public enum Algorithm: UInt32, Sendable {
        /// ID 2: Salsa20, key SHA-256(K), fixed nonce (the KDBX 3.1 default).
        case salsa20 = 2
        /// ID 3: ChaCha20, H = SHA-512(K), key H[0..<32], nonce H[32..<44], block counter 0 (KDBX-NOTES G7).
        case chaCha20 = 3
    }

    /// The cipher in use.
    public let algorithm: Algorithm
    private let cipher: any KeystreamCipher

    /// A stream from a stream ID (inner header field 1, or outer header field 10 in KDBX 3.1) and its key K (inner
    /// header field 2, or outer header field 8): any length, since both ciphers hash it first.
    public init(id: UInt32, key: [UInt8]) throws(InnerRandomStreamError) {
        guard let algorithm = Algorithm(rawValue: id) else { throw .unsupportedStreamID(id) }
        self.algorithm = algorithm
        do {
            switch algorithm {
            case .salsa20: cipher = try PlatformCrypto.innerStreamSalsa20(key: key)
            case .chaCha20: cipher = try PlatformCrypto.innerStreamChaCha20(key: key)
            }
        } catch {
            // The derived key and nonce always have the cipher's lengths: not reachable from any input.
            throw .backendFailure
        }
    }

    /// Unmasks the next protected value: Base64 of (UTF-8 plaintext XOR keystream); returns the plaintext in wipeable
    /// storage (AGENTS.md §3.8) and consumes exactly that many keystream bytes. ASCII white space anywhere in the Base64
    /// is ignored, the four characters .NET `Convert.FromBase64String` ignores (KDBX-NOTES G10: tolerant reader); an empty
    /// value consumes nothing. Invalid Base64 is refused before any keystream is used.
    public func unprotect(_ base64: some StringProtocol) throws(InnerRandomStreamError) -> SecretBytes {
        guard var bytes = XMLText.decodeBase64(base64) else { throw .invalidBase64 }
        do {
            try cipher.xor(&bytes)
        } catch {
            throw .keystreamExhausted
        }
        return SecretBytes(bytes)
    }

    /// Masks the next protected value for the writer (LOT-013): Base64 of (plaintext XOR keystream), the inverse of
    /// `unprotect` (the stream cipher is its own inverse), consuming exactly `plaintext.count` keystream bytes. The
    /// masked copy is zeroed once encoded; an empty value consumes nothing and gives "".
    func protect(_ plaintext: [UInt8]) throws(InnerRandomStreamError) -> String {
        var bytes = plaintext
        defer { for index in bytes.indices { bytes[index] = 0 } }
        do {
            try cipher.xor(&bytes)
        } catch {
            throw .keystreamExhausted
        }
        return Data(bytes).base64EncodedString()
    }
}
