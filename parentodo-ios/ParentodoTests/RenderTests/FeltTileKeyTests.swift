import SwiftUI
import Testing
@testable import Parentodo

private let pink = FeltRGBA(red: 0xFF, green: 0xAA, blue: 0xAA, alpha: 0xFF)
private let white = FeltRGBA(red: 0xFF, green: 0xFF, blue: 0xFF, alpha: 0xFF)
private let grey = FeltRGBA(red: 0xF7, green: 0xF7, blue: 0xF7, alpha: 0xFF)

private func key(fill: FeltRGBA? = white, edge: FeltRGBA = white, radii: FeltCornerRadii = .init(uniform: 40),
                 brush: FeltSurface.Brush = .oi, width: Int = 654, height: Int = 104) -> FeltTileKey {
    FeltTileKey(fill: fill, edge: edge, radii: radii, brush: brush, brushPx: 36, scale: 2,
                nodeWidthPx: width, nodeHeightPx: height, shadow: nil)
}

@Suite("Felt surface fill, edge, corners and brush in the key (D-28)")
@MainActor
struct FeltTileKeyTests {
    @Test("fill versus edge, clear versus white, and each brush change the key")
    func colorAndBrushDimensions() {
        let base = key()
        var variants = [
            key(fill: grey, edge: white),
            key(fill: white, edge: grey),
            key(fill: nil, edge: white),
        ]
        variants += FeltSurface.Brush.allCases.dropFirst().map { key(brush: $0) }
        #expect(Set(variants + [base]).count == variants.count + 1)
    }

    @Test("each of the four corners changes the key")
    func eachCornerMatters() {
        let uniform = FeltCornerRadii(uniform: 40)
        let variants = [
            FeltCornerRadii(topLeft: 0, topRight: 40, bottomRight: 40, bottomLeft: 40),
            FeltCornerRadii(topLeft: 40, topRight: 0, bottomRight: 40, bottomLeft: 40),
            FeltCornerRadii(topLeft: 40, topRight: 40, bottomRight: 0, bottomLeft: 40),
            FeltCornerRadii(topLeft: 40, topRight: 40, bottomRight: 40, bottomLeft: 0),
        ].map { key(radii: $0) }
        #expect(Set(variants + [key(radii: uniform)]).count == 5)
    }

    @Test("a filled init equals fill and edge of the same color")
    func colorInitIsFillEqualsEdge() {
        let color = Color(red: 1, green: 0xAA / 255, blue: 0xAA / 255)
        #expect(FeltSurface(color: color, shape: .capsule, brushWidth: 18)
            == FeltSurface(fill: color, edge: color, shape: .capsule, brushWidth: 18))
    }

    @Test("uneven corners resolve leading and trailing by layout direction, so RTL gets its own tile")
    func layoutDirectionResolves() {
        let segment = FeltSurface(
            fill: .white, edge: .gray,
            shape: .uneven(RectangleCornerRadii(topLeading: 20, bottomLeading: 20, bottomTrailing: 0, topTrailing: 0)),
            brushWidth: 18
        )
        var rtl = EnvironmentValues()
        rtl.layoutDirection = .rightToLeft
        let size = CGSize(width: 81.75, height: 52)
        let ltrKey = FeltBackdrop.key(segment, size: size, scale: 2, in: EnvironmentValues())
        let rtlKey = FeltBackdrop.key(segment, size: size, scale: 2, in: rtl)
        #expect(ltrKey != rtlKey)
        #expect(ltrKey.radii == FeltCornerRadii(topLeft: 40, topRight: 0, bottomRight: 0, bottomLeft: 40))
        #expect(rtlKey.radii == FeltCornerRadii(topLeft: 0, topRight: 40, bottomRight: 40, bottomLeft: 0))
    }

    @Test("each corner is clamped to half the short side")
    func cornersClamp() {
        let huge = FeltSurface(color: .white, shape: .uneven(RectangleCornerRadii(
            topLeading: 500, bottomLeading: 3, bottomTrailing: 0, topTrailing: 12)), brushWidth: 18)
        let tileKey = FeltBackdrop.key(huge, size: CGSize(width: 100, height: 40), scale: 2, in: EnvironmentValues())
        #expect(tileKey.radii == FeltCornerRadii(topLeft: 40, topRight: 24, bottomRight: 0, bottomLeft: 6))
    }

    @Test("caps follow the larger corner on each edge")
    func capsFollowEdges() {
        let radii = FeltCornerRadii(topLeft: 40, topRight: 0, bottomRight: 0, bottomLeft: 10)
        let caps = FeltTileKey.caps(radii: radii, shadow: nil)
        #expect(caps == FeltEdges(top: 40, leading: 40, bottom: 10, trailing: 0))
        let geometry = FeltGeometry(key(radii: radii, width: 654, height: 520))
        #expect(geometry.capInsets.leading == geometry.overflow.leading + 40)
        #expect(geometry.capInsets.trailing == geometry.overflow.trailing)
    }

    @Test("every brush profile is a distinct table row")
    func brushProfilesDiffer() {
        let profiles = FeltSurface.Brush.allCases.map(FeltBrushProfile.profile(for:))
        #expect(profiles.indices.allSatisfy { i in profiles.indices.allSatisfy { j in i == j || profiles[i] != profiles[j] } })
    }
}
