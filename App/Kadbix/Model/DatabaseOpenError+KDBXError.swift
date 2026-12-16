// SPDX-License-Identifier: MPL-2.0
import KDBXKit

/// Every engine error, case by case, to the message the user needs. No `default`: a new engine case does not compile
/// until it is placed here (a `default` hid KDBX 5 files behind "damaged", review round 2).
extension DatabaseOpenError {
    // One flat case per engine error is the point (exhaustive, reviewable): the branch count is the error count.
    // swiftlint:disable:next cyclomatic_complexity
    init(_ error: KDBXError) {
        switch error {
        case .wrongKeyOrCorrupted: self = .wrongPassword
        case .header(let error): self = Self(error)
        case .versionNotSupportedYet, .unknownCipher: self = .unsupported
        case .kdf(let error): self = Self(error)
        case .blockStream(let error): self = Self(error)
        case .hashedBlockStream(let error): self = Self(error)
        case .decompression(let error): self = Self(error)
        case .innerHeader(let error): self = Self(error)
        case .innerStream(let error): self = Self(error)
        case .xml(let error): self = Self(error)
        case .cancelled: self = .cancelled
        case .truncated, .headerCorrupted, .invalidEncryptionIV, .payloadCorrupted, .backendFailure, .headerHashMismatch:
            self = .damaged
        }
    }

    init(_ error: OuterHeaderError) {
        switch error {
        case .signature(.notKeePass), .signature(.truncated): self = .notADatabase
        case .signature(.legacyKDB), .signature(.unsupportedVersion): self = .unsupported
        case .variantDictionary(_, .unsupportedVersion): self = .unsupported
        case .variantDictionary(_, .truncated), .variantDictionary(_, .negativeLength), .variantDictionary(_, .invalidKey),
             .variantDictionary(_, .invalidValue), .variantDictionary(_, .duplicateKey), .variantDictionary(_, .trailingBytes):
            self = .damaged
        case .truncated, .missingEndOfHeader, .negativeLength, .duplicateField, .invalidField, .missingField:
            self = .damaged
        }
    }

    init(_ error: KDFError) {
        switch error {
        case .unknownKDF: self = .unsupported
        case .argon2(let error): self = Self(error)
        case .cancelled: self = .cancelled
        case .missingParameter, .invalidParameter, .backendFailure: self = .damaged
        }
    }

    init(_ error: Argon2Error) {
        switch error {
        // Argon2id below 8 KiB per lane: valid KDBX that Kadbix does not read yet (KDBX-NOTES G16).
        case .unsupportedVersion, .memoryBelowLaneMinimum: self = .unsupported
        case .memoryAboveCeiling: self = .kdfMemoryAboveLimit
        case .cancelled: self = .cancelled
        case .saltLengthOutOfRange, .iterationsOutOfRange, .memoryOutOfRange, .memoryNotMultipleOfKiB,
             .parallelismOutOfRange, .tagLengthOutOfRange, .inputTooLong:
            self = .damaged
        }
    }

    init(_ error: HMACBlockStreamError) {
        switch error {
        case .cancelled: self = .cancelled
        case .truncated, .negativeBlockSize, .authenticationFailed, .missingFinalBlock, .trailingBytes: self = .damaged
        }
    }

    init(_ error: HashedBlockStreamError) {
        switch error {
        case .cancelled: self = .cancelled
        case .truncated, .unexpectedIndex, .negativeBlockSize, .hashMismatch, .missingFinalBlock, .trailingBytes:
            self = .damaged
        }
    }

    init(_ error: GZipError) {
        switch error {
        case .outputAboveCeiling: self = .tooLarge
        case .cancelled: self = .cancelled
        case .corrupted, .truncated, .backendFailure: self = .damaged
        }
    }

    init(_ error: InnerHeaderError) {
        switch error {
        case .unsupportedStreamID: self = .unsupported
        case .notKDBX4, .truncated, .missingEndOfHeader, .negativeLength, .duplicateField, .missingField, .invalidField:
            self = .damaged
        }
    }

    init(_ error: InnerRandomStreamError) {
        switch error {
        case .unsupportedStreamID: self = .unsupported
        case .invalidBase64, .keystreamExhausted, .backendFailure: self = .damaged
        }
    }

    init(_ error: DatabaseXMLError) {
        switch error {
        case .depthLimitExceeded, .elementLimitExceeded, .unknownContentLimitExceeded, .textLimitExceeded: self = .tooLarge
        case .attachment(_, let error): self = Self(error)
        case .malformed, .notUTF8, .processingInstructionNotAllowed, .malformedDeclaration, .markupNotAllowed,
             .tooManyAttributes, .doctypeNotAllowed, .notKeePassFile, .missingElement, .duplicateElement, .invalidValue,
             .unexpectedText, .protectedValue, .protectedValueWithoutStream:
            self = .damaged
        }
    }
}
