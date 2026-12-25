// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The streaming XML reader on synthetic documents (XSD https://keepass.info/help/download/KDBX_XML.xsd): values,
/// 4.1 items, unknown content kept (KDBX-NOTES G4), protected values in document order (G10, K5), KDBX 3.1 pool and
/// HeaderHash (K8). Hostile documents are in `DatabaseXMLHostileTests`.
@Suite("Database XML reader")
struct DatabaseXMLReaderTests {
    typealias Document = DatabaseXMLReader.Document

    /// A synthetic inner-stream key (a formula, not key material) and the stream ID used for masking.
    static let streamKey = [UInt8](0..<64).map { $0 &* 7 &+ 3 }

    static func stream() throws -> InnerRandomStream {
        try InnerRandomStream(id: InnerRandomStream.Algorithm.chaCha20.rawValue, key: streamKey)
    }

    /// Masks values as a writer would: XOR with the same keystream, in the order given (the stream is symmetric).
    final class Masker {
        let stream: InnerRandomStream

        init() throws {
            stream = try DatabaseXMLReaderTests.stream()
        }

        func mask(_ plaintext: String) throws -> String {
            let masked = try stream.unprotect(Data(plaintext.utf8).base64EncodedString()).bytes
            return Data(masked).base64EncodedString()
        }
    }

    static func read(
        _ xml: String, stream: InnerRandomStream? = nil, headerHash: [UInt8]? = nil, pool: Bool = false,
        options: KDBXOpenOptions = .tests()
    ) throws(KDBXError) -> Document {
        let configuration = DatabaseXMLReader.Configuration(
            stream: stream, expectedHeaderHash: headerHash, readsBinaryPool: pool, options: options)
        return try DatabaseXMLReader.read(Array(xml.utf8)[...], configuration: configuration)
    }

    static func error(
        _ xml: String, stream: InnerRandomStream? = nil, headerHash: [UInt8]? = nil, pool: Bool = false,
        options: KDBXOpenOptions = .tests()
    ) -> KDBXError? {
        do {
            _ = try read(xml, stream: stream, headerHash: headerHash, pool: pool, options: options)
            return nil
        } catch {
            return error
        }
    }

    static let zero = "AAAAAAAAAAAAAAAAAAAAAA=="
    static let uuidA = "AQIDBAUGBwgJCgsMDQ4PEA=="

    /// A document with `meta` in Meta and `group` as the root group's content after its UUID.
    static func document(meta: String = "", group: String = "", root: String = "", file: String = "") -> String {
        "<KeePassFile><Meta>\(meta)</Meta><Root><Group><UUID>\(zero)</UUID>\(group)</Group>\(root)</Root>\(file)</KeePassFile>"
    }

    static func entry(_ content: String, uuid: String = uuidA) -> String {
        "<Entry><UUID>\(uuid)</UUID>\(content)</Entry>"
    }

    static let timestamps = TestVectors.load("xml-model").filter { $0.string("group") == "timestamp" }

    // MARK: - Values (XSD simple types)

    @Test("TDateTime: Base64 Int64 seconds since 0001-01-01 and ISO text give the same instant (vectors, G9)",
          arguments: timestamps)
    func timestamp(vector: TestVector) throws {
        let seconds = try #require(Int64(vector.string("seconds")))
        #expect(try XMLValue.timestamp(vector.string("base64"))?.secondsSinceYearOne == seconds)
        #expect(try XMLValue.timestamp(vector.string("iso"))?.secondsSinceYearOne == seconds)
        #expect(try XMLValue.timestamp(" \(vector.string("base64"))\n")?.secondsSinceYearOne == seconds)
    }

