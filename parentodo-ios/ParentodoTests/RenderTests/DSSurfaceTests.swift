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
        Row(name: "avatar", surface: .avatar, shape: .capsule, fill: 0xFFDEDB, outline: (white, 4)),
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
            case let .felt(width):
                #expect(width == row.felt, "\(row.name) felt width")
            case let .feltOutline(color, width, _):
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

    private func paint(_ surface: DSSurface) throws -> DSPixels {
        let rendered = DSCapture.render(Color.clear.frame(width: 80, height: 40).dsSurface(surface))
        #expect(rendered.layoutSize == CGSize(width: 80, height: 40), "painting keeps the layout size")
        return try #require(rendered.pixels)
    }

    @Test("the painter fills the shape and strokes outlines inside it")
    func paints() throws {
        let tag = try paint(.tag)
        #expect(tag.color(at: CGPoint(x: 40, y: 20)).isClose(to: DSRGB(hex: 0xFFF0EE)))
        #expect(tag.color(at: CGPoint(x: 0.5, y: 0.5)).isClose(to: DSRGB(hex: 0xFFFFFF)), "corner is rounded off")

        let avatar = try paint(.avatar)
        #expect(avatar.color(at: CGPoint(x: 40, y: 20)).isClose(to: DSRGB(hex: 0xFFDEDB)))
        #expect(avatar.color(at: CGPoint(x: 40, y: 2)).isClose(to: DSRGB(hex: 0xFFFFFF)), "ring is inside the node")

        let check = try paint(.checkCircle(isOn: false, isEnabled: true))
        #expect(check.color(at: CGPoint(x: 40, y: 1)).isClose(to: DSRGB(hex: 0xDFDADA)))
        #expect(check.color(at: CGPoint(x: 40, y: 20)).isClose(to: DSRGB(hex: 0xFFFFFF)), "no fill")
    }

    @Test("a shadowed surface draws its shadow outside the node")
    func shadow() throws {
        let card = try paint(.sectionCard)
        #expect(card.color(at: CGPoint(x: 40, y: 20)).isClose(to: DSRGB(hex: 0xFFFFFF)))
        #expect(card.hasInk(on: DSRGB(hex: 0xFFFFFF)), "shadow.card shows on the page around a white card")
        let below = card.color(at: CGPoint(x: 40, y: 46))
        #expect(below.red < 0xFF && below.red > 0xD0, "shadow below the card is a light grey, got \(below)")
    }
}
