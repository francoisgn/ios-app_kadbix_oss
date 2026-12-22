// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
#if os(iOS)
import UIKit
import Vision
#endif
@testable import Kadbix

/// brand.colors: the yellow tint is never text on a light background. The My Vaults row is a tinted list button
/// (#109); rendered for real, it must hold no yellow pixel (review round 2 of #110 found every text yellow).
@MainActor
@Suite("My Vaults row colours", .timeLimit(.minutes(1)))
struct VaultRowColourTests {
    #if os(iOS)
    /// Counts what a render holds: brand-yellow pixels (hue 40°–55°: #FFB703 is 42.9°, #FFCB2E 45.1°, and their faded
    /// forms down to the tertiary tint; system orange, about 28°, is left out) and "ink" (text-like pixels, the
    /// positive control), with the pixel total.
    static func count(in image: UIImage, dark: Bool) throws -> Counts {
        let cgImage = try #require(image.cgImage)
        let width = cgImage.width, height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        var yellow = 0, ink = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let red = Double(bytes[index]) / 255, green = Double(bytes[index + 1]) / 255, blue = Double(bytes[index + 2]) / 255
            let high = max(red, green, blue), low = min(red, green, blue)
            // A low gate: the tertiary tint over white is only about 0.2 apart (review round 1).
            if high - low > 0.12, red == high {
                let hue = 60 * (green - blue) / (high - low)
                if (40...55).contains(hue) { yellow += 1 }
            }
            let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            if dark ? luminance > 0.85 : luminance < 0.15 { ink += 1 }
        }
        return Counts(yellow: yellow, ink: ink, total: width * height)
    }

    struct Counts {
        var yellow = 0
        var ink = 0
        var total = 1
        /// Drawn: some text in ink, or in the yellow tint this test guards against; never a blank or all-dark frame.
        var drawn: Bool { ink + yellow > 200 && ink < total / 2 }
    }

    /// Renders My Vaults in a window of its own (never the app's shared window, which another test could swap), until
    /// the row's text is drawn (polled, no fixed wait; given up after 10 s so a broken row fails on the control, not
    /// on the suite's time limit), then counts.
    static func render(_ vaults: VaultsModel, unlocked: VaultRecord.ID? = nil, dark: Bool) async throws -> Counts {
        try await image(vaults, unlocked: unlocked, dark: dark).counts
    }

    /// The same, with the image counted.
    static func image(
        _ vaults: VaultsModel, unlocked: VaultRecord.ID?, dark: Bool
    ) async throws -> (counts: Counts, image: UIImage) {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 500)
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = UIHostingController(rootView: MyVaultsView(
            vaults: vaults, unlocked: unlocked, open: { _ in }, openNew: {}, locate: { _ in }, lock: {}, remove: { _ in }))
        window.isHidden = false
        defer { window.isHidden = true }
        var counts = Counts()
        var last = UIImage()
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            var snapshotted = false
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                snapshotted = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            if snapshotted {
                counts = try count(in: image, dark: dark)
                last = image
                if counts.drawn { break }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        return (counts, last)
    }

    /// The text a reader sees in an image (Vision, on the CPU: a CI machine may have nothing else).
    static func text(in image: UIImage) throws -> String {
        let request = VNRecognizeTextRequest()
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
        let unlocked = try Self.text(in: await Self.image(vaults, unlocked: id, dark: false).image)
        #expect(unlocked.contains("Personal"), "positive control: the text is read")
        #expect(unlocked.contains(word), "\(unlocked)")
        let locked = try Self.text(in: await Self.image(vaults, unlocked: nil, dark: false).image)
        #expect(locked.contains("Personal") && !locked.contains(word), "\(locked)")
    }

    @Test("A vault row renders its texts without the yellow tint", arguments: [
        (dark: false, unreachable: false), (dark: true, unreachable: false), (dark: false, unreachable: true),
        (dark: true, unreachable: true)
    ])
    func noYellowText(dark: Bool, unreachable: Bool) async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let vaults = VaultsModelTests.patient(sandbox.store)
        let file = try sandbox.file("Personal.kdbx")
        let id = try vaults.recordOpened(file)
        if unreachable {
            // An unreachable row shows its reason in words and an orange badge (system orange, not the brand yellow).
            try FileManager.default.removeItem(at: file)
            await vaults.check(id)
        }
        let counts = try await Self.render(vaults, dark: dark)
        #expect(counts.drawn, "positive control: the row was drawn")
        #expect(counts.yellow == 0)
    }

    @Test("The unlocked row, its Lock button included, renders without the yellow tint (#253)", arguments: [false, true])
    func noYellowUnlocked(dark: Bool) async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let vaults = VaultsModelTests.patient(sandbox.store)
        let id = try vaults.recordOpened(sandbox.file("Personal.kdbx"))
        let counts = try await Self.render(vaults, unlocked: id, dark: dark)
        #expect(counts.drawn, "positive control: the row was drawn")
        #expect(counts.yellow == 0)
    }

    @Test("The yellow detector sees the brand tints and not system orange (its own control)")
    func detectorControl() throws {
        func swatch(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
            }
        }
        let brandLight = UIColor(red: 1, green: 0xB7 / 255.0, blue: 0x03 / 255.0, alpha: 1)
        let brandDark = UIColor(red: 1, green: 0xCB / 255.0, blue: 0x2E / 255.0, alpha: 1)
        #expect(try Self.count(in: swatch(brandLight), dark: false).yellow > 0)
        #expect(try Self.count(in: swatch(brandDark), dark: true).yellow > 0)
        #expect(try Self.count(in: swatch(.systemOrange), dark: false).yellow == 0)
        // The faintest tint the app could use for text: the brand yellow at a third over white.
        let tertiary = UIColor(red: 1, green: (0xB7 + 2 * 0xFF) / 3 / 255.0, blue: (0x03 + 2 * 0xFF) / 3 / 255.0, alpha: 1)
        #expect(try Self.count(in: swatch(tertiary), dark: false).yellow > 0)
        #expect(try Self.count(in: swatch(.systemGroupedBackground), dark: false).yellow == 0, "the list background")
    }
    #endif
}