    @Test("Timestamp vectors: 6 records; Date conversion uses the 2001 reference offset")
    func timestampVectors() throws {
        #expect(Self.timestamps.count == 6)
        let reference = try #require(Self.timestamps.first { $0.string("iso") == "2001-01-01T00:00:00Z" })
        let stamp = KDBXTimestamp(secondsSinceYearOne: try #require(Int64(reference.string("seconds"))))
        #expect(stamp.date == Date(timeIntervalSinceReferenceDate: 0))
    }

    @Test("ISO text: fraction dropped, offsets applied, no zone read as UTC; invalid dates refused")
    func isoText() throws {
        let base = try #require(try XMLValue.timestamp("2026-12-02T09:15:40Z")).secondsSinceYearOne
        #expect(try XMLValue.timestamp("2026-12-02T09:15:40.987Z")?.secondsSinceYearOne == base)
        #expect(try XMLValue.timestamp("2026-12-02T10:15:40+01:00")?.secondsSinceYearOne == base)
        #expect(try XMLValue.timestamp("2026-12-02T09:15:40")?.secondsSinceYearOne == base)
        #expect(try XMLValue.timestamp("2024-02-29T00:00:00Z") != nil)
        #expect(try XMLValue.timestamp("") == nil)
        for invalid in ["2026-13-01T00:00:00Z", "2026-02-29T00:00:00Z", "0000-01-01T00:00:00Z", "2026-12-02 09:15:40Z",
                        "2026-12-02T24:00:00Z", "2026-12-02T09:15:40.Z", "2026-12-02T09:15:40+1", "AAAAAAAAAA==", "yesterday"] {
            #expect(throws: XMLValue.Invalid.self, "\(invalid)") { try XMLValue.timestamp(invalid) }
        }
    }

    @Test("TBool any case, TNullableBoolEx with null, integers with bounds, UUID of 16 bytes")
    func simpleTypes() throws {
        #expect(try XMLValue.bool("True") == true && XMLValue.bool(" false ") == false && XMLValue.bool("TRUE") == true)
        #expect(try XMLValue.bool("") == nil)
        #expect(throws: XMLValue.Invalid.self) { try XMLValue.bool("yes") }
        #expect(try XMLValue.inheritable("null") == .inherit && XMLValue.inheritable("Null") == .inherit)
        #expect(try XMLValue.inheritable("true") == .enabled && XMLValue.inheritable("False") == .disabled)
        #expect(try XMLValue.integer("-1", minimum: Int64(-1)) == -1)
        #expect(throws: XMLValue.Invalid.self) { try XMLValue.integer("-2", minimum: Int64(-1)) }
        #expect(throws: XMLValue.Invalid.self) { try XMLValue.integer("4294967296") as UInt32? }
        #expect(throws: XMLValue.Invalid.self) { try XMLValue.uuid("AAAAAAAAAAAAAAAAAAAA") }
        #expect(try XMLValue.uuid(Self.uuidA)?.uuidString == "01020304-0506-0708-090A-0B0C0D0E0F10")
    }

    @Test("Base64 decoder (RFC 4648 §4): what Foundation encodes, strict length, padding and alphabet, white space anywhere")
    func base64() {
        var generator = SplitMix64(seed: 64)
        for length in 0..<200 {
            let bytes = (0..<length).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
            let encoded = Data(bytes).base64EncodedString()
            #expect(XMLText.decodeBase64(encoded) == bytes)
            #expect(XMLText.decodeBase64(" \n" + encoded.map { "\($0)\t" }.joined()) == bytes)
        }
        for invalid in ["A", "AA", "AAA", "A===", "====", "AA=A", "=AAA", "AA==AAAA", "AAAA=", "AA-A", "AA_A", "AAA\u{0}", "é"] {
            #expect(XMLText.decodeBase64(invalid) == nil, "\(invalid)")
        }
    }

    // MARK: - The model

    @Test("Every modelled element of Meta, with the 4.1 custom icon and custom data items")
    func fullMeta() throws {
        let meta = """
            <Generator>Synthetic</Generator><SettingsChanged>2026-01-01T00:00:00Z</SettingsChanged>\
            <DatabaseName>Name é</DatabaseName><DatabaseDescription>Description</DatabaseDescription>\
            <DefaultUserName>user</DefaultUserName><MaintenanceHistoryDays>365</MaintenanceHistoryDays><Color>#FF0000</Color>\
            <MasterKeyChangeRec>-1</MasterKeyChangeRec><MasterKeyChangeForce>30</MasterKeyChangeForce>\
            <MasterKeyChangeForceOnce>True</MasterKeyChangeForceOnce>\
            <MemoryProtection><ProtectTitle>False</ProtectTitle><ProtectPassword>True</ProtectPassword></MemoryProtection>\
            <CustomIcons><Icon><UUID>\(Self.uuidA)</UUID><Data>iVBORw==</Data><Name>Icon name</Name>\
            <LastModificationTime>2026-01-02T00:00:00Z</LastModificationTime></Icon></CustomIcons>\
            <RecycleBinEnabled>False</RecycleBinEnabled><RecycleBinUUID>\(Self.uuidA)</RecycleBinUUID>\
            <HistoryMaxItems>-1</HistoryMaxItems><HistoryMaxSize>6291456</HistoryMaxSize>\
            <CustomData><Item><Key>k</Key><Value>v</Value><LastModificationTime>2026-01-03T00:00:00Z</LastModificationTime>\
            </Item></CustomData>
            """
        let document = try Self.read(Self.document(meta: meta))
        #expect(document.meta.generator == "Synthetic" && document.meta.databaseName == "Name é")
        #expect(document.meta.maintenanceHistoryDays == 365 && document.meta.color == "#FF0000")
        #expect(document.meta.masterKeyChangeRecommended == -1 && document.meta.masterKeyChangeForced == 30)
        #expect(document.meta.masterKeyChangeForceOnce == true && document.meta.recycleBinEnabled == false)
        #expect(document.meta.memoryProtection?.protectPassword == true && document.meta.memoryProtection?.protectURL == nil)
        #expect(document.meta.customIcons.first?.name == "Icon name" && document.meta.customIcons.first?.data == [0x89, 0x50, 0x4E, 0x47])
        #expect(document.meta.customIcons.first?.lastModificationTime != nil)
        #expect(document.meta.historyMaxItems == -1 && document.meta.historyMaxSize == 6_291_456)
        #expect(document.meta.customData.first?.lastModificationTime != nil)
    }

    @Test("Every modelled element of Group, Entry, AutoType, Times, DeletedObjects, with the 4.1 items")
    func fullTree() throws {
        let group = """
            <Name>Root</Name><Notes>Notes</Notes><IconID>48</IconID><IsExpanded>True</IsExpanded>\
            <EnableAutoType>false</EnableAutoType><EnableSearching>null</EnableSearching>\
            <PreviousParentGroup>\(Self.uuidA)</PreviousParentGroup><Tags>a;b</Tags>\
            <CustomData><Item><Key>gk</Key><Value>gv</Value></Item></CustomData>
            """ + Self.entry("""
            <IconID>1</IconID><CustomIconUUID>\(Self.uuidA)</CustomIconUUID><ForegroundColor>#000000</ForegroundColor>\
            <OverrideURL>cmd://x</OverrideURL><QualityCheck>False</QualityCheck><Tags>x,y</Tags>\
            <PreviousParentGroup>\(Self.zero)</PreviousParentGroup>\
            <Times><CreationTime>2026-01-01T00:00:00Z</CreationTime><Expires>True</Expires><UsageCount>7</UsageCount></Times>\
            <String><Key>Title</Key><Value>T</Value></String><String><Key>Empty</Key><Value/></String>\
            <Binary><Key>a.txt</Key><Value Ref="0"/></Binary>\
            <AutoType><Enabled>True</Enabled><DataTransferObfuscation>1</DataTransferObfuscation>\
            <DefaultSequence>{USERNAME}</DefaultSequence><Association><Window>W</Window>\
            <KeystrokeSequence>{PASSWORD}</KeystrokeSequence></Association></AutoType>\
            <CustomData><Item><Key>ek</Key><Value>ev</Value></Item></CustomData>
            """) + "<Group><UUID>\(Self.uuidA)</UUID><Name>Child</Name></Group>"
        let root = "<DeletedObjects><DeletedObject><UUID>\(Self.uuidA)</UUID><DeletionTime>2026-01-04T00:00:00Z</DeletionTime>"
            + "</DeletedObject></DeletedObjects>"
        let document = try Self.read(Self.document(group: group, root: root))
        let rootGroup = document.root
        #expect(rootGroup.name == "Root" && rootGroup.iconID == 48 && rootGroup.isExpanded == true)
        #expect(rootGroup.enableAutoType == .disabled && rootGroup.enableSearching == .inherit)
        #expect(rootGroup.previousParentGroup?.uuidString == "01020304-0506-0708-090A-0B0C0D0E0F10")
        #expect(rootGroup.tagList == ["a", "b"] && rootGroup.customData.map(\.key) == ["gk"])
        #expect(rootGroup.groups.map(\.name) == ["Child"])
        let entry = try #require(rootGroup.entries.first)
        #expect(entry.iconID == 1 && entry.customIconUUID != nil && entry.foregroundColor == "#000000")
        #expect(entry.qualityCheck == false && entry.tagList == ["x", "y"] && entry.previousParentGroup == zeroUUID)
        #expect(entry.times?.expires == true && entry.times?.usageCount == 7 && entry.times?.creation != nil)
        #expect(entry.fields.map(\.key) == ["Title", "Empty"] && entry.field("Empty")?.value.text == "")
        #expect(entry.binaries.map(\.key) == ["a.txt"] && entry.binaries.first?.ref == 0)
        #expect(entry.autoType?.dataTransferObfuscation == 1 && entry.autoType?.associations.first?.window == "W")
        #expect(entry.customData.map(\.value) == ["ev"])
        #expect(document.deletedObjects.count == 1 && document.deletedObjects.first?.deletionTime != nil)
    }

    @Test("Children in any order, as pykeepass writes them (String and Tags after AutoType, Group before Entry)")
    func anyOrder() throws {
        let group = "<Group><UUID>\(Self.uuidA)</UUID><Name>Sub</Name></Group>"
            + Self.entry("<AutoType/><Tags>t</Tags><String><Key>Title</Key><Value>Late</Value></String>")
        let document = try Self.read(Self.document(group: group))
        #expect(document.root.groups.count == 1)
        #expect(document.root.entries.first?.field("Title")?.value.text == "Late")
    }

    // MARK: - Unknown content (G4)

    @Test("Unknown elements and attributes are kept with their container and position, nested content included")
    func unknownKept() throws {
        let xml = Self.document(
            meta: "<Generator>G</Generator><FuturePlugin Version=\"2\"><Setting a=\"1\">on<Deep/>tail</Setting></FuturePlugin>",
            group: Self.entry("<Future>x</Future><String Kind=\"k\"><Key>Title</Key><Value Lang=\"fr\">T</Value></String>"
                + "<History Note=\"n\"><Odd/>" + Self.entry("") + "</History>"),
            root: "<RootExtra/>", file: "<AfterRoot/>")
        let document = try Self.read(xml.replacingOccurrences(of: "<KeePassFile>", with: "<KeePassFile Flag=\"1\">"))
        let future = try #require(document.meta.unknown.elements.first)
        #expect(future.container == "" && future.position == 1 && future.fragment.name == "FuturePlugin")
        #expect(future.fragment.attributes == [XMLAttribute(name: "Version", value: "2")])
        guard case .element(let setting) = future.fragment.content.first else { Issue.record("no child"); return }
        #expect(setting.attributes == [XMLAttribute(name: "a", value: "1")] && setting.content.count == 3)
        if case .text(let text) = setting.content.first { #expect(text == "on") } else { Issue.record("no text") }
        let entry = try #require(document.root.entries.first)
        #expect(entry.unknown.elements.map { "\($0.container):\($0.position):\($0.fragment.name)" } == [":1:Future", "History:0:Odd"])
        #expect(entry.unknown.attributes == [UnknownXMLAttribute(element: "History", name: "Note", value: "n")])
        let field = try #require(entry.fields.first)
        #expect(field.unknown.attributes == [UnknownXMLAttribute(element: "", name: "Kind", value: "k"),
                                             UnknownXMLAttribute(element: "Value", name: "Lang", value: "fr")])
        #expect(entry.history.count == 1)
        let documentUnknown = document.unknown.elements.map { "\($0.container):\($0.position):\($0.fragment.name)" }
        #expect(documentUnknown == ["Root:1:RootExtra", ":2:AfterRoot"])
        #expect(document.unknown.attributes == [UnknownXMLAttribute(element: "", name: "Flag", value: "1")])
    }

