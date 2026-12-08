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
    /// Pixels close to the brand yellow (#FFB703 light, #FFCB2E dark): strong red, mid green, little blue.
    static func yellowPixels(in image: UIImage) throws -> Int {
        let cgImage = try #require(image.cgImage)
        let width = cgImage.width, height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        var count = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let (red, green, blue) = (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]))
            if red > 200, (130...215).contains(green), blue < 110 { count += 1 }
        }
        return count
    }

    @Test("A vault row renders its texts without the yellow tint (light)")
    func noYellowText() async throws {
        let sandbox = try VaultsModelTests.Sandbox()
        let vaults = VaultsModelTests.patient(sandbox.store)
        try vaults.recordOpened(sandbox.file("Personal.kdbx"))
        let window = try #require((UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first)
        let previous = window.rootViewController
        defer { window.rootViewController = previous }
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: MyVaultsView(
            vaults: vaults, open: { _ in }, openNew: {}, locate: { _ in }))
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        #expect(try Self.yellowPixels(in: image) == 0)
    }
    #endif
}
