import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// The surface recipes against the spec §6 tables (radius, fill, felt width, shadow), and the
// plain painter against the pixels it draws.

@Suite("DS surfaces")
@MainActor
struct DSSurfaceTests {
    private struct Row {
        let name: String
        let surface: DSSurface
        let shape: DSSurface.Shape
        let fill: Int?
        var felt: CGFloat?
        var outline: (color: Int, width: CGFloat)?
        var shadow: DSShadowRole?
    }

    private static let white = 0xFFFFFF

    /// Spec §6.3, §6.5, §6.7, §6.10 to §6.13 and §5.3.
    private static let rows: [Row] = [
        Row(name: "page", surface: .page, shape: .rounded(0), fill: white),
        Row(name: "sectionCard", surface: .sectionCard, shape: .rounded(16), fill: white, felt: 19, shadow: .card),
        Row(
            name: "contentCard", surface: .contentCard, shape: .rounded(28), fill: white, felt: 21,
            shadow: .contentCard
        ),
        Row(name: "memberCard", surface: .memberCard, shape: .rounded(28), fill: white, outline: (0xF7F7F7, 4)),
        Row(name: "group", surface: .group, shape: .rounded(24), fill: nil),
        Row(name: "header", surface: .header, shape: .rounded(0), fill: white, felt: 16),
        Row(name: "tabBar", surface: .tabBar, shape: .rounded(0), fill: white, felt: 26, shadow: .tabBar),
        Row(name: "dialog", surface: .dialog, shape: .rounded(36), fill: white, felt: 34, shadow: .dialog),
        Row(name: "tag", surface: .tag, shape: .rounded(8), fill: 0xFFF0EE, felt: 3),
        Row(name: "avatar", surface: .avatar(ring: 4), shape: .capsule, fill: 0xFFDEDB, outline: (white, 4)),
        Row(name: "avatar.row", surface: .avatar(ring: 1), shape: .capsule, fill: 0xFFDEDB, outline: (white, 1)),
        Row(name: "actionBar", surface: .actionBar(raised: false), shape: .rounded(0), fill: white, felt: 18),
        Row(
            name: "actionBar.raised", surface: .actionBar(raised: true), shape: .rounded(0), fill: white, felt: 18,
            shadow: .tabBar
        ),
        Row(name: "backCircle", surface: .backCircle(onPhoto: false), shape: .capsule, fill: white, felt: 12),
        Row(
            name: "backCircle.onPhoto", surface: .backCircle(onPhoto: true), shape: .capsule, fill: white, felt: 12,
            shadow: .floatingButton
        ),
        Row(name: "addCircle", surface: .addCircle(soft: false), shape: .capsule, fill: 0xFFAAAA, felt: 12),
        Row(name: "addCircle.soft", surface: .addCircle(soft: true), shape: .capsule, fill: 0xFFC8C8, felt: 12),
        Row(
            name: "toggle.on", surface: .toggleTrack(isOn: true, isEnabled: true), shape: .capsule, fill: 0xFFAAAA,
            felt: 12
        ),
        Row(
            name: "toggle.off", surface: .toggleTrack(isOn: false, isEnabled: true), shape: .capsule, fill: 0xDCDCDC,
            felt: 12
        ),
        Row(
            name: "toggle.disabled", surface: .toggleTrack(isOn: true, isEnabled: false), shape: .capsule,
            fill: 0xFFE6E7, felt: 12
        ),
        Row(
            name: "check.on", surface: .checkCircle(isOn: true, isEnabled: true), shape: .capsule, fill: 0xFFAAAA,
            outline: (white, 4)
        ),
        Row(
            name: "check.disabled", surface: .checkCircle(isOn: false, isEnabled: false), shape: .capsule,
            fill: 0xFFE6E7, outline: (white, 4)
        )
    ]

    @Test("recipes match the spec §6 surface tables")
    func recipes() {
        for row in Self.rows {
            #expect(row.surface.shape == row.shape, "\(row.name) shape")
            #expect(row.surface.fill.map { DSRGB($0) } == row.fill.map { DSRGB(hex: $0) }, "\(row.name) fill")
            #expect(row.surface.shadow == row.shadow, "\(row.name) shadow")
            switch row.surface.edge {
            case let .felt(width, _):
                #expect(width == row.felt, "\(row.name) felt width")
            case let .feltOutline(color, width, _, _), let .feltRing(color, width, _):
                #expect(DSRGB(color) == row.outline.map { DSRGB(hex: $0.color) }, "\(row.name) outline color")
                #expect(width == row.outline?.width, "\(row.name) outline width")
            case .line, nil:
                #expect(row.felt == nil && row.outline == nil, "\(row.name) has no felt edge")
            }
        }
    }

