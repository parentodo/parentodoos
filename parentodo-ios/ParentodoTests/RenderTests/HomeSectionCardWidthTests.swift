import SwiftUI
import Testing
import UIKit
@testable import Parentodo

/// A Home section card fills the usable width on every iPhone. Its side margin is the one the
/// 375pt spec frame gives the 341pt card (17pt), so the spec frame is unchanged and a wider phone
/// widens the card instead of leaving blank bands beside the list.
@Suite("Home section card width")
@MainActor
struct HomeSectionCardWidthTests {
    private static let marker = UIColor(red: 1, green: 0, blue: 0, alpha: 1)

    /// iPhone SE, 17/18, 16 Plus and Pro Max widths, and the Duo outer display with its side column.
    struct Case: Sendable {
        let name: String
        let width: CGFloat
        let safeArea: UIEdgeInsets
    }

    nonisolated static let cases: [Case] = [
        Case(name: "375pt", width: 375, safeArea: .zero),
        Case(name: "402pt", width: 402, safeArea: .zero),
        Case(name: "430pt", width: 430, safeArea: .zero),
        Case(name: "440pt", width: 440, safeArea: .zero),
        Case(name: "Duo right column", width: 540, safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84))
    ]

    @Test("the card spans the usable width minus the spec side margin", arguments: cases.indices)
    func cardFillsUsableWidth(index: Int) throws {
        let testCase = Self.cases[index]
        let view = HomeSectionCard {
            Color(Self.marker).frame(maxWidth: .infinity, minHeight: 40)
        }
        .dsFelt(.off)
        let render = LayoutRender.make(
            view,
            size: CGSize(width: testCase.width, height: 200),
            safeArea: testCase.safeArea
        )
        let span = try #require(MarkerSpan.measure(render.image, color: Self.marker))
        let usableLeft = render.safeArea.left
        let usableRight = testCase.width - render.safeArea.right
        let inset = (DSComponentWidth.designFrame - DSComponentWidth.sectionCard) / 2 + DSSpacing.space10
        #expect(
            abs(span.minX - (usableLeft + inset)) <= 1,
            "\(testCase.name): content starts at \(span.minX), expected \(usableLeft + inset)"
        )
        #expect(
            abs(span.maxX - (usableRight - inset)) <= 1,
            "\(testCase.name): content ends at \(span.maxX), expected \(usableRight - inset)"
        )
    }
}

/// The horizontal extent of one colour on the middle row of a rendered image, in points.
enum MarkerSpan {
    static func measure(_ image: UIImage, color: UIColor) -> (minX: CGFloat, maxX: CGFloat)? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let target = (Int(red * 255), Int(green * 255), Int(blue * 255))
        let row = height / 2
        let hits = (0..<width).filter { column in
            let offset = (row * width + column) * 4
            return abs(Int(pixels[offset]) - target.0) <= 6
                && abs(Int(pixels[offset + 1]) - target.1) <= 6
                && abs(Int(pixels[offset + 2]) - target.2) <= 6
        }
        guard let first = hits.first, let last = hits.last else { return nil }
        let scale = image.scale
        return (CGFloat(first) / scale, CGFloat(last + 1) / scale)
    }
}
