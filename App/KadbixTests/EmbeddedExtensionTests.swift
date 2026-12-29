// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// #184, docs/DECISIONS.md app.autofill_beta: the app ships without the AutoFill placeholder until AutoFill is built
/// (M4). LOT-030 removes the line of `App/Config/Kadbix.xcconfig` and turns these two tests round.
@Suite("Embedded extensions")
struct EmbeddedExtensionTests {
    @Test("The app embeds no extension")
    func noExtension() throws {
        // The tests are hosted by the app: the main bundle is `Kadbix.app`, and `PlugIns` holds the test bundle itself.
        let plugIns = try #require(Bundle.main.builtInPlugInsURL)
        let names = try FileManager.default.contentsOfDirectory(atPath: plugIns.path(percentEncoded: false))
        #expect(names.contains("KadbixTests.xctest"), "the folder that would hold an extension was read")
        #expect(!names.contains { $0.hasSuffix(".appex") }, "\(names)")
    }

    /// The tests run on a Debug build and an archive is a Release one: they embed the same only while the setting stands
    /// in the file both share, and no configuration of the project sets its own.
    @Test("One setting leaves the extension out of every configuration, the archive's included")
    func everyConfiguration() throws {
        let app = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let shared = try String(contentsOf: app.appending(path: "Config/Kadbix.xcconfig"), encoding: .utf8)
        let project = try String(contentsOf: app.appending(path: "Kadbix.xcodeproj/project.pbxproj"), encoding: .utf8)
        let lines = shared.split(separator: "\n").filter { $0.contains("EXCLUDED_SOURCE_FILE_NAMES") }
        #expect(lines == ["EXCLUDED_SOURCE_FILE_NAMES = AutoFill.appex"])
        #expect(!project.contains("EXCLUDED_SOURCE_FILE_NAMES"))
    }
}
