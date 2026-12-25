// SPDX-License-Identifier: MPL-2.0
@testable import KDBXKit

// The engine has no default for the Argon2 memory ceiling and for the cancellation (#363): the tests state theirs here,
// the format's maximum and "never", since their files are fixtures or built by the test itself.

extension KDBXOpenOptions {
    static func tests(
        argon2MemoryCeilingBytes: UInt64 = Argon2Parameters.maximumMemoryBytes, maximumDecompressedBytes: Int = Int(Int32.max),
        maximumXMLDepth: Int = 256, maximumXMLElements: Int? = nil, maximumXMLTextBytes: Int? = nil,
        maximumUnknownXMLItems: Int? = nil, maximumUnknownXMLBytes: Int? = nil,
        shouldCancel: @escaping @Sendable () -> Bool = { false }
    ) -> Self {
        Self(
            argon2MemoryCeilingBytes: argon2MemoryCeilingBytes, maximumDecompressedBytes: maximumDecompressedBytes,
            maximumXMLDepth: maximumXMLDepth, maximumXMLElements: maximumXMLElements, maximumXMLTextBytes: maximumXMLTextBytes,
            maximumUnknownXMLItems: maximumUnknownXMLItems, maximumUnknownXMLBytes: maximumUnknownXMLBytes,
            shouldCancel: shouldCancel)
    }
}

extension KDBXSaveOptions {
    static func tests(
        upgradesKDBX3: Bool = false, argon2MemoryCeilingBytes: UInt64 = Argon2Parameters.maximumMemoryBytes,
        readBack: KDBXOpenOptions = .tests(), shouldCancel: @escaping @Sendable () -> Bool = { false }
    ) -> Self {
        Self(
            upgradesKDBX3: upgradesKDBX3, argon2MemoryCeilingBytes: argon2MemoryCeilingBytes, readBack: readBack,
            shouldCancel: shouldCancel)
    }
}

extension KDFParameters {
    static func tests(dictionary: VariantDictionary) throws(KDFError) -> Self {
        try Self(dictionary: dictionary, argon2MemoryCeilingBytes: Argon2Parameters.maximumMemoryBytes)
    }
}

extension KDBXDatabase {
    /// `database` saved, then opened again with the same key.
    static func reopened(_ database: Database, key: CompositeKey, options: KDBXSaveOptions = .tests()) throws -> Database {
        try open(save(database, key: key, options: options), key: key, options: .tests())
    }
}
