// SPDX-License-Identifier: MPL-2.0
import Foundation
#if os(Linux)
/// glibc `malloc_trim(3)`: returns free heap memory to the system (not exported by the Glibc module).
@_silgen_name("malloc_trim") private func mallocTrim(_ pad: Int) -> Int32
#endif
import Testing
@testable import KDBXKit

/// Open after the KDF and parse a synthetic 5 000-entry KDBX 4 database (docs/PERFORMANCE.md: ≤ 300 ms; peak memory
/// ≤ 3× the XML). Opt-in: `KDBXKIT_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter Benchmark`.
@Suite("Benchmark: database parse", .serialized, .enabled(if: ProcessInfo.processInfo.environment["KDBXKIT_BENCHMARK"] != nil))
struct DatabaseParseBenchmark {
    /// A KeePass-like document: 50 groups of 100 entries, each with Times, five strings (Password protected), an
    /// AutoType block, and one history item for every fifth entry; protected values masked in document order.
    static func syntheticXML(entries: Int, stream: InnerRandomStream) throws -> [UInt8] {
        let time = "<Times><CreationTime>YNmh4g4AAAA=</CreationTime><LastModificationTime>YNmh4g4AAAA=</LastModificationTime>"
            + "<LastAccessTime>YNmh4g4AAAA=</LastAccessTime><ExpiryTime>YNmh4g4AAAA=</ExpiryTime><Expires>False</Expires>"
            + "<UsageCount>0</UsageCount><LocationChanged>YNmh4g4AAAA=</LocationChanged></Times>"
        func uuid(_ value: Int) -> String {
            Data((0..<16).map { UInt8(truncatingIfNeeded: value >> (($0 % 8) * 8)) }).base64EncodedString()
        }
        func entry(_ index: Int, revision: Int) throws -> String {
            let password = try stream.unprotect(Data("password-\(index)-\(revision)".utf8).base64EncodedString()).bytes
            return "<Entry><UUID>\(uuid(index + 1_000_000))</UUID><IconID>0</IconID><ForegroundColor/><BackgroundColor/>"
                + "<OverrideURL/><Tags/>\(time)"
                + "<String><Key>Notes</Key><Value>Notes of entry \(index), with some text to read.</Value></String>"
                + "<String><Key>Password</Key><Value Protected=\"True\">\(Data(password).base64EncodedString())</Value></String>"
                + "<String><Key>Title</Key><Value>Entry \(index)</Value></String>"
                + "<String><Key>URL</Key><Value>https://site-\(index).example.invalid/login</Value></String>"
                + "<String><Key>UserName</Key><Value>user\(index)@example.invalid</Value></String>"
                + "<AutoType><Enabled>True</Enabled><DataTransferObfuscation>0</DataTransferObfuscation><DefaultSequence/>"
                + "</AutoType>"
        }
        var xml = "<?xml version=\"1.0\" encoding=\"utf-8\" standalone=\"yes\"?><KeePassFile><Meta><Generator>Synthetic</Generator>"
            + "<DatabaseName>Benchmark</DatabaseName></Meta><Root><Group><UUID>\(uuid(0))</UUID><Name>Root</Name>\(time)"
        let groups = 50
        for group in 0..<groups {
            xml += "<Group><UUID>\(uuid(group + 1))</UUID><Name>Group \(group)</Name>\(time)"
            for index in (group * entries / groups)..<((group + 1) * entries / groups) {
                xml += try entry(index, revision: 1)
                if index.isMultiple(of: 5) { xml += "<History>" + (try entry(index, revision: 0)) + "</Entry></History>" }
                xml += "</Entry>"
            }
            xml += "</Group>"
        }
        return Array((xml + "</Group><DeletedObjects/></Root></KeePassFile>").utf8)
    }

    /// Inner header (kdbx.html): stream ID 3 (ChaCha20), the 64-byte key, end.
    static func innerHeader(key: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [1, 4, 0, 0, 0, 3, 0, 0, 0, 2, UInt8(key.count), 0, 0, 0] + key
        bytes += [0, 0, 0, 0, 0]
        return bytes
    }