    @Test("an off check is a 2pt #DFDADA ring with no fill")
    func checkOff() {
        let surface = DSSurface.checkCircle(isOn: false, isEnabled: true)
        #expect(surface.fill == nil)
        guard case let .line(color, width) = surface.edge else {
            Issue.record("off check has no line edge")
            return
        }
        #expect(DSRGB(color) == DSRGB(hex: 0xDFDADA))
        #expect(width == 2)
    }

    @Test("a capsule with no fill draws only its line")
    func transparentCapsule() {
        let line = DSSurface.Edge.line(color: DSColor.fillPrimary, width: 2)
        #expect(DSSurface.capsule(fill: nil, feltWidth: 18, line: line).edge == line)
        #expect(DSSurface.capsule(fill: DSColor.fillMuted, feltWidth: 18, line: line).edge == .felt(width: 18))
    }

    private func paint(_ surface: DSSurface, felt: DSFelt = .off,
                       size: CGSize = CGSize(width: 80, height: 40)) throws -> DSPixels {
        let node = Color.clear.frame(width: size.width, height: size.height)
        let rendered = DSCapture.render(node.dsSurface(surface), felt: felt)
        #expect(rendered.layoutSize == size, "painting keeps the layout size")
        return try #require(rendered.pixels)
    }

    @Test("the plain painter fills the shape and strokes outlines inside it")
    func paints() throws {
        let tag = try paint(.tag)
        #expect(tag.color(at: CGPoint(x: 40, y: 20)).isClose(to: DSRGB(hex: 0xFFF0EE)))
        #expect(tag.color(at: CGPoint(x: 0.5, y: 0.5)).isClose(to: DSRGB(hex: 0xFFFFFF)), "corner is rounded off")

        let avatar = try paint(.avatar(ring: 4))
        #expect(avatar.color(at: CGPoint(x: 40, y: 20)).isClose(to: DSRGB(hex: 0xFFDEDB)))
        #expect(avatar.color(at: CGPoint(x: 40, y: 2)).isClose(to: DSRGB(hex: 0xFFFFFF)), "ring is inside the node")

        let check = try paint(.checkCircle(isOn: false, isEnabled: true))
        #expect(check.color(at: CGPoint(x: 40, y: 1)).isClose(to: DSRGB(hex: 0xDFDADA)))
        #expect(check.color(at: CGPoint(x: 40, y: 20)).isClose(to: DSRGB(hex: 0xFFFFFF)), "no fill")
    }

    @Test("a plain shadowed surface draws its shadow outside the node")
    func shadow() throws {
        let card = try paint(.sectionCard)
        #expect(card.color(at: CGPoint(x: 40, y: 20)).isClose(to: DSRGB(hex: 0xFFFFFF)))
        #expect(card.hasInk(on: DSRGB(hex: 0xFFFFFF)), "shadow.card shows on the page around a white card")
        let below = card.color(at: CGPoint(x: 40, y: 46))
        #expect(below.red < 0xFF && below.red > 0xD0, "shadow below the card is a light grey, got \(below)")
    }

    // MARK: felt (D-28)

