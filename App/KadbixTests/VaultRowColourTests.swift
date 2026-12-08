// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import Testing
#if os(iOS)
import UIKit
#endif
@testable import Kadbix

/// brand.colors: the yellow tint is never text on a light background. The My Vaults row is a tinted list button
/// (#109); rendered for real, it must hold no yellow pixel (review round 2 of #110 found every text yellow).
@MainActor
@Suite("My Vaults row colours", .timeLimit(.minutes(1)))
struct VaultRowColourTests {
    #if os(iOS)
    /// Counts what a render holds: brand-yellow pixels (hue 40°–55°, the two tints #FFB703 and #FFCB2E and their faded
    /// forms; system orange, 35°–37°, is left out) and "ink" (text-like pixels, the positive control).
    static func count(in image: UIImage, dark: Bool) throws -> (yellow: Int, ink: Int) {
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
            if high - low > 0.25, red == high {
                let hue = 60 * (green - blue) / (high - low)
                if (40...55).contains(hue) { yellow += 1 }
            }
            let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            if dark ? luminance > 0.85 : luminance < 0.15 { ink += 1 }
        }
        return (yellow, ink)
    }

    /// Renders My Vaults in a window of its own (never the app's shared window, which another test could swap), until
    /// the row's text is drawn (polled, no fixed wait), then counts.
    static func render(_ vaults: VaultsModel, dark: Bool) async throws -> (yellow: Int, ink: Int) {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 500)
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = UIHostingController(rootView: MyVaultsView(
            vaults: vaults, open: { _ in }, openNew: {}, locate: { _ in }))
        window.isHidden = false
        defer { window.isHidden = true }
        var counts = (yellow: 0, ink: 0)
        for _ in 0..<100 {
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            counts = try count(in: image, dark: dark)
            // Drawn: text in ink or, for the bug this test guards, in the yellow tint.
            if counts.ink + counts.yellow > 200 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        return counts
    }

    @Test("A vault row renders its texts without the yellow tint", arguments: [
        (dark: false, unreachable: false), (dark: true, unreachable: false), (dark: false, unreachable: true)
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
        #expect(counts.ink + counts.yellow > 200, "positive control: the row was drawn")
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
    }
    #endif
}