    /// Linux: resident set size and its peak, in bytes (/proc/self/status VmRSS, VmHWM); nil elsewhere.
    static func memory() -> (rss: Int, peak: Int)? {
        guard let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8) else { return nil }
        func value(_ key: String) -> Int? {
            status.split(separator: "\n").first { $0.hasPrefix(key) }
                .flatMap { Int($0.split(separator: " ").dropFirst().first { !$0.isEmpty }.map(String.init) ?? "") }
                .map { $0 * 1024 }
        }
        guard let rss = value("VmRSS:"), let peak = value("VmHWM:") else { return nil }
        return (rss, peak)
    }

    /// Linux: resets the peak RSS to the current RSS (proc(5), /proc/pid/clear_refs value 5).
    /// Free heap pages are returned to the system first (glibc `malloc_trim`), so that the parse cannot hide in pages an
    /// earlier step freed.
    static func resetPeak() -> Bool {
        #if canImport(Glibc)
        _ = mallocTrim(0)
        #endif
        return (try? "5".write(toFile: "/proc/self/clear_refs", atomically: false, encoding: .utf8)) != nil
    }

    /// Peak memory of one parse, first thing in the process after the input is built (Linux only).
    static func measureMemory(header: OuterHeader, bytes: [UInt8], xmlCount: Int) throws {
        let payload = DecryptedPayload(header: header, headerHash: [], bytes: bytes)
        guard resetPeak(), let before = memory() else {
            print("BENCHMARK database memory: not measurable on this platform (Linux /proc only)")
            return
        }
        let database = try Database(payload: payload, options: .tests())
        let after = try #require(memory())
        _ = resetPeak()
        let model = try #require(memory()).rss - before.rss
        let peak = after.peak - before.rss
        let ratio = String(format: "%.2f", Double(peak) / Double(xmlCount))
        print("BENCHMARK database parse peak memory: \(peak) bytes above the start = \(ratio)× the XML; the model alone "
            + "(free pages returned): \(model) bytes; entries \(DatabaseFixtureTests.entries(database.root).count)")
        #expect(peak < 3 * xmlCount)
    }

    @Test("Pre-scan of 100 MB: a comment, a CDATA section, an unterminated declaration, text; and the 4M `<a/>` flood")
    func preScan() throws {
        let filler = [UInt8](repeating: UInt8(ascii: "x"), count: 100_000_000)
        let minimal = Array(DatabaseXMLReaderTests.document().utf8)
        let inputs: [(String, [UInt8])] = [
            ("comment", Array("<!--".utf8) + filler + Array("-->".utf8) + minimal),
            ("CDATA", Array("<KeePassFile><![CDATA[".utf8) + filler + Array("]]></KeePassFile>".utf8)),
            ("unterminated declaration", Array("<?xml version=\"".utf8) + filler),
            ("text", Array("<KeePassFile>".utf8) + filler + Array("</KeePassFile>".utf8))
        ]
        for (name, bytes) in inputs {
            var problem: XMLPreScan.Problem?
            let elapsed = ContinuousClock().measure {
                problem = bytes.withUnsafeBufferPointer { XMLPreScan.check($0, shouldCancel: { false }) }
            }
            print("BENCHMARK pre-scan 100 MB \(name): \(KDBXPayloadBenchmark.milliseconds(elapsed)) → \(String(describing: problem))")
        }
        let flood = Array(DatabaseXMLReaderTests.document(meta: String(repeating: "<a/>", count: 4_000_000)).utf8)
        let configuration = DatabaseXMLReader.Configuration(stream: nil, options: .tests())
        let elapsed = ContinuousClock().measure { _ = try? DatabaseXMLReader.read(flood[...], configuration: configuration) }
        print("BENCHMARK 4 000 000 unknown <a/> (16 MB): refused in \(KDBXPayloadBenchmark.milliseconds(elapsed))")
    }

    @Test("5 000 entries: open after the KDF + parse ≤ 300 ms; peak memory of the parse ≤ 3× the XML")
    func fiveThousandEntries() throws {
        let key = DatabaseXMLReaderTests.streamKey
        let xml = try Self.syntheticXML(entries: 5_000, stream: DatabaseXMLReaderTests.stream())
        let data = try KDBXFileTests.rebuilt(plaintext: GZip.compress(Self.innerHeader(key: key) + xml))
        let fixture = KDBXFileTests.argon2dAES
        let header = try OuterHeader(bytes: data)
        let keys = try KDBXFile.deriveKeys(header: header, key: fixture.key(), options: .tests())
        try Self.measureMemory(
            header: header, bytes: KDBXFile.decryptPayload(from: data, header: header, keys: keys, options: .tests()), xmlCount: xml.count)
        var best = Duration.seconds(1_000), bestParse = Duration.seconds(1_000)
        var entries = 0
        for _ in 0..<10 {
            let started = ContinuousClock.now
            let bytes = try KDBXFile.decryptPayload(from: data, header: header, keys: keys, options: .tests())
            let payload = DecryptedPayload(header: header, headerHash: [], bytes: bytes)
            let parseStarted = ContinuousClock.now
            let database = try Database(payload: payload, options: .tests())
            let finished = ContinuousClock.now
            best = min(best, finished - started)
            bestParse = min(bestParse, finished - parseStarted)
            entries = DatabaseFixtureTests.entries(database.root).count
        }
        #expect(entries == 5_000)
        print("BENCHMARK database 5000 entries: XML \(xml.count) bytes, file \(data.count) bytes; open after KDF + parse "
            + "\(KDBXPayloadBenchmark.milliseconds(best)), parse alone \(KDBXPayloadBenchmark.milliseconds(bestParse)) (best of 10)")
        #expect(best < .milliseconds(300))

    }
}
