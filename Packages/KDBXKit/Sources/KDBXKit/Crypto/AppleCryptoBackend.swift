// SPDX-License-Identifier: MPL-2.0
// Apple platforms only. Not compiled on Linux: checked by the macOS CI (docs/CI.md), same tests as Linux.
#if canImport(CryptoKit)
import CommonCrypto

/// AES through CommonCrypto (hardware AES on Apple silicon); SHA-2, HMAC and randomness come from CryptoKit in the
/// shared `CryptoBackend` extension.
enum AppleCryptoBackend: CryptoBackend {
    static func rawAES256CBC(
        _ operation: AESOperation, _ data: [UInt8], key: [UInt8], iv: [UInt8]
    ) throws(CryptoError) -> [UInt8] {
        let ccOperation = operation == .encrypt ? CCOperation(kCCEncrypt) : CCOperation(kCCDecrypt)
        var output = [UInt8](repeating: 0, count: data.count)
        var moved = 0
        // Options 0: CBC (CommonCrypto's default mode) without PKCS#7, which the shared extension handles.
        let status = output.withUnsafeMutableBytes { outputBytes in
            data.withUnsafeBytes { inputBytes in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            ccOperation, CCAlgorithm(kCCAlgorithmAES), CCOptions(0),
                            keyBytes.baseAddress, keyBytes.count, ivBytes.baseAddress,
                            inputBytes.baseAddress, inputBytes.count,
                            outputBytes.baseAddress, outputBytes.count, &moved
                        )
                    }
                }
            }
        }
        guard status == CCCryptorStatus(kCCSuccess), moved == data.count else { throw .backendFailure }
        return output
    }

    /// One ECB cryptor for all rounds, so the key is expanded once (AES-KDF runs millions of rounds on device).
    static func rawAES256ECBEncrypt(_ data: inout [UInt8], key: [UInt8], rounds: UInt64) throws(CryptoError) {
        var cryptorRef: CCCryptorRef?
        let created = key.withUnsafeBytes { keyBytes in
            CCCryptorCreate(
                CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                keyBytes.baseAddress, keyBytes.count, nil, &cryptorRef
            )
        }
        guard created == CCCryptorStatus(kCCSuccess), let cryptor = cryptorRef else { throw .backendFailure }
        defer { CCCryptorRelease(cryptor) }

        var scratch = [UInt8](repeating: 0, count: data.count)
        defer { zeroize(&scratch) }
        var succeeded = true
        data.withUnsafeMutableBytes { dataBytes in
            scratch.withUnsafeMutableBytes { scratchBytes in
                // Each round reads one buffer and writes the other; the roles swap after every round.
                var source = dataBytes, target = scratchBytes
                var moved = 0
                var round: UInt64 = 0
                while round < rounds {
                    let status = CCCryptorUpdate(
                        cryptor, source.baseAddress, source.count, target.baseAddress, target.count, &moved
                    )
                    guard status == CCCryptorStatus(kCCSuccess), moved == source.count else {
                        succeeded = false
                        return
                    }
                    swap(&source, &target)
                    round += 1
                }
                // After an odd number of rounds the result sits in the scratch buffer.
                if !rounds.isMultiple(of: 2) {
                    dataBytes.copyMemory(from: UnsafeRawBufferPointer(scratchBytes))
                }
            }
        }
        guard succeeded else { throw .backendFailure }
    }
}
#endif
