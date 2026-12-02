// SPDX-License-Identifier: MPL-2.0

/// Why the KDF parameters (outer header field 11) cannot derive a key. Every refusal happens before the KDF runs.
public enum KDFError: Error, Equatable, Sendable {
    /// A parameter the KDF needs is absent (its key: `$UUID`, `S`, `R`, `V`, `I`, `M`, `P`).
    case missingParameter(String)
    /// A parameter has the wrong value type, or AES-KDF's `S` is not 32 bytes.
    case invalidParameter(String)
    /// `$UUID` names no KDF this library knows (its raw bytes).
    case unknownKDF([UInt8])
    /// The Argon2 parameters are out of the KDBX ranges or above the caller's memory ceiling.
    case argon2(Argon2Error)
    /// The caller asked to stop.
    case cancelled
    /// The platform crypto library failed on valid input.
    case backendFailure
}

/// The KDF named by a KDBX 4 KDF parameters dictionary, with its validated parameters.
///
/// docs/specs/README.md §1.2 (https://keepass.info/help/kb/kdbx.html): `$UUID` (Byte[16]) selects the KDF; AES-KDF
/// takes `S` Byte[32] and `R` UInt64; Argon2d and Argon2id take `V` UInt32, `S` Byte[], `I` UInt64, `M` UInt64 (bytes)
/// and `P` UInt32. Each key must carry exactly its spec type. Other keys are ignored here and kept by the dictionary
/// (KDBX-NOTES G4).
public enum KDFParameters: Sendable, Equatable {
    /// AES-KDF (UUID C9D9F39A-628A-4460-BF74-0D08C18A4FEA); `rounds` is never bounded (lesson K9).
    case aesKDF(seed: [UInt8], rounds: UInt64)
    /// Argon2d (EF636DDF-8C29-444B-91F7-A9A403E30A0C) or Argon2id (9E298B19-56DB-4773-B23D-FC3EC6F0A1E6).
    case argon2(Argon2Parameters)

    static let aesKDFUUID: [UInt8] = [0xC9, 0xD9, 0xF3, 0x9A, 0x62, 0x8A, 0x44, 0x60, 0xBF, 0x74, 0x0D, 0x08, 0xC1, 0x8A, 0x4F, 0xEA]
    static let argon2dUUID: [UInt8] = [0xEF, 0x63, 0x6D, 0xDF, 0x8C, 0x29, 0x44, 0x4B, 0x91, 0xF7, 0xA9, 0xA4, 0x03, 0xE3, 0x0A, 0x0C]
    static let argon2idUUID: [UInt8] = [0x9E, 0x29, 0x8B, 0x19, 0x56, 0xDB, 0x47, 0x73, 0xB2, 0x3D, 0xFC, 0x3E, 0xC6, 0xF0, 0xA1, 0xE6]

    /// Reads and validates the parameters. `argon2MemoryCeilingBytes` is the memory the caller can afford (lesson K1);
    /// its default, the KDBX maximum, refuses nothing KeePass may write (lesson K9).
    public init(
        dictionary: VariantDictionary, argon2MemoryCeilingBytes: UInt64 = Argon2Parameters.maximumMemoryBytes
    ) throws(KDFError) {
        let reader = Reader(dictionary: dictionary)
        let uuid = try reader.bytes("$UUID")
        switch uuid {
        case Self.aesKDFUUID:
            let seed = try reader.bytes("S")
            // The seed is the AES-256 key (kdbx.html: Byte[32]); any other length cannot work.
            guard seed.count == 32 else { throw .invalidParameter("S") }
            self = .aesKDF(seed: seed, rounds: try reader.uint64("R"))
        case Self.argon2dUUID, Self.argon2idUUID:
            let variant: Argon2Variant = uuid == Self.argon2dUUID ? .argon2d : .argon2id
            let (version, salt, iterations) = (try reader.uint32("V"), try reader.bytes("S"), try reader.uint64("I"))
            let (memory, parallelism) = (try reader.uint64("M"), try reader.uint32("P"))
            do {
                self = .argon2(try Argon2Parameters(
                    variant: variant, version: version, salt: salt, iterations: iterations, memoryBytes: memory,
                    parallelism: parallelism, memoryCeilingBytes: argon2MemoryCeilingBytes))
            } catch {
                throw .argon2(error)
            }
        default:
            throw .unknownKDF(uuid)
        }
    }

    /// T = KDF(R), the 32-byte transformed key (kdbx.html "Key computation"). `shouldCancel` is asked during the KDF
    /// (Argon2: before each slice; AES-KDF: every `aesKDFRoundsPerCheck` rounds).
    func transform(_ compositeKey: [UInt8], shouldCancel: @Sendable () -> Bool = { false }) throws(KDFError) -> [UInt8] {
        switch self {
        case .aesKDF(let seed, let rounds):
            do {
                return try PlatformCrypto.aesKDF(key: compositeKey, seed: seed, rounds: rounds, shouldCancel: shouldCancel)
            } catch .cancelled {
                throw .cancelled
            } catch {
                throw .backendFailure
            }
        case .argon2(let parameters):
            do {
                return try parameters.deriveKey(from: compositeKey, shouldCancel: shouldCancel)
            } catch .cancelled {
                throw .cancelled
            } catch {
                throw .argon2(error)
            }
        }
    }

    /// Typed lookups: a missing key and a key of another type are distinct errors.
    private struct Reader {
        let dictionary: VariantDictionary

        func value(_ key: String) throws(KDFError) -> VariantDictionary.Value {
            guard let value = dictionary[key] else { throw .missingParameter(key) }
            return value
        }

        func bytes(_ key: String) throws(KDFError) -> [UInt8] {
            guard case .bytes(let bytes) = try value(key) else { throw .invalidParameter(key) }
            return bytes
        }

        func uint32(_ key: String) throws(KDFError) -> UInt32 {
            guard case .uint32(let number) = try value(key) else { throw .invalidParameter(key) }
            return number
        }

        func uint64(_ key: String) throws(KDFError) -> UInt64 {
            guard case .uint64(let number) = try value(key) else { throw .invalidParameter(key) }
            return number
        }
    }
}
