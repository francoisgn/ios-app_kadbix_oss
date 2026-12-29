// SPDX-License-Identifier: MPL-2.0
import Foundation

/// External links the app shows (about, privacy, support, source code). They point to the owner's website, which
/// redirects where needed: docs/DECISIONS.md `app.links_domain`. One exception, `contribute` (`app.no_github`).
enum AppLinks {
    /// Base of every external link: change the domain or the prefix here, and only here.
    static let base = "https://francois-g.com/kadbix"

    /// The app's home page.
    static var home: URL { link("") }
    /// Privacy policy (App Store requirement): Kadbix collects no data.
    static var privacy: URL { link("/privacy") }
    /// Help and contact.
    static var support: URL { link("/support") }
    /// Where the source code is published (the website redirects to it).
    static var sourceCode: URL { link("/source") }

    /// How to help with a translation: the one link to GitHub (#303). It names the file on the default branch.
    static var contribute: URL {
        guard let url = URL(string: "https://github.com/francoisgn/ios-app_kadbix_oss/blob/HEAD/CONTRIBUTING.md#translations") else {
            preconditionFailure("invalid app link: contribute")
        }
        return url
    }

    /// Every link to the website, for checks and for the about screen.
    static var all: [URL] { [home, privacy, support, sourceCode] }

    private static func link(_ path: String) -> URL {
        guard let url = URL(string: base + path) else {
            preconditionFailure("invalid app link: \(base + path)")
        }
        return url
    }
}
