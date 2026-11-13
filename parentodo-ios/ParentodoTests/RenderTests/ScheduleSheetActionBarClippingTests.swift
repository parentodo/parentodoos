import Testing
import SwiftUI
import UIKit
@testable import Parentodo

@Suite("Schedule sheet action bar clipping")
@MainActor
struct ScheduleSheetActionBarClippingTests {
    @Test("a full-width action outline stays inside a medium-height sheet")
    func actionOutlineStaysInsideMediumHeight() {
        let start = Date.now.addingTimeInterval(30 * 86_400).isoDateString
        let end = Date.now.addingTimeInterval(36 * 86_400).isoDateString
        let viewModel = makeVM(windowStart: start, windowEnd: end)
        viewModel.adjustWeeks(2)

        let image = RenderTestHelpers.snapshot(
            ScheduleEditSheet(viewModel: viewModel).background(Color.white),
            size: CGSize(width: 393, height: 420)
        )
        #expect(
            hasFullWidthActionOutline(image),
            "no full-width action outline in the bottom 120pt; the action row is clipped"
        )
    }

    private func hasFullWidthActionOutline(_ image: UIImage) -> Bool {
        guard let cgImage = image.cgImage else { return false }
        let bandPixels = min(cgImage.height, Int(120 * image.scale))
        guard let crop = cgImage.cropping(
            to: CGRect(x: 0, y: cgImage.height - bandPixels, width: cgImage.width, height: bandPixels)
        ) else { return false }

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
        ) else { return false }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))

        for y in 0..<height {
            var run = 0
            var longest = 0
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let red = Int(pixels[offset])
                let green = Int(pixels[offset + 1])
                let blue = Int(pixels[offset + 2])
                let alpha = Int(pixels[offset + 3])
                let luminance = (red + green + blue) / 3
                let neutral = max(red, green, blue) - min(red, green, blue) <= 14
                if alpha > 140, neutral, luminance > 90, luminance < 235 {
                    run += 1
                    longest = max(longest, run)
                } else {
                    run = 0
                }
            }
            if longest >= width * 3 / 5 {
                return true
            }
        }
        return false
    }
}
