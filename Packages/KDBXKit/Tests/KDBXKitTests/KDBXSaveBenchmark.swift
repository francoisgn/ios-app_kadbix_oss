// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import KDBXKit

/// Save a synthetic 5 000-entry database (docs/PERFORMANCE.md: serialise + encrypt + verify ≤ 500 ms after the KDF).
/// The KDF is AES-KDF with one round, so the time is the save's own. In `DatabaseParseBenchmark`'s serialized suite:
/// run beside it, the save would inflate the parse's peak-memory measurement (process-wide RSS).
extension DatabaseParseBenchmark {
    @Test("5 000 entries: save (inner header, XML, GZip, AES-256 or ChaCha20, HMAC blocks, read-back check) ≤ 500 ms",
          arguments: [KDBXSaveSettings.Cipher.aes256, .chaCha20])
    func saveFiveThousandEntries(cipher: KDBXSaveSettings.Cipher) throws {
        let xml = try DatabaseParseBenchmark.syntheticXML(entries: 5_000, stream: DatabaseXMLReaderTests.stream())
        let document = try DatabaseXMLReader.read(
            xml[...], configuration: .init(stream: DatabaseXMLReaderTests.stream(), options: .tests()))
        var database = Database(formatVersion: .init(major: 4, minor: 0), document: document, binaries: [])
        database.saveSettings = KDBXSaveSettings(cipher: cipher, compression: .gzip, kdfParameters: try KDBXSaveTests.cheapKDF(rounds: 1))
        let key = try KDBXSaveTests.key()
        var best = Duration.seconds(1_000)
        var size = 0
        for _ in 0..<10 {
            var data = Data()
            let elapsed = try ContinuousClock().measure { data = try KDBXDatabase.save(database, key: key, options: .tests()) }
            best = min(best, elapsed)
            size = data.count
        }
        print("BENCHMARK database save 5000 entries (\(cipher)): XML read \(xml.count) bytes, file \(size) bytes; "
            + "save \(KDBXPayloadBenchmark.milliseconds(best)) (best of 10)")
        #expect(best < .milliseconds(500))
    }
}
