import SwiftUI

// Spec §6.7. The picture is a slot, so DesignSystem never sees a family member or a doll style.
// Each component owns its clip, the `fill.avatarPlaceholder` ground, the white border and the
// badge. The picture sits inside the border, so a size is the outer diameter.
//
//   DSAvatar(size: .row) { FeltDollAvatar(style: member.avatarStyle) }
//   DSAvatar(size: .card, badge: isPicked ? .regular : nil) { photo }
//   DSAvatar(size: .row)                                  // no photo: the placeholder ground
//   DSAvatarStack(members) { member in FeltDollAvatar(style: member.avatarStyle) }
//   DSThumbnail(size: .guide) { guideIcon }
//
// Avatars are hidden from VoiceOver: the row or card title names the member.

enum DSAvatarSize: CaseIterable, Sendable {
    case stack, row, rail, medium, large, card, profile

    var diameter: CGFloat {
        switch self {
        case .stack: DSComponentWidth.avatarStack
        case .row: DSComponentWidth.avatarRow
        case .rail: DSComponentWidth.avatarRail
        case .medium: DSComponentWidth.avatarMedium
        case .large: DSComponentWidth.avatarLarge
        case .card: DSComponentWidth.avatarCard
        case .profile: DSComponentWidth.avatarProfile
        }
    }
}

struct DSAvatar<Picture: View>: View {
    private let size: DSAvatarSize
    private let badge: DSCheckBadge.Size?
    private let picture: Picture

    init(size: DSAvatarSize, badge: DSCheckBadge.Size? = nil, @ViewBuilder picture: () -> Picture) {
        self.size = size
        self.badge = badge
        self.picture = picture()
    }

    private var inner: CGFloat { size.diameter - DSFeltWidth.avatar * 2 }

    var body: some View {
        ZStack { picture }
            .frame(width: inner, height: inner)
            .clipShape(Circle())
            .frame(width: size.diameter, height: size.diameter)
            .dsSurface(.avatar)
            .overlay(alignment: .topTrailing) {
                if let badge { DSCheckBadge(badge) }
            }
            .accessibilityHidden(true)
    }
}

extension DSAvatar where Picture == EmptyView {
    /// No photo: the placeholder ground.
    init(size: DSAvatarSize, badge: DSCheckBadge.Size? = nil) {
        self.init(size: size, badge: badge) { EmptyView() }
    }
}

enum DSThumbnailSize: CaseIterable, Sendable {
    case large, medium, small, guide

    var side: CGFloat {
        switch self {
        case .large: DSComponentWidth.thumbnailLarge
        case .medium: DSComponentWidth.thumbnailMedium
        case .small: DSComponentWidth.thumbnailSmall
        case .guide: DSComponentWidth.thumbnailGuide
        }
    }

    var radius: CGFloat {
        switch self {
        case .large: DSRadius.thumbL
        case .medium, .guide: DSRadius.surfaceSm
        case .small: DSRadius.thumbS
        }
    }
}

/// Square thumbnail: a Guide icon in settings and filters.
struct DSThumbnail<Picture: View>: View {
    private let size: DSThumbnailSize
    private let picture: Picture

    init(size: DSThumbnailSize, @ViewBuilder picture: () -> Picture) {
        self.size = size
        self.picture = picture()
    }

    private var inner: CGFloat { size.side - DSLineWidth.thumbnailBorder * 2 }

    var body: some View {
        ZStack { picture }
            .frame(width: inner, height: inner)
            .clipShape(RoundedRectangle(cornerRadius: size.radius - DSLineWidth.thumbnailBorder, style: .circular))
            .frame(width: size.side, height: size.side)
            .dsSurface(.thumbnail(radius: size.radius))
            .accessibilityHidden(true)
    }
}

/// The check circle on a selected member card or avatar: 24pt, or 15pt in a content card's
/// member strip. It is the selected look of `DSCheckGlyph`.
struct DSCheckBadge: View {
    enum Size: CaseIterable, Sendable {
        case regular, small

        var diameter: CGFloat {
            self == .regular ? DSControlHeight.check : DSControlHeight.checkSmall
        }
    }

    private let size: Size

    init(_ size: Size) {
        self.size = size
    }

    var body: some View {
        DSCheckGlyph(isOn: true, isEnabled: true, diameter: size.diameter)
            .accessibilityHidden(true)
    }
}

/// Member avatars overlapping 7pt, for a content card (§6.7). The caller names the group once.
struct DSAvatarStack<Item: Identifiable, Picture: View>: View {
    private let items: [Item]
    private let accessibilityLabel: String
    private let picture: (Item) -> Picture

    init(_ items: [Item], accessibilityLabel: String, @ViewBuilder picture: @escaping (Item) -> Picture) {
        self.items = items
        self.accessibilityLabel = accessibilityLabel
        self.picture = picture
    }

    var body: some View {
        HStack(spacing: DSComponentWidth.avatarOverlap) {
            ForEach(items) { item in
                DSAvatar(size: .stack) { picture(item) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }
}

#if DEBUG
#Preview("DSAvatar") {
    ScrollView { DSCatalogSheet(component: .avatar) }
}
#endif
