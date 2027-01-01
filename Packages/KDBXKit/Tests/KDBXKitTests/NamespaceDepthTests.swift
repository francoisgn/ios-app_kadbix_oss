// SPDX-License-Identifier: MPL-2.0
import Foundation
@testable import KDBXKit
import Testing

/// #390: the namespaces of deep unknown content, without recursion of ours (KDBX-NOTES G42).
@Suite("Namespaces of deep unknown content")
struct NamespaceDepthTests {
    @Test("Unknown content as deep as a file may be, moved, merged and saved: no recursion of ours on a 512 KiB stack")
    func deep() throws {
        // Freeing nested content takes stack frames for each level, whoever holds it: the test makes, checks and frees its values
        // on a deep stack, since its own thread has 512 KiB on macOS. Only the move and the merge run on the small one.
        let (count, text) = try KDBXSaveTests.onStack(bytes: 64 << 20) { try Self.moveAndMerge(depth: 4_000) }
        #expect(count == 1)
        // H has a default namespace, G not: the content that had none says so.
        #expect(text.contains(#"<w xmlns="">"#) && text.components(separatedBy: #"xmlns:p="urn:p""#).count - 1 == 2)
    }

    /// The number of elements merged, and the XML of the merged vault.
    private static func moveAndMerge(depth: Int) throws -> (Int, String) {
        var start = try NamespaceTests.vault(group: #"xmlns:p="urn:p""#, other: #"xmlns="urn:d""#)
        // Built by hand, as the reader would: libxml2 on Apple platforms stops at 256 levels.
        var fragment = XMLFragment(name: "p:x", attributes: [], content: [])
        for _ in 0..<depth { fragment = XMLFragment(name: "w", attributes: [], content: [.element(fragment)]) }
        start.root.groups[0].entries[0].unknown.elements = [UnknownXMLElement(
            container: "", position: 0, fragment: fragment, namespaces: [XMLNamespace(prefix: "p", name: .init("urn:p"))])]
        let box = NamespaceBox(start)
        // The small thread may let go of the box last, after its answer: emptied here, it has nothing deep left to free.
        defer { box.databases = [] }
        let count = try KDBXSaveTests.onSmallStack { () -> Int in
            var moved = box.databases[0]
            try moved.moveEntry(11, to: 2, at: 5)
            let merged = try box.databases[0].mergePlan(with: moved, base: nil).merged(recycleBinName: "", now: MergeFixture.now).database
            box.databases += [moved, merged]
            // Not in a `#require`: it describes the value it is given, with recursion.
            return merged.firstEntry(MergeFixture.id(11))?.unknown.elements.count ?? 0
        }
        let bytes = try KDBXDatabase.onDeepStack(depth: 4_096) { () throws(KDBXSaveError) in
            do {
                return try DatabaseXMLWriter.write(box.databases[2], stream: DatabaseXMLReaderTests.stream())
            } catch {
                throw .backendFailure
            }
        }
        return (count, try #require(String(bytes: bytes, encoding: .utf8)))
    }

    @Test("Content as deep as a file may be is opened, moved, merged, saved and freed on a 512 KiB stack")
    func deepestFile() throws {
        // KeePassFile, Root, Group, Group and Entry are above it, and `p:x` inside.
        let depth = KDBXOpenOptions.tests().maximumXMLDepth - 6
        let content = String(repeating: "<w>", count: depth) + "<p:x>1</p:x>" + String(repeating: "</w>", count: depth)
        let same = try KDBXSaveTests.onSmallStack { () -> Bool in
            let start = try NamespaceTests.vault(group: #"xmlns:p="urn:p""#, other: #"xmlns="urn:d""#, inEntry: content)
            var moved = start
            try moved.moveEntry(11, to: 2, at: 5)
            let merged = try start.mergePlan(with: moved, base: start).merged(recycleBinName: "", now: MergeFixture.now).database
            return try NamespaceTests.saved(merged) == NamespaceTests.saved(start)
        }
        #expect(same)
    }
}

/// Deep values, shared with the small stack so that they are not freed there.
private final class NamespaceBox: @unchecked Sendable {
    var databases: [Database]
    init(_ database: Database) { databases = [database] }
}