    @Test("KDBX 4: Meta/Binaries is not the pool (the inner header is): kept as unknown content")
    func kdbx4MetaBinariesKept() throws {
        let document = try Self.read(Self.document(meta: "<Binaries><Binary ID=\"0\">AAAA</Binary></Binaries>"))
        #expect(document.binaryPool.isEmpty && document.meta.unknown.elements.map(\.fragment.name) == ["Binaries"])
    }

    // MARK: - Protected values (G10, K5)

    @Test("One stream in document order: Meta-level unknown, entry, history, unknown element, known leaf with Protected")
    func protectedOrder() throws {
        let masker = try Masker()
        let values = ["meta-unknown", "entry-password", "history-password", "", "unknown-in-entry", "group-notes", "last"]
        let masked = try values.map(masker.mask)
        let xml = Self.document(
            meta: "<Plugin><Secret Protected=\"True\">\(masked[0])</Secret></Plugin>",
            group: Self.entry("""
                <String><Key>Password</Key><Value Protected="True">\(masked[1])</Value></String>\
                <History>\(Self.entry("<String><Key>Password</Key><Value Protected=\"True\">\(masked[2])</Value></String>"))\
                </History><String><Key>Empty</Key><Value Protected="True"/></String>\
                <Extra Protected="True">\(masked[4])</Extra>
                """) + "<Notes Protected=\"True\">\(masked[5])</Notes>"
                + Self.entry("<String><Key>Password</Key><Value Protected=\"True\">\(masked[6])</Value></String>", uuid: Self.zero))
        let document = try Self.read(xml, stream: Self.stream())
        func secret(_ content: XMLFragmentContent?) -> String? {
            if case .protectedText(let secret) = content { return String(bytes: secret.bytes, encoding: .utf8) }
            return nil
        }
        guard case .element(let metaSecret) = document.meta.unknown.elements.first?.fragment.content.first else {
            Issue.record("Meta plugin not kept")
            return
        }
        #expect(secret(metaSecret.content.first) == values[0])
        let entry = try #require(document.root.entries.first)
        #expect(entry.field("Password")?.value.text == values[1])
        #expect(entry.history.first?.field("Password")?.value.text == values[2])
        #expect(entry.field("Empty")?.value.isProtected == true && entry.field("Empty")?.value.text == "")
        #expect(secret(entry.unknown.elements.first?.fragment.content.first) == values[4])
        // A protected known scalar: its plaintext lands in the field, and `Protected` is kept for the writer (G10).
        #expect(document.root.notes == values[5] && document.root.unknown.elements.isEmpty)
        #expect(document.root.unknown.attributes == [UnknownXMLAttribute(element: "Notes", name: "Protected", value: "True")])
        #expect(document.root.entries.last?.field("Password")?.value.text == values[6])
    }

    @Test("Protected=\"False\" is plain; ProtectInMemory (plain XML) is protected; Protected without a stream is refused")
    func protectionAttributes() throws {
        let xml = Self.document(group: Self.entry("""
            <String><Key>A</Key><Value Protected="False">plain</Value></String>\
            <String><Key>B</Key><Value ProtectInMemory="True">memory</Value></String>
            """))
        let entry = try #require(try Self.read(xml).root.entries.first)
        #expect(entry.field("A")?.value.isProtected == false && entry.field("A")?.value.text == "plain")
        #expect(entry.field("B")?.value.isProtected == true && entry.field("B")?.value.text == "memory")
        let protected = Self.document(group: Self.entry("<String><Key>P</Key><Value Protected=\"True\">AAAA</Value></String>"))
        #expect(Self.error(protected) == .xml(.protectedValueWithoutStream(path: "KeePassFile/Root/Group/Entry/String/Value")))
        let invalid = Self.document(group: Self.entry("<String><Key>P</Key><Value Protected=\"True\">!!</Value></String>"))
        #expect(Self.error(invalid, stream: try Self.stream())
            == .xml(.protectedValue(path: "KeePassFile/Root/Group/Entry/String/Value", .invalidBase64)))
    }
}
