// SPDX-License-Identifier: MPL-2.0
import Foundation

extension DatabaseXMLReader {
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
    /// `Protected="True"` for the inner stream (in document order, lesson K5). IDs must be unique.
    func addPoolBinary(_ leaf: XMLLeaf) throws(KDBXError) {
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
