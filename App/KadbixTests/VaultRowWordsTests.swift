// SPDX-License-Identifier: MPL-2.0
import Foundation
import Testing
#if os(iOS)
import UIKit
import Vision
#endif
@testable import Kadbix

/// What the My Vaults row says in words, read from its render. A suite of its own for its time limit: a test takes the
/// shorter of its limit and its suite's, and the first text recognition on a cold machine can be slow.
@MainActor
@Suite("My Vaults row in words", .timeLimit(.minutes(5)))
struct VaultRowWordsTests {
    #if os(iOS)
    /// The text a reader sees in an image. The fast level reads characters without the accurate level's neural network,
    /// which took 29 s to load on a cold simulator (review of #275). On the CPU: a CI machine may have nothing else.
    static func text(in image: UIImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        for (stage, devices) in try request.supportedComputeStageDevices {
            let cpu = devices.first { if case .cpu = $0 { true } else { false } }
            if let cpu { request.setComputeDevice(cpu, for: stage) }
        }
        try VNImageRequestHandler(cgImage: try #require(image.cgImage)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    @Test("The unlocked vault's row says so in words, and only it (#253)")
    func unlockedInWords() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let vaults = VaultsModelTests.patient(sandbox.store)
        let id = try vaults.recordOpened(sandbox.file("Personal.kdbx"))
        let word = String(localized: "Unlocked")
        let unlocked = try Self.text(in: await VaultRowColourTests.image(vaults, unlocked: id, dark: false).image)
        #expect(unlocked.contains("Personal"), "positive control: the text is read")
        #expect(unlocked.contains(word), "\(unlocked)")
        let locked = try Self.text(in: await VaultRowColourTests.image(vaults, unlocked: nil, dark: false).image)
        #expect(locked.contains("Personal") && !locked.contains(word), "\(locked)")
    }
    #endif
}
