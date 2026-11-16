import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// The button color decisions, checked against values copied from the spec and the decision
// records (design-system-spec.md §3, §6.1; D-01, D-07, D-25, D-29, D-35), not from the palette.

@Suite("DS palette decisions")
@MainActor
struct DSPaletteDecisionTests {
    /// Spec §6.1 "변형과 상태" with the §3 hex values filled in. nil fill is transparent.
    private struct Row {
        let fill: Int?
        let label: Int
        let pressedFill: Int?
        var line: Int?
        var pressedLine: Int?
    }

    private static func spec(_ variant: DSButton.Variant) -> Row {
        switch variant {
        case .pink: Row(fill: 0xFFAAAA, label: 0x242424, pressedFill: 0xF36969)
        case .pinkLight: Row(fill: 0xF5F1EF, label: 0xC5031A, pressedFill: 0xDCD8D6)
        case .pinkOutline: Row(fill: nil, label: 0xC5031A, pressedFill: nil, line: 0xFFAAAA, pressedLine: 0xF36969)
        case .pinkText: Row(fill: nil, label: 0xC5031A, pressedFill: 0xDCD8D6)
        case .grey: Row(fill: 0xF7F7F7, label: 0x7D6E6A, pressedFill: 0xDCD8D6)
        case .greyHeading: Row(fill: 0xF7F7F7, label: 0x616161, pressedFill: 0xDCD8D6)
        case .greyQuiet: Row(fill: 0xF7F7F7, label: 0x666666, pressedFill: 0xDCD8D6)
        case .greyAccent: Row(fill: 0xF7F7F7, label: 0xC5031A, pressedFill: 0xDCD8D6)
        case .greyText: Row(fill: nil, label: 0x666666, pressedFill: 0xDCD8D6)
        }
    }

    private func hex(_ color: Color?) -> DSRGB? { color.map { DSRGB($0) } }

    private func lineHex(_ edge: DSSurface.Edge?) -> DSRGB? {
        guard case let .line(color, width) = edge else { return nil }
        #expect(width == 2, "spec §6.1: 2pt inside line")
        return DSRGB(color)
    }

    @Test("resting and pressed paints match spec §6.1", arguments: DSButton.Variant.allCases)
    func paintMatchesSpec(_ variant: DSButton.Variant) {
        let row = Self.spec(variant)
        let normal = DSButtonPalette.paint(variant, .normal)
        #expect(hex(normal.fill) == row.fill.map { DSRGB(hex: $0) })
        #expect(DSRGB(normal.label.color) == DSRGB(hex: row.label))
        #expect(lineHex(normal.line) == row.line.map { DSRGB(hex: $0) })
        #expect(normal.opacity == 1)

        let pressed = DSButtonPalette.paint(variant, .pressed)
        #expect(hex(pressed.fill) == row.pressedFill.map { DSRGB(hex: $0) })
        #expect(lineHex(pressed.line) == row.pressedLine.map { DSRGB(hex: $0) })
        #expect(pressed.opacity == 1)
    }

    @Test("D-29, D-35: pressing never changes a label ink", arguments: DSButton.Variant.allCases)
    func pressedKeepsLabel(_ variant: DSButton.Variant) {
        #expect(DSRGB(DSButtonPalette.paint(variant, .pressed).label.color) == DSRGB(hex: Self.spec(variant).label))
    }

    @Test("D-25: disabled pink is #E3E3E3 with a #666666 label at full opacity")
    func disabledPinkPaint() {
        let paint = DSButtonPalette.paint(.pink, .disabled)
        #expect(hex(paint.fill) == DSRGB(hex: 0xE3E3E3))
        #expect(DSRGB(paint.label.color) == DSRGB(hex: 0x666666))
        #expect(paint.opacity == 1)
    }

    @Test(
        "every other variant disables at 30% with its resting colors",
        arguments: DSButton.Variant.allCases.filter { $0 != .pink }
    )
    func disabledOthers(_ variant: DSButton.Variant) {
        let row = Self.spec(variant)
        let paint = DSButtonPalette.paint(variant, .disabled)
        #expect(paint.opacity == 0.3)
        #expect(hex(paint.fill) == row.fill.map { DSRGB(hex: $0) })
        #expect(DSRGB(paint.label.color) == DSRGB(hex: row.label))
    }

    // The D-25 defect was the system dimming a disabled label from #666666 to #AFAEAC. This
    // drives the real button through `.disabled(true)` and reads the pixels it drew.
    @Test("D-25: a button disabled by the environment draws the undimmed disabled paint")
    func disabledPinkPixels() throws {
        let button = DSButton("送信する", accessibilityIdentifier: "d25") {}.disabled(true)
        let rendered = DSCapture.render(button)
        let pixels = try #require(rendered.pixels)
        let fill = pixels.color(at: CGPoint(x: 12, y: rendered.layoutSize.height / 2))
        #expect(fill.isClose(to: DSRGB(hex: 0xE3E3E3)), "fill is \(fill)")
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x666666), tolerance: 8), "label core is \(pixels.darkest)")
    }

    @Test("D-01: an enabled pink button draws #FFAAAA with a #242424 label")
    func enabledPinkPixels() throws {
        let rendered = DSCapture.render(DSButton("送信する", accessibilityIdentifier: "d01") {})
        let pixels = try #require(rendered.pixels)
        let fill = pixels.color(at: CGPoint(x: 12, y: rendered.layoutSize.height / 2))
        #expect(fill.isClose(to: DSRGB(hex: 0xFFAAAA)), "fill is \(fill)")
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x242424), tolerance: 8), "label core is \(pixels.darkest)")
    }

    @Test("disabled wins over pressed")
    func controlState() {
        #expect(DSControlState(isEnabled: true, isPressed: false) == .normal)
        #expect(DSControlState(isEnabled: true, isPressed: true) == .pressed)
        #expect(DSControlState(isEnabled: false, isPressed: false) == .disabled)
        #expect(DSControlState(isEnabled: false, isPressed: true) == .disabled)
    }
}
