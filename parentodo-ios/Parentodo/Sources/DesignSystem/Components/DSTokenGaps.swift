import SwiftUI

// Spec §6 sizes, opacities and colors that tokens.json does not name yet. Components read
// these names, so this file is the list of what the token lane still has to add.
//
// A value that fits a generated namespace extends it. When the generator later emits the same
// name the build stops with "invalid redeclaration": delete the line here, no call site changes.

extension DSControlHeight {
    /// §6.1 M capsule, 80x44.
    static let capsuleMedium: CGFloat = 44
    /// §6.1 M capsule in the expansion panel, 72x48.
    static let capsulePanel: CGFloat = 48
    /// §6.11 header icon cell and §6.10 tab icon cell, 36x36.
    static let iconCell: CGFloat = 36
    /// §6.4 add icon, 18x18 circle.
    static let addIcon: CGFloat = 18
    /// §6.15 check, 24x24 circle. Also the §6.7 check badge.
    static let check: CGFloat = 24
    /// §6.7 small check badge in the content-card member strip.
    static let checkSmall: CGFloat = 15
    /// §6.16 multi-line input row, 327x152.
    static let fieldMultiline: CGFloat = 152
    /// §6.5 content card, 327x140.
    static let contentCard: CGFloat = 140
    /// §6.5 child-count card, 327x169.
    static let childCountCard: CGFloat = 169
    /// §6.4 main card header row.
    static let sectionHeaderCard: CGFloat = 26
    /// §6.4 settings section header row.
    static let sectionHeaderSetting: CGFloat = 48
    /// §6.6 Guide detail todo row minimum.
    static let rowCompact: CGFloat = 44
}

/// §6.1, §6.4, §6.11 glyph sizes.
enum DSGlyphSize {
    /// Icon in L/M capsules.
    static let regular: CGFloat = 18
    /// Icon in S capsules.
    static let small: CGFloat = 16
    /// §6.4 reschedule disclosure triangle, 20x20.
    static let disclosure: CGFloat = 20
    /// §6.11 back chevron, 7x14.
    static let chevron = CGSize(width: 7, height: 14)
    /// §6.4 add cross arm length.
    static let addCross: CGFloat = 10.5
    /// §6.11 header icon glyph inside its 36pt cell. The spec gives the stroke (4), not the box.
    static let headerIcon: CGFloat = 24
    /// §6.10 tab glyph, the 28x24 ink box of the 25x22 glyph with its 4pt stroke.
    static let tab = CGSize(width: 28, height: 24)
}

/// Straight line widths. These are never felted.
enum DSLineWidth {
    /// §6.6 row divider.
    static let divider: CGFloat = 1
    /// §3 `stroke.control` without felt: the visible width of its 4pt brush (§6.9, §6.16 PNG).
    static let controlOutline: CGFloat = 1.5
    /// §6.1 pink outline, §6.16 focus and error border, §6.15 check-off ring, D-10 selection ring.
    static let emphasis: CGFloat = 2
    /// §6.4 add cross stroke.
    static let cross: CGFloat = 3
    /// §6.10, §6.11 glyph strokes.
    static let glyph: CGFloat = 4
    /// §6.7 square thumbnail border.
    static let thumbnailBorder: CGFloat = 1
    /// §6.7 row avatar ring: Figma's 32pt row node (Status 1:4870) shows a 30pt photo on the
    /// Status, Home and Settings PNGs, so the white ring is 1, not the 4 of larger avatars.
    static let avatarRowRing: CGFloat = 1
}

/// Widths and diameters.
enum DSComponentWidth {
    /// Content width of the 375pt spec frames (375 - 2 x 24): L capsule, input row, content card.
    /// Catalog containers use it; screens lay out with margins, not this width.
    static let pageContent: CGFloat = 327
    /// §6.13 dialog with two side-by-side buttons.
    static let dialogHorizontal: CGFloat = 290
    /// §6.13 dialog with stacked buttons or a list.
    static let dialogVertical: CGFloat = 300
    /// Width of the 375pt spec frames: header, tab bar and action bar nodes.
    static let designFrame: CGFloat = 375
    /// §6.5 main section card.
    static let sectionCard: CGFloat = 341
    /// §6.14 filter panel.
    static let filterPanel: CGFloat = 291
    /// §6.15 toggle track, 48x24.
    static let toggleTrack: CGFloat = 48
    /// §6.15 toggle knob. The inset is `DSSpacing.space4`.
    static let toggleKnob: CGFloat = 18
    /// §6.8 date/option chip minimum, 72x52.
    static let optionChipMin: CGFloat = 72
    /// §6.5 member selection card, 152x160.
    static let memberCard = CGSize(width: 152, height: 160)
    /// §6.7 circular thumbnail diameters.
    static let avatarStack: CGFloat = 31
    static let avatarRow: CGFloat = 32
    static let avatarRail: CGFloat = 40
    static let avatarMedium: CGFloat = 44
    static let avatarLarge: CGFloat = 52
    static let avatarCard: CGFloat = 60
    static let avatarProfile: CGFloat = 227
    /// §6.7 square thumbnails: L 48, M 40, S 28, and the 33 Guide thumbnail of settings and filters.
    static let thumbnailLarge: CGFloat = 48
    static let thumbnailMedium: CGFloat = 40
    static let thumbnailSmall: CGFloat = 28
    static let thumbnailGuide: CGFloat = 33
    /// §6.7 overlap between stacked 31pt avatars.
    static let avatarOverlap: CGFloat = -7
}

/// Smallest comfortable touch target. Not in the spec: the Figma nodes are the visible sizes
/// (D-28), and the hit area grows past them without changing layout.
enum DSHitArea {
    static let minimum: CGFloat = 44
}

/// Figma opacities.
enum DSOpacity {
    /// §6.1, §6.2, §6.5, §6.9, §6.16: every disabled control except the pink capsule (D-25).
    static let disabled: Double = 0.3
    /// §6.10 inactive tab icon.
    static let tabInactive: Double = 0.4
    /// §6.13 dialog backdrop, black at 32% (discrepancy record 17): #ADADAD over white.
    static let scrim: Double = 0.32
}

/// §6.13 dialog backdrop.
enum DSScrim {
    static let color = Color.black.opacity(DSOpacity.scrim)
}

/// §6.16 input row colors with no stroke role.
enum DSInputPalette {
    /// Error border. The spec keeps today's #C5031A, which is `ink.accent`.
    static let errorStroke = DSColor.inkAccent
}
