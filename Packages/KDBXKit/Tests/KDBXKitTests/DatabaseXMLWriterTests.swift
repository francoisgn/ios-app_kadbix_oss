// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// The streaming XML writer (LOT-013): the model written back as a KeePass XML document
/// (https://keepass.info/help/download/KDBX_XML.xsd), read again by `DatabaseXMLReader` to the same model: every
/// modelled element, unknown content at its position (KDBX-NOTES G4), protected values masked again in document order
/// with a fresh inner stream (G10, K5), times as Base64 seconds (G9), 4.1 items only when present (G8).
@Suite("Database XML writer")
struct DatabaseXMLWriterTests {
    typealias Reader = DatabaseXMLReaderTests

    /// A second synthetic inner-stream key (a formula, not key material): the writer's fresh stream.
    static let writeKey = [UInt8](0..<64).map { $0 &* 13 &+ 5 }

    static func writeStream() throws -> InnerRandomStream {
        try InnerRandomStream(id: InnerRandomStream.Algorithm.chaCha20.rawValue, key: writeKey)
    }

    static func database(_ document: DatabaseXMLReader.Document) -> Database {
        Database(formatVersion: FormatVersion(major: 4, minor: 1), document: document, binaries: document.binaryPool)
    }

    /// Writes with the fresh stream and returns the XML text.
    static func write(_ database: Database) throws -> [UInt8] {
        try DatabaseXMLWriter.write(database, stream: writeStream())
    }

    /// Reads a written document back with a stream of the writer's key.
    static func reread(_ xml: [UInt8]) throws -> Database {
        let configuration = DatabaseXMLReader.Configuration(stream: try writeStream(), options: .tests())
        return database(try DatabaseXMLReader.read(xml[...], configuration: configuration))
    }

    /// Reads `xml` (synthetic, masked with the reader tests' stream when it has protected values), writes it, reads the
    /// result back, and checks the two models are equal; returns the written bytes.
    @discardableResult
    static func roundTrip(_ xml: String, masked: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) throws -> [UInt8] {
        let original = database(try Reader.read(xml, stream: masked ? Reader.stream() : nil))
        let written = try write(original)
        let again = try reread(written)
        #expect(ModelDump.text(again) == ModelDump.text(original), sourceLocation: sourceLocation)
        return written
    }

    static func string(_ xml: [UInt8]) -> String {
        String(bytes: xml, encoding: .utf8) ?? ""
    }

    /// The element names of a written document, in document order.
    static func tags(_ xml: [UInt8]) -> [String] {
        let text = string(xml)
        return text.split(separator: "<").compactMap { piece -> String? in
            guard let first = piece.first, first != "/", first != "?" else { return nil }
            return String(piece.prefix { $0 != ">" && $0 != " " && $0 != "/" })
        }
    }

    @Test("Texts longer than the buffer's first capacity (64 KiB), with and without entities, read back the same (#363)")
    func longTexts() throws {
        // The writer checks in debug builds that the room it reserved for a text was enough at each byte.
        for unit in ["plain text ", "&amp;&lt;&gt;", "é&#xD;"] {
            let text = String(repeating: unit, count: 20_000)
            try Self.roundTrip(Reader.document(meta: "<DatabaseDescription>\(text)</DatabaseDescription>"))
        }
    }

    // MARK: - Whole model

