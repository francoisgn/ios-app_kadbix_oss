// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// #198: Settings › About shows "Version <CFBundleShortVersionString> (<CFBundleVersion>)"; a missing key reads "—",
/// never a crash.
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
    }
}
