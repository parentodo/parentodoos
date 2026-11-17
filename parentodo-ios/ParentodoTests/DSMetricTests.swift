import SwiftUI
import Testing
@testable import Parentodo

// Pins every size the components name outside tokens.json to its design-system-spec.md value,
// and the button metrics to the §6.1 and §6.2 tables.

@Suite("DS metrics")
struct DSMetricTests {
    @Test("control heights match spec §6")
    func controlHeights() {
        #expect(DSControlHeight.capsuleMedium == 44)
        #expect(DSControlHeight.capsulePanel == 48)
        #expect(DSControlHeight.iconCell == 36)
        #expect(DSControlHeight.addIcon == 18)
        #expect(DSControlHeight.check == 24)
        #expect(DSControlHeight.checkSmall == 15)
        #expect(DSControlHeight.fieldMultiline == 152)
        #expect(DSControlHeight.sectionHeaderCard == 26)
        #expect(DSControlHeight.sectionHeaderSetting == 48)
        #expect(DSControlHeight.rowCompact == 44)
    }

    @Test("glyph sizes and line widths match spec §5.3, §6.1, §6.4, §6.11")
    func glyphsAndLines() {
        #expect(DSGlyphSize.regular == 18)
        #expect(DSGlyphSize.small == 16)
        #expect(DSGlyphSize.disclosure == 20)
        #expect(DSGlyphSize.chevron == CGSize(width: 7, height: 14))
        #expect(DSGlyphSize.addCross == 10.5)
        #expect(DSLineWidth.divider == 1)
        #expect(DSLineWidth.emphasis == 2)
        #expect(DSLineWidth.cross == 3)
        #expect(DSLineWidth.glyph == 4)
    }

    @Test("component widths match spec §6")
    func componentWidths() {
        #expect(DSComponentWidth.pageContent == 327)
        #expect(DSComponentWidth.dialogHorizontal == 290)
        #expect(DSComponentWidth.dialogVertical == 300)
        #expect(DSComponentWidth.toggleTrack == 48)
        #expect(DSComponentWidth.toggleKnob == 18)
        #expect(DSComponentWidth.optionChipMin == 72)
        #expect(DSComponentWidth.memberCard == CGSize(width: 152, height: 160))
        #expect(DSComponentWidth.avatarStack == 31)
        #expect(DSComponentWidth.avatarRow == 32)
        #expect(DSComponentWidth.avatarRail == 40)
        #expect(DSComponentWidth.avatarMedium == 44)
        #expect(DSComponentWidth.avatarLarge == 52)
        #expect(DSComponentWidth.avatarCard == 60)
        #expect(DSComponentWidth.avatarProfile == 227)
        #expect(DSComponentWidth.avatarOverlap == -7)
    }

    @Test("a row avatar shows Figma's 30pt photo inside its 32pt node; other sizes keep the 4pt ring")
    func avatarPictures() {
        #expect(DSAvatarSize.row.diameter == 32)
        #expect(DSAvatarSize.row.pictureDiameter == 30)
        for size in DSAvatarSize.allCases where size != .row {
            #expect(size.pictureDiameter == size.diameter - DSFeltWidth.avatar * 2, "\(size)")
        }
    }

    @Test("opacities, scrim and error stroke match spec §6.1, §6.10, §6.13, §6.16")
    @MainActor func opacitiesAndColors() {
        #expect(DSOpacity.disabled == 0.3)
        #expect(DSOpacity.tabInactive == 0.4)
        #expect(DSOpacity.scrim == 0.32)
        #expect(DSScrim.color == Color.black.opacity(0.32))
        #expect(DSRGB(DSInputPalette.errorStroke) == DSRGB(hex: 0xC5031A))
    }

    /// Spec §6.1 size table and §6.2: height, text padding, icon+text padding, icon, label role, felt.
    private static let buttonRows: [(DSButton.Size, DSButton.Size.Metrics)] = [
        (.large, .init(height: 52, padding: 24, iconTextPadding: 20, glyph: 18, textRole: .body, feltWidth: 18)),
        (.medium, .init(height: 44, padding: 16, iconTextPadding: 16, glyph: 18, textRole: .body, feltWidth: 18)),
        (.panel, .init(height: 48, padding: 20, iconTextPadding: 20, glyph: 18, textRole: .body, feltWidth: 6)),
        (.small, .init(height: 32, padding: 12, iconTextPadding: 12, glyph: 16, textRole: .bodySmall, feltWidth: 19)),
        (.row, .init(height: 40, padding: 16, iconTextPadding: 16, glyph: 18, textRole: .body, feltWidth: 18))
    ]

    @Test("button metrics match spec §6.1 and §6.2")
    func buttonMetrics() {
        #expect(Self.buttonRows.count == DSButton.Size.allCases.count)
        for (size, expected) in Self.buttonRows {
            #expect(size.metrics == expected, "\(size)")
        }
    }
}
