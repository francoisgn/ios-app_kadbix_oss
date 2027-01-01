// SPDX-License-Identifier: MPL-2.0
import Foundation

extension DatabaseXMLReader {
    /// The typed error of a pre-scan refusal.
    static func error(_ problem: XMLPreScan.Problem) -> KDBXError {
        switch problem {
        case .notUTF8(let offset), .encoding(let offset): .xml(.notUTF8(offset: offset))
        case .doctype: .xml(.doctypeNotAllowed)
        case .processingInstruction(let offset): .xml(.processingInstructionNotAllowed(offset: offset))
        case .declaration(let offset): .xml(.malformedDeclaration(offset: offset))
        case .markup(let offset): .xml(.markupNotAllowed(offset: offset))
        case .tooManyAttributes(let offset): .xml(.tooManyAttributes(offset: offset))
        case .cancelled: .cancelled
        }
    }

    /// The limits for one document: `KDBXOpenOptions`, nil ones derived from the XML length (justified on each option
    /// and in KDBX-NOTES G20).
    struct Limits {
        let elements: Int
        let textBytes: Int
        let unknownItems: Int
        let unknownBytes: Int

        init(_ options: KDBXOpenOptions, xmlLength: Int) {
            elements = options.maximumXMLElements ?? xmlLength / 6 + 4_096
            textBytes = options.maximumXMLTextBytes ?? xmlLength
            unknownItems = options.maximumUnknownXMLItems ?? 10_000 + xmlLength / 32
            unknownBytes = options.maximumUnknownXMLBytes ?? Self.unknownBytes(xmlLength: xmlLength)
        }

        /// The default of `KDBXOpenOptions.maximumUnknownXMLBytes`.
        static func unknownBytes(xmlLength: Int) -> Int { (1 << 20) + xmlLength / 2 }
    }

    /// Attributes the model reads; every other one is kept as unknown content and charged.
    static let modelledAttributes: Set<String> = ["Protected", "ProtectInMemory", "Ref", "ID", "Compressed"]

    /// Charges the attributes of an element that the model does not read.
    func chargeAttributes(_ attributes: [String: String], of name: String) throws(KDBXError) {
        guard !attributes.isEmpty else { return }
        var items = 0, bytes = 0
        for (key, value) in attributes where !Self.modelledAttributes.contains(key) {
            items += 1
            bytes += key.utf8.count + value.utf8.count
        }
        try charge(items: items, bytes: bytes, at: name)
    }

    /// Counts unknown content kept for the writer against its budget (lesson K1: a small compressed file must not make
    /// the reader hold hundreds of megabytes).
    func charge(items: Int, bytes: Int, at name: String?) throws(KDBXError) {
        unknownItems += items
        unknownBytes += bytes
        guard unknownItems <= limits.unknownItems, unknownBytes <= limits.unknownBytes else {
            throw .xml(.unknownContentLimitExceeded(path: path(name)))
        }
    }

    /// `KeePassFile` as read: the parts of `Database` the XML holds.
    struct Document: KeepsUnknownXML {
        var meta = Meta()
        var root: Group
        var deletedObjects: [DeletedObject] = []
        var unknown = UnknownXML()
        /// KDBX 3.1 and plain XML: `Meta/Binaries`, each binary at the index its `ID` gives.
        var binaryPool: [InnerBinary] = []
    }

    /// What the document needs from the file around it.
    struct Configuration {
        /// The inner stream (KDBX 4 inner header, KDBX 3.1 outer header); nil for a plain XML document.
        var stream: InnerRandomStream?
        /// KDBX 3.1: SHA-256 of the outer header, which `Meta/HeaderHash` must equal when present (lesson K8).
        var expectedHeaderHash: [UInt8]?
        /// True for KDBX 3.1 and plain XML: `Meta/Binaries` is the binary pool (in KDBX 4 it is unknown content).
        var readsBinaryPool = false
        /// True for the read-back of a save: a prefix that nothing declares is `malformed`, whatever the platform's parser says of
        /// it. When a file is opened, it gets an address (`XMLNamespace.placeholder`), and the next save declares it.
        var refusesUndeclaredPrefixes = false
        var options: KDBXOpenOptions
    }

    /// Unmasks the next protected value with the inner stream (one stream, document order: lesson K5).
    func unprotect(_ base64: String, path: String) throws(KDBXError) -> SecretBytes {
        guard let stream = configuration.stream else { throw .xml(.protectedValueWithoutStream(path: path)) }
        do {
            return try stream.unprotect(base64)
        } catch {
            throw .xml(.protectedValue(path: path, error))
        }
    }

    /// KDBX 3.1 `Meta/Binaries/Binary` (XSD `TProtectedBinaryDef`): `ID`, Base64 content, `Compressed="True"` for GZip,
    /// `Protected="True"` for the inner stream (in document order, lesson K5). IDs must be unique; returns the ID.
    func addPoolBinary(_ leaf: XMLLeaf) throws(KDBXError) -> Int {
        let binaryPath = path(leaf.name)
        guard let idText = leaf.attributes["ID"], let id = try? XMLValue.integer(idText, minimum: 0) as Int?,
              let compressed = try? XMLValue.bool(leaf.attributes["Compressed"] ?? "") ?? false else {
            throw .xml(.invalidValue(path: binaryPath))
        }
        guard pool[id] == nil else { throw .xml(.duplicateElement(path: binaryPath)) }
        var content: [UInt8]
        if leaf.isProtected {
            content = try unprotect(leaf.text, path: binaryPath).bytes
        } else {
            guard let decoded = XMLText.decodeBase64(leaf.text) else { throw .xml(.invalidValue(path: binaryPath)) }
            content = decoded
        }
        if compressed {
            var compressedContent = content
            content = []
            // The compressed form of a protected binary is a secret too: wiped once inflated.
            defer { PlatformCrypto.zeroize(&compressedContent) }
            do {
                content = try GZip.decompress(
                    compressedContent, maximumOutputBytes: configuration.options.maximumDecompressedBytes,
                    shouldCancel: configuration.options.shouldCancel)
            } catch .cancelled {
                throw .cancelled
            } catch {
                throw .xml(.attachment(path: binaryPath, error))
            }
        }
        pool[id] = InnerBinary(flags: leaf.isProtected ? InnerBinary.protectFlag : 0, content: content)
        return id
    }

    /// The pool as an array: the IDs must be 0 to n - 1 (KeePass writes them so; an index is what entries refer to).
    func binaryPool() throws(KDBXError) -> [InnerBinary] {
        var binaries: [InnerBinary] = []
        binaries.reserveCapacity(pool.count)
        for id in 0..<pool.count {
            guard let binary = pool[id] else { throw .xml(.invalidValue(path: "KeePassFile/Meta/Binaries/Binary")) }
            binaries.append(binary)
        }
        return binaries
    }
}
