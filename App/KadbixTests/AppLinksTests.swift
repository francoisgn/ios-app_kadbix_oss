// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
@testable import Kadbix

/// docs/DECISIONS.md `app.no_github` and `app.links_domain`: every external link of the app is an HTTPS URL on the
/// owner's website, and none points to GitHub.
@Suite("App links")
struct AppLinksTests {
    @Test("Every link is HTTPS on francois-g.com")
    func ownersSite() {
        for url in AppLinks.all {
            #expect(url.scheme == "https", "\(url)")
            #expect(url.host() == "francois-g.com", "\(url)")
        }
    }

    @Test("No link mentions GitHub")
    func noGitHub() {
        for url in AppLinks.all {
            #expect(!url.absoluteString.lowercased().contains("github"), "\(url)")
        }
    }

    @Test("Links are distinct")
    func distinct() {
        #expect(Set(AppLinks.all).count == AppLinks.all.count)
    }
}
