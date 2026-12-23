// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// #273: the app carries a privacy manifest. File name, keys, categories and reason codes: Apple, "Privacy manifest
/// files" and "NSPrivacyAccessedAPIType" (Bundle Resources, read 2026-12-22). A new use of a required-reason API
/// changes the manifest and this list together.
@Suite("Privacy manifest")
struct PrivacyManifestTests {
    /// The tests are hosted by the app, so the main bundle is `Kadbix.app`; the manifest sits at its root.
    private func manifest() throws -> [String: Any] {
        let url = Bundle.main.bundleURL.appending(path: "PrivacyInfo.xcprivacy")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try #require(plist as? [String: Any])
    }

    @Test("Only Apple's four top-level keys: an unexpected key makes App Store Connect reject the upload")
    func keys() throws {
        #expect(try Set(manifest().keys) == [
            "NSPrivacyTracking", "NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes", "NSPrivacyAccessedAPITypes"
        ])
    }

    @Test("No tracking, no tracking domain, no collected data (docs/DECISIONS.md product.price)")
    func noTrackingNoCollection() throws {
        let manifest = try manifest()
        // The type too: `as? Bool` also accepts `<integer>0</integer>`, and Apple asks for a Boolean.
        let tracking = try #require(manifest["NSPrivacyTracking"])
        #expect(CFGetTypeID(tracking as CFTypeRef) == CFBooleanGetTypeID())
        #expect(tracking as? Bool == false)
        #expect(try #require(manifest["NSPrivacyTrackingDomains"] as? [Any]).isEmpty)
        #expect(try #require(manifest["NSPrivacyCollectedDataTypes"] as? [Any]).isEmpty)
    }

    @Test("Exactly the required-reason APIs the app uses, each with its reasons")
    func requiredReasonAPIs() throws {
        let entries = try #require(manifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var declared: [String: [String]] = [:]
        for entry in entries {
            #expect(Set(entry.keys) == ["NSPrivacyAccessedAPIType", "NSPrivacyAccessedAPITypeReasons"])
            let category = try #require(entry["NSPrivacyAccessedAPIType"] as? String)
            #expect(declared[category] == nil, "\(category) is declared twice")
            declared[category] = try #require(entry["NSPrivacyAccessedAPITypeReasons"] as? [String]).sorted()
        }
        #expect(declared == [
            // Dates of the vault files the user picked (3B52.1), shown in "My Vaults" (DDA9.1): `VaultProbe`.
            "NSPrivacyAccessedAPICategoryFileTimestamp": ["3B52.1", "DDA9.1"],
            // The app's own settings, in its standard defaults, with no app group: generator, clipboard, reveal.
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"]
        ])
    }
}
