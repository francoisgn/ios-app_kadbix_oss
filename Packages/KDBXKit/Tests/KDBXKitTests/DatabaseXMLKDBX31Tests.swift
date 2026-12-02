// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// KDBX 3.1 parts of the XML on synthetic documents: the `Meta/Binaries` pool (XSD `TProtectedBinaryDef`, protected
/// binaries in document order: lesson K5) and `Meta/HeaderHash` (lesson K8, KDBX-NOTES G1).
@Suite("Database XML reader: KDBX 3.1")
struct DatabaseXMLKDBX31Tests {
    typealias Reader = DatabaseXMLReaderTests
    typealias Masker = DatabaseXMLReaderTests.Masker

    @Test("KDBX 3.1 pool: IDs place the binaries, GZip when Compressed, Protected unmasked in document order")
    func legacyPool() throws {
        let masker = try Masker()
        let protectedContent = try masker.mask("protected attachment")
        let compressed = Data(try GZip.compress(Array("compressed attachment".utf8))).base64EncodedString()
        let afterPool = try masker.mask("after the pool")
        let meta = """
            <Binaries><Binary ID="1" Compressed="True">\(compressed)</Binary>\
            <Binary ID="0" Protected="True">\(protectedContent)</Binary></Binaries>
            """
        let group = Reader.entry("<String><Key>Password</Key><Value Protected=\"True\">\(afterPool)</Value></String>"
            + "<Binary><Key>f</Key><Value Ref=\"1\"/></Binary>")
        let document = try Reader.read(Reader.document(meta: meta, group: group), stream: Reader.stream(), pool: true)
        #expect(document.binaryPool.map { String(bytes: $0.content, encoding: .utf8) } == ["protected attachment", "compressed attachment"])
        #expect(document.binaryPool.map(\.protectInMemory) == [true, false])
        #expect(document.root.entries.first?.field("Password")?.value.text == "after the pool")
    }

    @Test("KDBX 3.1 pool: extra attributes of a Binary are kept on Meta under its ID")
    func legacyPoolAttributes() throws {
        let meta = "<Binaries><Binary ID=\"0\" Future=\"x\">AA==</Binary></Binaries>"
        let document = try Reader.read(Reader.document(meta: meta), pool: true)
        #expect(document.meta.unknown.attributes == [UnknownXMLAttribute(element: "Binaries/Binary#0", name: "Future", value: "x")])
        #expect(document.binaryPool.map(\.content) == [[0]])
    }

    @Test("KDBX 3.1 pool errors: duplicate ID, gap, missing ID, bad GZip, bad Base64")
    func legacyPoolErrors() throws {
        let path = "KeePassFile/Meta/Binaries/Binary"
        func pool(_ binaries: String) -> KDBXError? {
            Reader.error(Reader.document(meta: "<Binaries>\(binaries)</Binaries>"), pool: true)
        }
        #expect(pool("<Binary ID=\"0\">AA==</Binary><Binary ID=\"0\">AA==</Binary>") == .xml(.duplicateElement(path: path)))
        #expect(pool("<Binary ID=\"1\">AA==</Binary>") == .xml(.invalidValue(path: path)))
        #expect(pool("<Binary>AA==</Binary>") == .xml(.invalidValue(path: path)))
        #expect(pool("<Binary ID=\"0\" Compressed=\"True\">AAAA</Binary>") == .xml(.attachment(path: path, .corrupted)))
        #expect(pool("<Binary ID=\"0\">*</Binary>") == .xml(.invalidValue(path: path)))
    }

    @Test("KDBX 3.1 HeaderHash: equal accepted, different refused, absent accepted (KDBX-NOTES G1), not Base64 refused")
    func headerHash() throws {
        let hash = PlatformCrypto.sha256(Array("synthetic header".utf8))
        let stored = Data(hash).base64EncodedString()
        #expect(Reader.error(Reader.document(meta: "<HeaderHash>\(stored)</HeaderHash>"), headerHash: hash) == nil)
        var other = hash
        other[0] ^= 0x80
        #expect(Reader.error(Reader.document(meta: "<HeaderHash>\(stored)</HeaderHash>"), headerHash: other) == .headerHashMismatch)
        #expect(Reader.error(Reader.document(meta: "<HeaderHash>AAAA</HeaderHash>"), headerHash: hash) == .headerHashMismatch)
        #expect(Reader.error(Reader.document(), headerHash: hash) == nil)
        #expect(Reader.error(Reader.document(meta: "<HeaderHash>*</HeaderHash>"), headerHash: hash)
            == .xml(.invalidValue(path: "KeePassFile/Meta/HeaderHash")))
        // KDBX 4: HeaderHash is obsolete and not compared.
        #expect(Reader.error(Reader.document(meta: "<HeaderHash>AAAA</HeaderHash>")) == nil)
    }

    @Test("A dangling binary reference is kept as read and resolves to nil")
    func danglingReference() throws {
        let document = try Reader.read(Reader.document(group: Reader.entry("<Binary><Key>f</Key><Value Ref=\"9\"/></Binary>")))
        let database = Database(formatVersion: FormatVersion(major: 4, minor: 0), document: document, binaries: [])
        let reference = try #require(database.root.entries.first?.binaries.first)
        #expect(reference.ref == 9 && database.binary(reference) == nil)
    }
}