    @Test("a felt recipe maps to one FeltSurface with its brush and the Figma shadow as written")
    func feltMapping() {
        #expect(DSSurface.sectionCard.felt == FeltSurface(
            color: DSColor.surfacePage, shape: .rounded(16), brushWidth: 19,
            shadow: FeltShadow(color: DSShadow.card.color, x: 0, y: 4, blur: 20, spread: 0)
        ))
        #expect(DSSurface.capsule(fill: DSColor.fillMuted, feltWidth: 18).felt
            == FeltSurface(color: DSColor.fillMuted, shape: .capsule, brushWidth: 18))
        #expect(DSSurface.field(.idle).felt
            == FeltSurface(fill: nil, edge: DSColor.strokeControl, shape: .rounded(20), brushWidth: 4))
        #expect(DSSurface.avatar(ring: 4).felt == FeltSurface(
            fill: DSColor.fillAvatarPlaceholder, edge: DSColor.strokePhoto, shape: .capsule, brushWidth: 4,
            brush: .witchHouse
        ))
        #expect(DSSurface.segmentCell(index: 0, count: 3, isSelected: false).felt == FeltSurface(
            fill: DSColor.surfacePage, edge: DSColor.strokeControl,
            shape: .uneven(RectangleCornerRadii(topLeading: 20, bottomLeading: 20, bottomTrailing: 0, topTrailing: 0)),
            brushWidth: 4
        ))
    }

    @Test("spec §2 brushes: Witch house for white photo rings, Shoegaze for the tag, Oi! otherwise")
    func brushes() {
        #expect(DSSurface.avatar(ring: 4).felt?.brush == .witchHouse)
        #expect(DSSurface.checkCircle(isOn: true, isEnabled: true).felt?.brush == .witchHouse)
        #expect(DSSurface.tag.felt?.brush == .shoegaze)
        for row in Self.rows where !["avatar", "avatar.row", "check.on", "check.disabled", "tag"].contains(row.name) {
            #expect(row.surface.felt.map { $0.brush == .oi } ?? true, "\(row.name) uses Oi!")
        }
    }

    @Test("lines and edge-less surfaces have no felt")
    func unfelted() {
        let line = DSSurface.Edge.line(color: DSColor.fillPrimary, width: 2)
        let plain: [DSSurface] = [
            .page, .divider, .scrim, .group, .field(.focused), .field(.invalid),
            .checkCircle(isOn: false, isEnabled: true), .thumbnail(radius: 8), .childCount(isSelected: true),
            .childCount(isSelected: false), .capsule(fill: nil, feltWidth: 18, line: line),
            .capsule(fill: nil, feltWidth: 18)
        ]
        for surface in plain {
            #expect(surface.felt == nil, "\(surface)")
        }
    }

    @Test("felt draws past the node in the fill color and keeps the layout size")
    func feltPaints() throws {
        let capsule = DSSurface.capsule(fill: DSColor.fillPrimary, feltWidth: 18)
        let pink = DSRGB(hex: 0xFFAAAA)
        let above = CGPoint(x: 40, y: -2)
        #expect(try paint(capsule, felt: .on).color(at: above).isClose(to: pink), "solid felt 2pt above the node")
        #expect(try paint(capsule, felt: .off).color(at: above).isClose(to: DSRGB(hex: 0xFFFFFF)))
        #expect(try paint(capsule, felt: .on).color(at: CGPoint(x: 40, y: 20)).isClose(to: pink))
    }

    @Test("a photo ring stays a solid ring inside the node under felt")
    func ringStaysSolid() throws {
        let avatar = try paint(.avatar(ring: 4), felt: .on)
        #expect(avatar.color(at: CGPoint(x: 40, y: 2)).isClose(to: DSRGB(hex: 0xFFFFFF)), "ring is inside the node")
        #expect(avatar.color(at: CGPoint(x: 40, y: 20)).isClose(to: DSRGB(hex: 0xFFDEDB)))
    }

    @Test("a node shorter than its tile keeps the far edge", arguments: [52.0, 60.0, 87.0, 200.0])
    func shortNodeKeepsBothEdges(height: CGFloat) throws {
        let size = CGSize(width: 327, height: height)
        let row = try paint(.field(.idle), felt: .on, size: size)
        let stroke = DSRGB(hex: 0xF7F7F7)
        #expect(row.color(at: CGPoint(x: 160, y: 0.1)).isClose(to: stroke, tolerance: 2), "top edge")
        #expect(row.color(at: CGPoint(x: 160, y: height - 0.2)).isClose(to: stroke, tolerance: 2), "bottom edge")
        #expect(row.color(at: CGPoint(x: 160, y: height / 2)).isClose(to: DSRGB(hex: 0xFFFFFF), tolerance: 0))
    }

    @Test("a square two-tone edge is not repeated across the node")
    func squareEdgeStaysAtTheEdge() throws {
        let cell = DSSurface.segmentCell(index: 1, count: 3, isSelected: false)
        let pixels = try paint(cell, felt: .on, size: CGSize(width: 240, height: 52))
        for x in stride(from: 6.0, through: 234.0, by: 1.0 / 3) {
            #expect(pixels.color(at: CGPoint(x: x, y: 26)) == DSRGB(hex: 0xFFFFFF), "x=\(x)")
        }
    }
}
