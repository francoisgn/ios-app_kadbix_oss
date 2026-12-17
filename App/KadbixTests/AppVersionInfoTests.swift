// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// #198: Settings › About shows "Version <CFBundleShortVersionString> (<CFBundleVersion>)"; a missing key reads "—",
/// never a crash. #200: a development build shows the commit it was built from, "Development build · abc1234".
@Suite("App version (Settings › About)")
struct AppVersionInfoTests {
    @Test("Both keys present: 'Version 1.0 (42)'")
    func bothKeys() {
        let info = AppVersionInfo(
            infoDictionary: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isDevelopmentBuild: false)
        #expect(info.version == "1.0")
        #expect(info.build == "42")
        #expect(info.summary == "Version 1.0 (42)")
    }

    @Test("No version key: the version reads '—'")
    func missingVersion() {
        let info = AppVersionInfo(infoDictionary: ["CFBundleVersion": "42"], isDevelopmentBuild: false)
        #expect(info.summary == "Version — (42)")
    }

    @Test("No build key: the build reads '—'")
    func missingBuild() {
        let info = AppVersionInfo(infoDictionary: ["CFBundleShortVersionString": "1.0"], isDevelopmentBuild: false)
        #expect(info.summary == "Version 1.0 (—)")
    }

    @Test("No key, or no Info.plist at all: both read '—'")
    func bothMissing() {
        #expect(AppVersionInfo(infoDictionary: [:], isDevelopmentBuild: false).summary == "Version — (—)")
        #expect(AppVersionInfo(infoDictionary: nil, isDevelopmentBuild: false).summary == "Version — (—)")
    }

    @Test("An empty, blank or non-text value reads '—'; surrounding spaces are dropped")
    func unusableValues() {
        let info = AppVersionInfo(
            infoDictionary: ["CFBundleShortVersionString": " ", "CFBundleVersion": 42], isDevelopmentBuild: false)
        #expect(info.summary == "Version — (—)")
        let padded = AppVersionInfo(
            infoDictionary: ["CFBundleShortVersionString": " 1.0\n", "CFBundleVersion": ""], isDevelopmentBuild: false)
        #expect(padded.summary == "Version 1.0 (—)")
    }

    @Test("The development-build mark follows what the caller says")
    func developmentBuild() {
        let keys: [String: Any] = ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"]
        #expect(AppVersionInfo(infoDictionary: keys, isDevelopmentBuild: true).isDevelopmentBuild)
        #expect(!AppVersionInfo(infoDictionary: keys, isDevelopmentBuild: false).isDevelopmentBuild)
    }

    @Test("A development build with a commit: 'Development build · abc1234'")
    func developmentLabelWithCommit() {
        let info = AppVersionInfo(infoDictionary: [:], isDevelopmentBuild: true, commit: "abc1234")
        #expect(info.commit == "abc1234")
        // Compared with the catalog's value: the test host may run in French (#199 review).
        #expect(info.developmentLabel == String(localized: "Development build · \("abc1234")"))
        #expect(info.developmentLabel.contains("abc1234"))
        #expect(info.developmentLabel != String(localized: "Development build"))
    }

    @Test("No commit, an empty or a blank one: plain 'Development build'", arguments: [nil, "", " ", "\n", " \t\n"])
    func developmentLabelWithoutCommit(commit: String?) {
        let info = AppVersionInfo(infoDictionary: [:], isDevelopmentBuild: true, commit: commit)
        #expect(info.commit == nil)
        #expect(info.developmentLabel == String(localized: "Development build"))
    }

    @Test("The commit file's trailing newline and surrounding spaces are dropped")
    func commitTrimmed() {
        #expect(AppVersionInfo(infoDictionary: [:], isDevelopmentBuild: true, commit: "abc1234\n").commit == "abc1234")
        #expect(AppVersionInfo(infoDictionary: [:], isDevelopmentBuild: true, commit: "  abc1234 ").commit == "abc1234")
    }

    @Test("A build from a tree with changes keeps its '-dirty' mark")
    func dirtyCommit() {
        let info = AppVersionInfo(infoDictionary: [:], isDevelopmentBuild: true, commit: "abc1234-dirty")
        #expect(info.developmentLabel.contains("abc1234-dirty"))
    }

    @Test("The running app has both keys (MARKETING_VERSION, CURRENT_PROJECT_VERSION) and is marked by its configuration")
    func current() {
        let info = AppVersionInfo.current
        #expect(info.version != AppVersionInfo.missing)
        #expect(info.build != AppVersionInfo.missing)
        #if DEBUG
        #expect(info.isDevelopmentBuild)
        #else
        #expect(!info.isDevelopmentBuild)
        #endif
        // The "Embed build commit" phase writes the file in every configuration (empty in Release): it must be there.
        #expect(Bundle.main.url(forResource: "BuildCommit", withExtension: "txt") != nil)
        // The commit depends on the checkout (none in a source archive, nor when git is missing): it is only read, never
        // required; when there is one, it is a single trimmed line.
        if let commit = info.commit {
            #expect(!commit.isEmpty)
            #expect(!commit.contains("\n"))
        }
    }

    @Test("Only the app's Debug configuration runs build scripts unsandboxed (DECISIONS.md build.script_sandbox, #200)")
    func scriptSandboxScope() throws {
        let app = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let project = try String(
            contentsOf: app.appending(path: "Kadbix.xcodeproj/project.pbxproj"), encoding: .utf8)
        #expect(project.matches(of: #/ENABLE_USER_SCRIPT_SANDBOXING = NO;/#).count == 1)
        #expect(project.matches(of: #/name = "Embed build commit";/#).count == 1)
        // Git runs only in Debug: Release and archives keep the sandbox and never call it.
        #expect(project.contains(#"!= \"Debug\""#))
    }
}