    /// Every modelled element of `Meta`.
    static let fullMeta = """
        <Generator>Synthetic</Generator><SettingsChanged>2026-01-01T00:00:00Z</SettingsChanged>\
        <DatabaseName>Name é</DatabaseName><DatabaseNameChanged>FUOj4g4AAAA=</DatabaseNameChanged>\
        <DatabaseDescription>Description</DatabaseDescription>\
        <DatabaseDescriptionChanged>FUOj4g4AAAA=</DatabaseDescriptionChanged><DefaultUserName>user</DefaultUserName>\
        <DefaultUserNameChanged>FUOj4g4AAAA=</DefaultUserNameChanged>\
        <MaintenanceHistoryDays>365</MaintenanceHistoryDays><Color>#FF0000</Color>\
        <MasterKeyChanged>FUOj4g4AAAA=</MasterKeyChanged>\
        <MasterKeyChangeRec>-1</MasterKeyChangeRec><MasterKeyChangeForce>30</MasterKeyChangeForce>\
        <MasterKeyChangeForceOnce>True</MasterKeyChangeForceOnce>\
        <MemoryProtection><ProtectTitle>False</ProtectTitle><ProtectUserName>False</ProtectUserName>\
        <ProtectPassword>True</ProtectPassword><ProtectURL>False</ProtectURL><ProtectNotes>True</ProtectNotes>\
        </MemoryProtection>\
        <CustomIcons><Icon><UUID>\(Reader.uuidA)</UUID><Data>iVBORw==</Data><Name>Icon name</Name>\
        <LastModificationTime>2026-01-02T00:00:00Z</LastModificationTime></Icon></CustomIcons>\
        <RecycleBinEnabled>False</RecycleBinEnabled><RecycleBinUUID>\(Reader.uuidA)</RecycleBinUUID>\
        <RecycleBinChanged>FUOj4g4AAAA=</RecycleBinChanged><EntryTemplatesGroup>\(Reader.zero)</EntryTemplatesGroup>\
        <EntryTemplatesGroupChanged>FUOj4g4AAAA=</EntryTemplatesGroupChanged>\
        <HistoryMaxItems>-1</HistoryMaxItems><HistoryMaxSize>6291456</HistoryMaxSize>\
        <LastSelectedGroup>\(Reader.uuidA)</LastSelectedGroup><LastTopVisibleGroup>\(Reader.zero)</LastTopVisibleGroup>\
        <CustomData><Item><Key>k</Key><Value>v</Value><LastModificationTime>2026-01-03T00:00:00Z</LastModificationTime>\
        </Item><Item><Key>k2</Key><Value></Value></Item></CustomData>
        """

    @Test("Every modelled element of Meta, Group, Entry, AutoType, Times, DeletedObjects comes back the same")
    func fullModel() throws {
        let group = """
            <Name>Root</Name><Notes>Notes</Notes><IconID>48</IconID><CustomIconUUID>\(Reader.uuidA)</CustomIconUUID>\
            <Times><CreationTime>FUOj4g4AAAA=</CreationTime><LastModificationTime>FUOj4g4AAAA=</LastModificationTime>\
            <LastAccessTime>FUOj4g4AAAA=</LastAccessTime><ExpiryTime>FUOj4g4AAAA=</ExpiryTime><Expires>False</Expires>\
            <UsageCount>18446744073709551615</UsageCount><LocationChanged>FUOj4g4AAAA=</LocationChanged></Times>\
            <IsExpanded>True</IsExpanded><DefaultAutoTypeSequence>{USERNAME}</DefaultAutoTypeSequence>\
            <EnableAutoType>false</EnableAutoType><EnableSearching>null</EnableSearching>\
            <LastTopVisibleEntry>\(Reader.uuidA)</LastTopVisibleEntry>\
            <PreviousParentGroup>\(Reader.uuidA)</PreviousParentGroup><Tags>a;b</Tags>\
            <CustomData><Item><Key>gk</Key><Value>gv</Value></Item></CustomData>
            """ + Reader.entry("""
            <IconID>1</IconID><CustomIconUUID>\(Reader.uuidA)</CustomIconUUID><ForegroundColor>#000000</ForegroundColor>\
            <BackgroundColor>#FFFFFF</BackgroundColor>\
            <OverrideURL>cmd://x</OverrideURL><QualityCheck>False</QualityCheck><Tags>x,y</Tags>\
            <PreviousParentGroup>\(Reader.zero)</PreviousParentGroup>\
            <Times><CreationTime>2026-01-01T00:00:00Z</CreationTime><Expires>True</Expires><UsageCount>7</UsageCount></Times>\
            <String><Key>Title</Key><Value>T</Value></String><String><Key>Empty</Key><Value/></String>\
            <Binary><Key>a.txt</Key><Value Ref="0"/></Binary><Binary><Key>b.bin</Key><Value Ref="3"/></Binary>\
            <AutoType><Enabled>True</Enabled><DataTransferObfuscation>1</DataTransferObfuscation>\
            <DefaultSequence>{USERNAME}</DefaultSequence><Association><Window>W</Window>\
            <KeystrokeSequence>{PASSWORD}</KeystrokeSequence></Association><Association><Window>W2</Window>\
            <KeystrokeSequence></KeystrokeSequence></Association></AutoType>\
            <CustomData><Item><Key>ek</Key><Value>ev</Value></Item></CustomData>\
            <History>\(Reader.entry("<String><Key>Title</Key><Value>Old</Value></String>"))</History>
            """) + "<Group><UUID>\(Reader.uuidA)</UUID><Name>Child</Name><EnableAutoType>true</EnableAutoType></Group>"
        let root = "<DeletedObjects><DeletedObject><UUID>\(Reader.uuidA)</UUID><DeletionTime>2026-01-04T00:00:00Z</DeletionTime>"
            + "</DeletedObject></DeletedObjects>"
        try Self.roundTrip(Reader.document(meta: Self.fullMeta, group: group, root: root))
    }

