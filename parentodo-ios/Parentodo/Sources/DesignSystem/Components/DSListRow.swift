import SwiftUI

// Spec §6.6. A row is a 60pt line (a minimum, so it grows with the text size) with a leading
// slot, the title, and a trailing slot, then a 1pt `stroke.divider` across the full width. The
// caller fills the slots: an avatar, a selection check, a time chip, a grey capsule, a toggle,
// a count with a chevron. The row holds no selection state.
//
//   DSListRow("予防接種", style: .todo) {
//       DSAvatar(size: .row) { FeltDollAvatar(style: member.avatarStyle) }
//   } trailing: {
//       DSChip(.time(time: "9:00"), accessibilityIdentifier: "todo-row-time-\(todo.id)")
//   }
//   DSListRow("ママ", style: .setting) { DSButton("編集", variant: .grey, size: .row, ...) { ... } }

enum DSListRowStyle: CaseIterable, Sendable {
    /// Main todo row. Title `body` in `ink.body`.
    case todo
    /// Guide detail todo row. 44 minimum, no divider (the 40pt avatar rail is the leading slot).
    case guideDetail
    /// Settings row. Title `body` in `ink.heading`.
    case setting
    /// Status row. Title `body` in `ink.heading`.
    case status
    /// Filter row. Title `body` in `ink.body`, 24 inset on both sides.
    case filter

    var titleInk: DSInk {
        switch self {
        case .todo, .guideDetail, .filter: .body
        case .setting, .status: .heading
        }
    }

    var minHeight: CGFloat {
        self == .guideDetail ? DSControlHeight.rowCompact : DSControlHeight.row
    }

    var hasDivider: Bool { self != .guideDetail }
    var horizontalInset: CGFloat { self == .filter ? DSSpacing.space24 : .zero }
}

struct DSListRow<Leading: View, Trailing: View>: View {
    private let title: String
    private let style: DSListRowStyle
    private let leading: Leading
    private let trailing: Trailing

    init(
        _ title: String,
        style: DSListRowStyle,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.style = style
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DSSpacing.space8) {
                leading
                Text(title)
                    .dsText(.body, ink: style.titleInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .padding(.horizontal, style.horizontalInset)
            .frame(minHeight: style.minHeight)
            if style.hasDivider {
                Rectangle().fill(.clear)
                    .frame(height: DSLineWidth.divider)
                    .dsSurface(.divider)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension DSListRow where Leading == EmptyView {
    init(_ title: String, style: DSListRowStyle, @ViewBuilder trailing: () -> Trailing) {
        self.init(title, style: style, leading: { EmptyView() }, trailing: trailing)
    }
}

extension DSListRow where Leading == EmptyView, Trailing == EmptyView {
    init(_ title: String, style: DSListRowStyle) {
        self.init(title, style: style, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

#if DEBUG
#Preview("DSListRow") {
    ScrollView { DSCatalogSheet(component: .listRow) }
}
#endif
