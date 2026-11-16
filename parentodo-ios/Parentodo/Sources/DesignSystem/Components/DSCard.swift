import SwiftUI

// Spec §6.5. The card owns its surface, padding and size, and the check badge of a selected
// member card. It holds no selection state and has no action: an interactive card is wrapped
// in a `Button` by the caller, who also owns the accessibility identifier.
//
//   DSCard(.section) { ForEach(todos) { DSListRow(...) } }
//   DSCard(.content) { GuideCardBody(guide) }
//   Button { toggle(member) } label: { DSCard(.memberSelection(isSelected: picked)) { ... } }
//       .buttonStyle(DSFlatButtonStyle()).accessibilityIdentifier("child-select-\(id)")
//   DSCard(.childCount(isSelected: count == 2)) { PhotoBackground() }
//
// Disabled comes from `.disabled(_:)` and dims a member card to `DSOpacity.disabled`.

enum DSCardKind: Equatable, Sendable {
    /// Main section card, 341 wide. Rows 4 apart.
    case section
    /// Content card, 327x140.
    case content
    /// Member selection card, 152x160. Selected: a check badge at the top trailing corner.
    case memberSelection(isSelected: Bool)
    /// Child-count card, 327x169: the content is the photo. Selected: the 2pt D-10 ring.
    case childCount(isSelected: Bool)
    /// Settings 「期間表示」 group, no fill and no padding.
    case group
    /// Filter panel, 291 wide, no padding.
    case filterPanel
}

struct DSCard<Content: View>: View {
    private let kind: DSCardKind
    private let content: Content
    @Environment(\.isEnabled) private var isEnabled

    init(_ kind: DSCardKind, @ViewBuilder content: () -> Content) {
        self.kind = kind
        self.content = content()
    }

    var body: some View {
        switch kind {
        case .section:
            VStack(alignment: .leading, spacing: DSSpacing.space4) { content }
                .padding(.vertical, DSSpacing.space12)
                .padding(.horizontal, DSSpacing.space10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsSurface(.sectionCard)
        case .content:
            content
                .padding(EdgeInsets(
                    top: DSSpacing.space6, leading: DSSpacing.space6,
                    bottom: DSSpacing.space6, trailing: DSSpacing.space12
                ))
                .frame(maxWidth: .infinity, minHeight: DSControlHeight.contentCard, alignment: .leading)
                .dsSurface(.contentCard)
        case let .memberSelection(isSelected):
            content
                .padding(DSSpacing.space12)
                .frame(width: DSComponentWidth.memberCard.width)
                .frame(minHeight: DSComponentWidth.memberCard.height, alignment: .top)
                .dsSurface(.memberCard)
                .overlay(alignment: .topTrailing) {
                    if isSelected { DSCheckBadge(.regular).padding(DSSpacing.space8) }
                }
                .opacity(isEnabled ? 1 : DSOpacity.disabled)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        case let .childCount(isSelected):
            content
                .frame(maxWidth: .infinity, minHeight: DSControlHeight.childCountCard, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.surface, style: .circular))
                .overlay { Rectangle().fill(.clear).dsSurface(.childCount(isSelected: isSelected)) }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        case .group:
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsSurface(.group)
        case .filterPanel:
            content
                .frame(width: DSComponentWidth.filterPanel, alignment: .leading)
                .dsSurface(.filterPanel)
        }
    }
}

#if DEBUG
#Preview("DSCard") {
    ScrollView { DSCatalogSheet(component: .card) }
}
#endif
