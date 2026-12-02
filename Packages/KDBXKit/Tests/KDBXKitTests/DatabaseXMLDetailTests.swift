// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Details of the model on synthetic documents: unknown attributes on scalar leaves (KDBX-NOTES G4) and entry fields
/// that never print their value (AGENTS.md §3.8).
@Suite("Database XML reader: details")
struct DatabaseXMLDetailTests {
    typealias Reader = DatabaseXMLReaderTests

    @Test("Unknown attributes on known scalar leaves are kept with the leaf's name: Name, UUID, Times/*, Meta/*")
    func unknownAttributesOnScalars() throws {
        let xml = Reader.document(
            meta: "<Generator g=\"1\">G</Generator><HistoryMaxItems h=\"2\">5</HistoryMaxItems>",
            group: "<Name n=\"3\">Root</Name><Times><CreationTime c=\"4\">2026-01-01T00:00:00Z</CreationTime></Times>"
                + "<Entry><UUID u=\"5\">\(Reader.uuidA)</UUID></Entry>")
        let document = try Reader.read(xml)
        #expect(document.meta.unknown.attributes == [UnknownXMLAttribute(element: "Generator", name: "g", value: "1"),
                                                     UnknownXMLAttribute(element: "HistoryMaxItems", name: "h", value: "2")])
        #expect(document.meta.generator == "G" && document.meta.historyMaxItems == 5)
        #expect(document.root.unknown.attributes == [UnknownXMLAttribute(element: "Name", name: "n", value: "3")])
        #expect(document.root.times?.unknown.attributes == [UnknownXMLAttribute(element: "CreationTime", name: "c", value: "4")])
        #expect(document.root.entries.first?.unknown.attributes == [UnknownXMLAttribute(element: "UUID", name: "u", value: "5")])
    }

    @Test("Entry fields never print their value: description, debugDescription, dump (AGENTS.md §3.8)")
    func redaction() throws {
        let marker = "hunter2-marker"
        let xml = Reader.document(group: Reader.entry("<String><Key>Password</Key><Value>\(marker)</Value></String>"
            + "<String><Key>P</Key><Value ProtectInMemory=\"True\">\(marker)</Value></String>"))
        let entry = try #require(try Reader.read(xml).root.entries.first)
        for field in entry.fields {
            var dumped = ""
            dump(field, to: &dumped)
            var dumpedValue = ""
            dump(field.value, to: &dumpedValue)
            for text in ["\(field)", String(reflecting: field), "\(field.value)", String(reflecting: field.value), dumped, dumpedValue] {
                #expect(!text.contains(marker), "\(text)")
            }
            #expect("\(field)".contains(field.key))
        }
    }
}
