import Testing
import SwiftUI
import UIKit
@testable import Parentodo

@Suite("Schedule sheet action bar clipping")
@MainActor
struct ScheduleSheetActionBarClippingTests {
    @Test("the primary action capsule stays inside a medium-height sheet")
    func primaryActionStaysInsideMediumHeight() {
        let start = Date.now.addingTimeInterval(30 * 86_400).isoDateString
        let end = Date.now.addingTimeInterval(36 * 86_400).isoDateString
        let viewModel = makeVM(windowStart: start, windowEnd: end)
        seedActor(in: viewModel.store)
        viewModel.adjustWeeks(2)

        let image = RenderTestHelpers.snapshot(
            ScheduleEditSheet(viewModel: viewModel).background(Color.white),
            size: CGSize(width: 393, height: 420)
        )
        #expect(
            hasPrimaryCapsuleRow(image),
            "no primary capsule row in the bottom 120pt; the action row is clipped"
        )
    }

    /// `fill.primary` is #FFAAAA.
    private static func isPrimaryFill(_ pixels: [UInt8], at offset: Int) -> Bool {
        pixels[offset] > 235
            && (150...190).contains(pixels[offset + 1])
            && (150...190).contains(pixels[offset + 2])
            && pixels[offset + 3] > 140
    }

    private func hasPrimaryCapsuleRow(_ image: UIImage) -> Bool {
        guard let band = Self.bottomBand(of: image) else { return false }
        return (0..<band.height).contains { row in
            Self.longestPrimaryRun(band.pixels, row: row, width: band.width) >= band.width * 3 / 10
        }
    }

    private static func longestPrimaryRun(_ pixels: [UInt8], row: Int, width: Int) -> Int {
        var run = 0
        var longest = 0
        for column in 0..<width {
            run = isPrimaryFill(pixels, at: (row * width + column) * 4) ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest
    }

    /// The bottom 120pt of the image as RGBA bytes.
    private struct Band {
        let pixels: [UInt8]
        let width: Int
        let height: Int
    }

    private static func bottomBand(of image: UIImage) -> Band? {
        guard let cgImage = image.cgImage else { return nil }
        let bandPixels = min(cgImage.height, Int(120 * image.scale))
        guard let crop = cgImage.cropping(
            to: CGRect(x: 0, y: cgImage.height - bandPixels, width: cgImage.width, height: bandPixels)
        ) else { return nil }
        let width = crop.width
        let height = crop.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Band(pixels: pixels, width: width, height: height)
    }
}
