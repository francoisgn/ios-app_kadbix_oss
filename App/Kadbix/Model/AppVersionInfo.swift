// SPDX-License-Identifier: MPL-2.0
import Foundation

/// The running build as Settings › About shows it (#198): the version and the build number read from the app's
/// Info.plist, whether it is a development build and, for one, the commit it was built from (#200). Keys:
/// `CFBundleShortVersionString` and `CFBundleVersion` (Apple, Information Property List:
/// https://developer.apple.com/documentation/bundleresources/information-property-list).
/// A missing, empty or non-text value reads "—", never a crash.
struct AppVersionInfo: Equatable, Sendable {
    /// What a missing value reads.
    static let missing = "—"

    /// `CFBundleShortVersionString`, e.g. "1.0".
    let version: String
    /// `CFBundleVersion`, e.g. "42".
    let build: String
    /// Built with the Debug configuration: a local Xcode build, never a TestFlight or App Store one (both are archives,
    /// built with Release).
    let isDevelopmentBuild: Bool
    /// The short commit a development build was built from, e.g. "abc1234" or "abc1234-dirty"; nil when unknown.
    let commit: String?

    /// `commit`: the text of the build's `BuildCommit.txt`; surrounding spaces and newlines are dropped, an empty or
    /// blank text means no commit.
    init(infoDictionary: [String: Any]?, isDevelopmentBuild: Bool, commit: String? = nil) {
        version = Self.value(infoDictionary?["CFBundleShortVersionString"])
        build = Self.value(infoDictionary?["CFBundleVersion"])
        self.isDevelopmentBuild = isDevelopmentBuild
        let trimmed = commit?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.commit = trimmed?.isEmpty == false ? trimmed : nil
    }

    /// The app that runs. `BuildCommit.txt` is written into the bundle by the app target's "Embed build commit" build
    /// phase: the short commit in Debug, empty in any other configuration or when git is not available.
    static var current: AppVersionInfo {
        let commit = Bundle.main.url(forResource: "BuildCommit", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        return AppVersionInfo(infoDictionary: Bundle.main.infoDictionary, isDevelopmentBuild: builtForDebug, commit: commit)
    }

    /// "Version 1.0 (42)", « Version 1.0 (42) ».
    var summary: String {
        String(localized: "Version \(version) (\(build))")
    }

    /// "Development build · abc1234", « Version de développement · abc1234 »; without a commit, "Development build".
    var developmentLabel: String {
        guard let commit else { return String(localized: "Development build") }
        return String(localized: "Development build · \(commit)")
    }

    private static func value(_ raw: Any?) -> String {
        guard let text = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return missing
        }
        return text
    }

    #if DEBUG
    private static let builtForDebug = true
    #else
    private static let builtForDebug = false
    #endif
}