    @Test("Children in the order of the XSD sequences (KDBX_XML.xsd), entries before child groups")
    func schemaOrder() throws {
        let xml = Reader.document(
            meta: "<CustomData><Item><Value>v</Value><Key>k</Key></Item></CustomData><Color>#FFFFFF</Color><Generator>G</Generator>",
            group: Reader.entry("""
                <History>\(Reader.entry(""))</History><CustomData><Item><Key>k</Key><Value>v</Value></Item></CustomData>\
                <AutoType><Association><KeystrokeSequence>s</KeystrokeSequence><Window>w</Window></Association>\
                <Enabled>True</Enabled></AutoType>\
                <Binary><Value Ref="0"/><Key>b</Key></Binary><String><Value>v</Value><Key>Title</Key></String>\
                <Times><UsageCount>1</UsageCount><CreationTime>FUOj4g4AAAA=</CreationTime></Times>\
                <PreviousParentGroup>\(Reader.zero)</PreviousParentGroup><Tags>t</Tags><QualityCheck>True</QualityCheck>\
                <IconID>0</IconID>
                """) + "<Group><UUID>\(Reader.uuidA)</UUID></Group><Tags>g</Tags><Name>N</Name>",
            root: "<DeletedObjects><DeletedObject><DeletionTime>FUOj4g4AAAA=</DeletionTime><UUID>\(Reader.zero)</UUID>"
                + "</DeletedObject></DeletedObjects>")
        let written = try Self.roundTrip(xml)
        #expect(Self.tags(written) == [
            "KeePassFile", "Meta", "Generator", "DatabaseName", "DatabaseDescription", "DefaultUserName", "Color",
            "CustomData", "Item", "Key", "Value",
            "Root", "Group", "UUID", "Name", "Notes", "DefaultAutoTypeSequence", "Tags",
            "Entry", "UUID", "IconID", "ForegroundColor", "BackgroundColor", "OverrideURL", "QualityCheck", "Tags",
            "PreviousParentGroup", "Times", "CreationTime", "UsageCount",
            "String", "Key", "Value", "Binary", "Key", "Value", "AutoType", "Enabled", "Association", "Window",
            "KeystrokeSequence", "CustomData", "Item", "Key", "Value",
            "History", "Entry", "UUID", "ForegroundColor", "BackgroundColor", "OverrideURL", "Tags",
            "Group", "UUID", "Name", "Notes", "DefaultAutoTypeSequence", "DeletedObjects", "DeletedObject", "UUID", "DeletionTime"
        ])
    }

    @Test("Declaration, tab indentation, times as Base64 Int64 even when read as ISO text (G9), TBool spelled True/False")
    func spelling() throws {
        let xml = Reader.document(
            meta: "<RecycleBinEnabled>true</RecycleBinEnabled><SettingsChanged>2026-01-01T00:00:00Z</SettingsChanged>",
            group: "<EnableAutoType>NULL</EnableAutoType><EnableSearching>FALSE</EnableSearching>")
        let written = try Self.roundTrip(xml)
        let text = Self.string(written)
        #expect(text.hasPrefix("<?xml version=\"1.0\" encoding=\"utf-8\" standalone=\"yes\"?>\n<KeePassFile>\n\t<Meta>\n\t\t"))
        // 2026-01-01T00:00:00Z = 63 902 822 400 s since 0001-01-01 (Python `datetime` difference).
        var seconds = Int64(63_902_822_400).littleEndian
        let base64 = withUnsafeBytes(of: &seconds) { Data($0).base64EncodedString() }
        #expect(text.contains("<SettingsChanged>\(base64)</SettingsChanged>"))
        #expect(text.contains("<RecycleBinEnabled>True</RecycleBinEnabled>"))
        #expect(text.contains("<EnableAutoType>Null</EnableAutoType>") && text.contains("<EnableSearching>False</EnableSearching>"))
        #expect(text.hasSuffix("</KeePassFile>\n"))
    }

    @Test("4.1 items only when the model has them; HeaderHash (KDBX 3.1) never written; empty text written where KeePass does")
    func optionalItems() throws {
        let xml = Reader.document(
            meta: "<HeaderHash>AAAA</HeaderHash><DatabaseName></DatabaseName>",
            group: "<Tags></Tags>" + Reader.entry("<Tags/><String><Key>Title</Key><Value/></String>"))
        let original = Self.database(try Reader.read(xml))
        let written = try Self.write(original)
        // KeePass 2.62 writes these strings even when empty (keepass-2.62 fixtures); an empty group Tags (4.1) is not.
        #expect(Self.tags(written) == [
            "KeePassFile", "Meta", "Generator", "DatabaseName", "DatabaseDescription", "DefaultUserName", "Color",
            "Root", "Group", "UUID", "Name", "Notes", "DefaultAutoTypeSequence",
            "Entry", "UUID", "ForegroundColor", "BackgroundColor", "OverrideURL", "Tags", "String", "Key", "Value"
        ])
        #expect(try Self.reread(written).meta.headerHash == nil)
    }

    // MARK: - Text

    @Test("Markup characters, CR, tabs, surrounding spaces and non-ASCII text survive in text and attributes")
    func escaping() throws {
        let value = "  a & b < c > d \" e ' f\r\ng\th ]]> 日本語 🔐  "
        let xml = Reader.document(group: Reader.entry("""
            <String><Key>K &amp; &lt;key&gt;</Key><Value>\(Self.escape(value))</Value></String>\
            <Plugin note="\(Self.escape(value))">\(Self.escape(value))</Plugin>
            """))
        let written = try Self.roundTrip(xml)
        let again = try Self.reread(written)
        #expect(again.root.entries.first?.field("K & <key>")?.value.text == value)
        let plugin = try #require(again.root.entries.first?.unknown.elements.first?.fragment)
        #expect(plugin.attributes == [XMLAttribute(name: "note", value: value)])
    }

    @Test("A character XML 1.0 cannot carry is refused with its path, not written")
    func invalidCharacter() throws {
        var database = Self.database(try Reader.read(Reader.document(group: Reader.entry(""))))
        for bad in ["a\u{1}b", "\u{FFFE}", "x\u{FFFF}", "\u{0}"] {
            database.root.entries[0].fields = [EntryField(key: "Title", value: .plain(bad))]
            #expect(throws: DatabaseXMLWriteError.invalidCharacter(path: "KeePassFile/Root/Group/Entry/String/Value")) {
                try Self.write(database)
            }
        }
        database.root.entries[0].fields = []
        // Neighbours of the refused U+FFFE/U+FFFF share their bytes 0xBE and 0xBF: "ž" (C5 BE), U+FFBE and U+FFBF (EF BE BE,
        // EF BE BF), U+EFBF (EE BE BF).
        database.root.name = "tab\tLF\nCR\r ok \u{FFFD}\u{10FFFF} ž \u{FFBE}\u{FFBF}\u{EFBF}\u{BF}\u{BE}"
        #expect(try Self.reread(Self.write(database)).root.name == database.root.name)
    }

    @Test("An unknown element or attribute name that is not an XML name is refused with its path")
    func invalidName() throws {
        var database = Self.database(try Reader.read(Reader.document()))
        for bad in ["", "a b", "a<b", "1a", "a>", "a&b", "a\"b", "a=b", "a/b"] {
            database.meta.unknown.elements = [UnknownXMLElement(
                container: "", position: 0, fragment: XMLFragment(name: bad, attributes: [], content: []))]
            #expect(throws: DatabaseXMLWriteError.invalidName(path: "KeePassFile/Meta")) { try Self.write(database) }
            database.meta.unknown.elements = [UnknownXMLElement(
                container: "", position: 0, fragment: XMLFragment(name: "Ok", attributes: [XMLAttribute(name: bad, value: "")],
                                                                   content: []))]
            #expect(throws: DatabaseXMLWriteError.invalidName(path: "KeePassFile/Meta/Ok")) { try Self.write(database) }
        }
    }

    // MARK: - Unknown content (G4)

    @Test("Unknown elements come back in their container at their position, unknown attributes on their element")
    func unknownContent() throws {
        let xml = Reader.document(
            meta: "<Generator>G</Generator><FuturePlugin Version=\"2\"><Setting a=\"1\">on<Deep/>tail</Setting></FuturePlugin>"
                + "<DatabaseName/><DatabaseDescription/><DefaultUserName/>"
                + "<CustomIcons Kind=\"i\"><Odd/></CustomIcons><Color>#000000</Color><Late/>",
            group: Reader.entry("<Future>x</Future><String Kind=\"k\"><Key>Title</Key><Value Lang=\"fr\">T</Value></String>"
                + "<History Note=\"n\"><Odd/>" + Reader.entry("") + "<After/></History><Times Z=\"1\"><Odd/></Times>"
                + "<IconID Unit=\"u\">3</IconID>")
                + "<CustomData><First/><Item Kind=\"x\"><Key>k</Key><Value>v</Value><Mid/></Item><Last/></CustomData>",
            root: "<DeletedObjects><Before/><DeletedObject><UUID>\(Reader.zero)</UUID></DeletedObject></DeletedObjects>"
                + "<RootExtra/>",
            file: "<AfterRoot/>")
            .replacingOccurrences(of: "<KeePassFile>", with: "<KeePassFile Flag=\"1\">")
            .replacingOccurrences(of: "<Root>", with: "<Root R=\"r\">")
        let original = Self.database(try Reader.read(xml))
        let written = try Self.write(original)
        let again = try Self.reread(written)
        #expect(ModelDump.text(again) == ModelDump.text(original))
        // Positions are kept because the writer writes the same known children in the same order here.
        func places(_ unknown: UnknownXML) -> [String] { unknown.elements.map { "\($0.container):\($0.position):\($0.fragment.name)" } }
        #expect(places(again.meta.unknown) == [":1:FuturePlugin", "CustomIcons:0:Odd", ":7:Late"])
        #expect(places(again.root.entries[0].unknown) == [":1:Future", "History:0:Odd", "History:2:After"])
        #expect(places(again.root.unknown) == ["CustomData:0:First", "CustomData:2:Last"])
        #expect(places(again.unknown) == ["Root/DeletedObjects:0:Before", "Root:2:RootExtra", ":2:AfterRoot"])
    }

    // MARK: - Protected values (G10, K5)

    @Test("Protected values masked again with the fresh stream, in document order, across Meta, history and unknown content")
    func protectedOrder() throws {
        let masker = try Reader.Masker()
        // In document order: the order the reader's stream unmasks them, and the order the writer masks them again.
        let values = ["meta-unknown", "group-notes", "entry-password", "", "unknown-in-entry", "history-password", "last"]
        let masked = try values.map(masker.mask)
        let xml = Reader.document(
            meta: "<Plugin><Secret Protected=\"True\">\(masked[0])</Secret></Plugin>",
            group: "<Notes Protected=\"True\">\(masked[1])</Notes>" + Reader.entry("""
                <String><Key>Password</Key><Value Protected="True">\(masked[2])</Value></String>\
                <String><Key>Empty</Key><Value Protected="True"/></String>\
                <Extra Protected="True">\(masked[4])</Extra>\
                <History>\(Reader.entry("<String><Key>Password</Key><Value Protected=\"True\">\(masked[5])</Value></String>"))\
                </History>
                """) + Reader.entry("<String><Key>Password</Key><Value Protected=\"True\">\(masked[6])</Value></String>",
                                    uuid: Reader.zero))
        let written = try Self.roundTrip(xml, masked: true)
        let text = Self.string(written)
        for value in values where !value.isEmpty {
            #expect(!text.contains(value), "plaintext \(value) in the output")
            #expect(!text.contains(Data(value.utf8).base64EncodedString()), "unmasked \(value) in the output")
        }
        // The writer's fresh stream masks the first value in document order (Meta comes before Root), then the next.
        let writer = try Self.writeStream()
        let first = try writer.unprotect(Data(values[0].utf8).base64EncodedString()).bytes
        let second = try writer.unprotect(Data(values[1].utf8).base64EncodedString()).bytes
        #expect(text.contains("<Secret Protected=\"True\">\(Data(first).base64EncodedString())</Secret>"))
        #expect(text.contains("<Notes Protected=\"True\">\(Data(second).base64EncodedString())</Notes>"))
    }

    @Test("ProtectInMemory (plain XML) is written as Protected=\"True\" with the stream")
    func protectInMemory() throws {
        let xml = Reader.document(group: Reader.entry("<String><Key>Password</Key><Value ProtectInMemory=\"True\">pw</Value></String>"))
        let original = Self.database(try Reader.read(xml))
        let written = try Self.write(original)
        let text = Self.string(written)
        #expect(text.contains("<Value Protected=\"True\">") && !text.contains("ProtectInMemory") && !text.contains(">pw<"))
        #expect(try Self.reread(written).root.entries.first?.field("Password")?.value.text == "pw")
    }
}

