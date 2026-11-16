import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// The control decisions of spec §6.3, §6.8, §6.9, §6.15, §6.16 (D-08, D-30, D-33, D-34) read
// from the pixels the components draw, with expected values copied from the spec and the
// decision records.

@Suite("DS control decisions")
@MainActor
struct DSControlDecisionTests {
    private static let white = DSRGB(hex: 0xFFFFFF)
    private static let pink = DSRGB(hex: 0xFFAAAA)
    private static let inkTolerance = 10

    private func segments(_ titles: [String]) -> [DSSegment<Int>] {
        titles.enumerated().map {
            DSSegment($0.offset, title: $0.element, accessibilityIdentifier: "decision-segment-\($0.offset)")
        }
    }

    private func segmented(selected: Int, enabled: Bool = true) -> some View {
        DSSegmentedControl(selection: .constant(selected), segments: segments(["週", "月", "年"]))
            .disabled(!enabled)
            .frame(width: DSComponentWidth.pageContent)
    }

    // MARK: D-30, D-08

    @Test("D-30: a selected option chip draws #FFAAAA with a #242424 label")
    func selectedChip() throws {
        let rendered = DSCapture.render(DSChip(.option("男の子", isSelected: true), accessibilityIdentifier: "d30") {})
        let pixels = try #require(rendered.pixels)
        #expect(pixels.color(at: CGPoint(x: 4, y: 26)).isClose(to: Self.pink))
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x242424), tolerance: Self.inkTolerance), "label \(pixels.darkest)")
    }

    @Test("D-08: an unselected option chip is white with a #666666 label")
    func unselectedChip() throws {
        let rendered = DSCapture.render(DSChip(.option("男の子", isSelected: false), accessibilityIdentifier: "d08") {})
        let pixels = try #require(rendered.pixels)
        #expect(pixels.color(at: CGPoint(x: 30, y: 4)).isClose(to: Self.white))
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x666666), tolerance: Self.inkTolerance), "label \(pixels.darkest)")
    }

    @Test("D-30: the selected cell draws #FFAAAA with a #242424 label, the others stay white")
    func selectedSegment() throws {
        let pixels = try #require(DSCapture.render(segmented(selected: 0)).pixels)
        #expect(pixels.color(at: CGPoint(x: 4, y: 26)).isClose(to: Self.pink))
        #expect(pixels.color(at: CGPoint(x: 270, y: 6)).isClose(to: Self.white))
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x242424), tolerance: Self.inkTolerance), "label \(pixels.darkest)")
    }

    @Test("§6.9: without felt a cell outline reads as the 1.5pt #F7F7F7 line, not the 4pt brush")
    func segmentOutlineWidth() throws {
        let pixels = try #require(DSCapture.render(segmented(selected: -1)).pixels)
        #expect(pixels.color(at: CGPoint(x: 160, y: 0.5)).isClose(to: DSRGB(hex: 0xF7F7F7)))
        #expect(pixels.color(at: CGPoint(x: 160, y: 2.5)).isClose(to: Self.white, tolerance: 0))
    }

    @Test("D-08: with no cell selected every label is #666666")
    func unselectedSegments() throws {
        let pixels = try #require(DSCapture.render(segmented(selected: -1)).pixels)
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x666666), tolerance: Self.inkTolerance), "label \(pixels.darkest)")
    }

    // MARK: D-33

    @Test("D-33: a tag draws #616161 text on #FFF0EE")
    func tag() throws {
        let pixels = try #require(DSCapture.render(DSTag("毎週")).pixels)
        #expect(pixels.color(at: CGPoint(x: 3, y: 12)).isClose(to: DSRGB(hex: 0xFFF0EE)))
        #expect(pixels.darkest.isClose(to: DSRGB(hex: 0x616161), tolerance: Self.inkTolerance), "text \(pixels.darkest)")
    }

    // MARK: Disabled

    @Test("a disabled segmented control, chip and field draw at 30%")
    func disabledOpacity() throws {
        let dimmedPink = DSRGB(red: 255, green: 230, blue: 230)
        let control = try #require(DSCapture.render(segmented(selected: 0, enabled: false)).pixels)
        #expect(control.color(at: CGPoint(x: 4, y: 26)).isClose(to: dimmedPink), "segment")

        let chip = DSChip(.option("男の子", isSelected: true), accessibilityIdentifier: "off") {}.disabled(true)
        #expect(try #require(DSCapture.render(chip).pixels).color(at: CGPoint(x: 4, y: 26)).isClose(to: dimmedPink), "chip")

        let field = DSTextField(.placeholder("ハル"), text: .constant(""), accessibilityIdentifier: "off").disabled(true)
        let ink = try #require(DSCapture.render(field.frame(width: DSComponentWidth.pageContent)).pixels).darkest
        #expect(ink.isClose(to: DSRGB(hex: 0xD1D1D1), tolerance: 16), "placeholder at 30% of #666666 is \(ink)")
    }

    // MARK: Toggle

    private func trackColor(isOn: Bool, enabled: Bool = true) throws -> DSRGB {
        let toggle = Toggle("t", isOn: .constant(isOn)).toggleStyle(.dsSwitch).labelsHidden().disabled(!enabled)
        return try #require(DSCapture.render(toggle).pixels).color(at: CGPoint(x: 5, y: 3))
    }

    @Test("§6.15: the track is #FFAAAA on, #DCDCDC off and #FFE6E7 disabled, with no extra dimming")
    func trackFills() throws {
        #expect(try trackColor(isOn: true).isClose(to: Self.pink))
        #expect(try trackColor(isOn: false).isClose(to: DSRGB(hex: 0xDCDCDC)))
        #expect(try trackColor(isOn: true, enabled: false).isClose(to: DSRGB(hex: 0xFFE6E7)))
        #expect(try trackColor(isOn: false, enabled: false).isClose(to: DSRGB(hex: 0xFFE6E7)))
    }

    @Test("§6.15: the knob is white and sits at the trailing end when on, the leading end when off")
    func knobPosition() throws {
        let on = DSCapture.render(Toggle("t", isOn: .constant(true)).toggleStyle(.dsSwitch).labelsHidden())
        let off = DSCapture.render(Toggle("t", isOn: .constant(false)).toggleStyle(.dsSwitch).labelsHidden())
        #expect(try #require(on.pixels).color(at: CGPoint(x: 39, y: 12)).isClose(to: Self.white))
        #expect(try #require(on.pixels).color(at: CGPoint(x: 9, y: 12)).isClose(to: Self.pink))
        #expect(try #require(off.pixels).color(at: CGPoint(x: 9, y: 12)).isClose(to: Self.white))
        #expect(try #require(off.pixels).color(at: CGPoint(x: 39, y: 12)).isClose(to: DSRGB(hex: 0xDCDCDC)))
    }

    @Test("§6.15: a check is a #FFAAAA disc with a white mark on, a #DFDADA ring off")
    func check() throws {
        let on = try #require(DSCapture.render(DSCheckGlyph(isOn: true, isEnabled: true)).pixels)
        #expect(on.color(at: CGPoint(x: 12, y: 6)).isClose(to: Self.pink))
        #expect(on.color(at: CGPoint(x: 13.7, y: 12.2)).isClose(to: Self.white), "the mark is white")
        let off = try #require(DSCapture.render(DSCheckGlyph(isOn: false, isEnabled: true)).pixels)
        #expect(off.color(at: CGPoint(x: 12, y: 1)).isClose(to: DSRGB(hex: 0xDFDADA)))
        #expect(off.color(at: CGPoint(x: 12, y: 12)).isClose(to: Self.white), "no fill, no mark")
        let disabled = try #require(DSCapture.render(DSCheckGlyph(isOn: true, isEnabled: false)).pixels)
        #expect(disabled.color(at: CGPoint(x: 12, y: 6)).isClose(to: DSRGB(hex: 0xFFE6E7)))
        let disabledOff = try #require(DSCapture.render(DSCheckGlyph(isOn: false, isEnabled: false)).pixels)
        #expect(disabledOff.color(at: CGPoint(x: 13.7, y: 12.2)).isClose(to: Self.white), "no check on an off control")
        #expect(disabledOff.color(at: CGPoint(x: 12, y: 12)).isClose(to: Self.white), "no fill")
        #expect(
            disabledOff.color(at: CGPoint(x: 12, y: 1)).isClose(to: DSRGB(red: 245, green: 243, blue: 243), tolerance: 6),
            "ring at 30% of #DFDADA"
        )
    }

    // MARK: D-34

    @Test("D-34: every field specimen shows a label or a placeholder darker than its border")
    func fieldAlwaysShowsText() throws {
        let border = DSRGB(hex: 0xF7F7F7)
        for specimen in DSCatalog.specimens(for: .textField) where specimen.rendering == .live {
            let darkest = try #require(DSCapture.render(specimen.make()).pixels).darkest
            #expect(darkest.luminance < border.luminance - 20_000, "\(specimen.id) shows text, darkest is \(darkest)")
        }
    }

    @Test("D-34: a placeholder is #666666, a label is #616161")
    func fieldInks() throws {
        let placeholder = DSTextField(.placeholder("ハル"), text: .constant(""), accessibilityIdentifier: "d34")
        let ink = try #require(DSCapture.render(placeholder.frame(width: DSComponentWidth.pageContent)).pixels).darkest
        #expect(ink.isClose(to: DSRGB(hex: 0x666666), tolerance: Self.inkTolerance), "placeholder \(ink)")
        let titled = DSTextField(.titled("お名前"), text: .constant(""), accessibilityIdentifier: "d34-titled")
        let label = try #require(DSCapture.render(titled.frame(width: DSComponentWidth.pageContent)).pixels).darkest
        #expect(label.isClose(to: DSRGB(hex: 0x616161), tolerance: Self.inkTolerance), "label \(label)")
    }

    @Test("D-34: both title forms carry a spoken label")
    func titleLabels() {
        #expect(DSTextField.Title.titled("お名前").accessibilityLabel == "お名前")
        #expect(DSTextField.Title.titled("お名前", placeholder: "ハル").prompt == "ハル")
        #expect(DSTextField.Title.placeholder("メモ").accessibilityLabel == "メモ")
        #expect(DSTextField.Title.placeholder("メモ").label == nil)
    }

    private static let invalid = DSTextField.Validation.invalid(message: "お名前を入力してください")

    @Test("L4: a titled field without a placeholder draws no text inside its row")
    func titledWithoutPlaceholderIsEmpty() throws {
        let field = DSTextField(
            .titled("お名前", placeholder: nil), text: .constant(""), accessibilityIdentifier: "l4-titled"
        )
        let rendered = DSCapture.render(field.frame(width: DSComponentWidth.pageContent))
        let pixels = try #require(rendered.pixels)
        let rowTop = rendered.layoutSize.height - DSControlHeight.field
        for x in stride(from: 30.0, through: 297.0, by: 1.5) {
            for y in stride(from: rowTop + 8, through: rowTop + DSControlHeight.field - 8, by: 1.5) {
                let color = pixels.color(at: CGPoint(x: x, y: y))
                #expect(color.isClose(to: Self.white), "row interior at (\(x), \(y)) is \(color)")
                if !color.isClose(to: Self.white) { return }
            }
        }
    }

    @Test("L4: only an invalid field gives VoiceOver an error hint, and it is the caller's text")
    func invalidFieldHint() {
        #expect(DSTextField.Validation.valid.accessibilityHint == nil)
        #expect(Self.invalid.accessibilityHint == "お名前を入力してください")
    }

    @Test("a field's state is disabled before invalid before focused")
    func fieldState() {
        #expect(DSFieldState(isEnabled: false, isFocused: true, validation: Self.invalid) == .disabled)
        #expect(DSFieldState(isEnabled: true, isFocused: true, validation: Self.invalid) == .invalid)
        #expect(DSFieldState(isEnabled: true, isFocused: true, validation: .valid) == .focused)
        #expect(DSFieldState(isEnabled: true, isFocused: false, validation: .valid) == .idle)
    }
}