extension DatabaseXMLWriterTests {
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\r", with: "&#xD;").replacingOccurrences(of: "\n", with: "&#xA;")
            .replacingOccurrences(of: "\t", with: "&#x9;")
    }
}

/// The writer on every fixture (pykeepass, KeePassXC 2.7.6 and 2.7.10, KeePass 2.62): the model of a real file
/// written and read back the same.
@Suite("Database XML writer on fixtures", .timeLimit(.minutes(5)))
struct DatabaseXMLWriterFixtureTests {
    typealias Writer = DatabaseXMLWriterTests

    @Test("Every fixture's model is written and read back to the same model, twice to the same bytes",
          arguments: DatabaseFixtureTests.fixtures)
    func fixtureRoundTrip(fixture: DatabaseFixtureTests.Fixture) throws {
        var original = try Database(payload: fixture.payload(), options: .tests())
        let written = try Writer.write(original)
        let again = try Writer.reread(written)
        original.meta.headerHash = nil // KDBX 3.1 only, never written
        #expect(ModelDump.text(again) == ModelDump.text(original))
        #expect(try Writer.write(again) == written)
    }

    @Test("KeePassXC 2.7.10 and KeePass 2.62 files: model written and read back the same", arguments: ReferenceFixtureTests.files)
    func referenceRoundTrip(file: ReferenceFixtureTests.File) throws {
        guard let original = try ReferenceFixtureTests.open(file) else { return }
        let written = try Writer.write(original)
        #expect(ModelDump.text(try Writer.reread(written)) == ModelDump.text(original))
    }
}

extension DatabaseXMLWriterTests {
    @Test("G4: unknown attributes of an empty or unreadable known leaf are written back on an empty element")
    func attributesOfEmptyLeaves() throws {
        let xml = Reader.document(
            meta: "<DatabaseName kept=\"1\"/><RecycleBinUUID r=\"2\"/>",
            group: "<Notes foo=\"bar\"></Notes><CustomIconUUID q=\"1\"/>" + Reader.entry("<OverrideURL z=\"3\"/>"))
        let original = DatabaseXMLWriterTests.database(try Reader.read(xml))
        let written = try DatabaseXMLWriterTests.write(original)
        let text = DatabaseXMLWriterTests.string(written)
        let tags = ["<DatabaseName kept=\"1\"", "<RecycleBinUUID r=\"2\"", "<Notes foo=\"bar\"", "<CustomIconUUID q=\"1\"",
                    "<OverrideURL z=\"3\""]
        for tag in tags {
            #expect(text.contains(tag), "\(tag)")
        }
        #expect(ModelDump.text(try DatabaseXMLWriterTests.reread(written)) == ModelDump.text(original))
    }

    @Test("An unknown element whose position is past the end of its container is written last")
    // UUID, Name, Notes, DefaultAutoTypeSequence (always written) and Near come before it: position 5 on reading.
    func unknownPastEnd() throws {
        var database = DatabaseXMLWriterTests.database(try Reader.read(Reader.document(group: "<Name>N</Name>")))
        database.root.unknown.elements = [
            UnknownXMLElement(container: "", position: 99, fragment: XMLFragment(name: "Far", attributes: [], content: [])),
            UnknownXMLElement(container: "", position: 0, fragment: XMLFragment(name: "Near", attributes: [], content: []))
        ]
        let again = try DatabaseXMLWriterTests.reread(DatabaseXMLWriterTests.write(database))
        #expect(again.root.unknown.elements.map { "\($0.position):\($0.fragment.name)" } == ["0:Near", "5:Far"])
    }
}
