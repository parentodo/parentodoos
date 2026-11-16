import SwiftUI

// Spec §6.11. A 92pt `surface.page` bar: 32 above, 24 on each side, a 36pt row with a leading
// control, the title and trailing controls. Icon glyphs are `ink.secondary` (#666666, D-31).
//
//   DSNavigationHeader(title: "ホーム", trailing: .icons([
//       DSIconAction(icon: Image("select"), action: DSAction("選択", accessibilityIdentifier: "home-select") { ... }),
//       DSIconAction(icon: Image("filter"), action: DSAction("フィルター", accessibilityIdentifier: "home-filter") { ... })
//   ]))
//   DSNavigationHeader(title: "3個選択", trailing: .chips([
//       DSAction("全選択", accessibilityIdentifier: "home-select-all") { ... },
//       DSAction("キャンセル", accessibilityIdentifier: "home-select-cancel") { ... }
//   ]))
//   DSNavigationHeader(person: member.name, avatar: AnyView(avatar), leading: .back(DSAction("戻る", ...) { ... }))

struct DSNavigationHeader: View {
    enum Title {
        /// `title.page`, leading.
        case text(String)
        /// A member's avatar and name, centred between the back button and the trailing controls.
        case person(name: String, avatar: AnyView)
    }

    enum Leading {
        /// 32pt white circle with a chevron.
        case back(DSAction)
        /// The same over a photo: it adds `shadow.floatingButton`.
        case backOnPhoto(DSAction)
    }

    enum Trailing {
        /// 36x36 cells, 8 apart.
        case icons([DSIconAction])
        /// Selection mode: header chips (§6.8), 16 apart.
        case chips([DSAction])
    }

    private let title: Title
    private let leading: Leading?
    private let trailing: Trailing?

    init(_ title: Title, leading: Leading? = nil, trailing: Trailing? = nil) {
        self.title = title
        self.leading = leading
        self.trailing = trailing
    }

    init(title: String, leading: Leading? = nil, trailing: Trailing? = nil) {
        self.init(.text(title), leading: leading, trailing: trailing)
    }

    var body: some View {
        HStack(spacing: DSSpacing.space8) {
            leadingView
            titleView
            trailingView.layoutPriority(1)
        }
        .frame(minHeight: DSControlHeight.iconCell)
        .padding(.top, DSSpacing.space32)
        .padding(.bottom, DSSpacing.space24)
        .padding(.horizontal, DSSpacing.space24)
        .frame(maxWidth: .infinity, minHeight: DSControlHeight.header, alignment: .top)
        .dsSurface(.header)
    }

    @ViewBuilder private var titleView: some View {
        switch title {
        case let .text(text):
            Text(text)
                .dsText(.titlePage)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
        case let .person(name, avatar):
            HStack(spacing: DSSpacing.space8) {
                avatar
                Text(name).dsText(.titleCard, ink: .heading).accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var leadingView: some View {
        switch leading {
        case let .back(action): DSBackButton(action: action, onPhoto: false)
        case let .backOnPhoto(action): DSBackButton(action: action, onPhoto: true)
        case nil: EmptyView()
        }
    }

    @ViewBuilder private var trailingView: some View {
        switch trailing {
        case let .icons(icons):
            HStack(spacing: DSSpacing.space8) {
                ForEach(Array(icons.enumerated()), id: \.offset) { _, icon in
                    DSHeaderIconButton(icon: icon)
                }
            }
        case let .chips(actions):
            HStack(spacing: DSSpacing.space16) {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    DSChip(.header(action.title), accessibilityIdentifier: action.accessibilityIdentifier) {
                        action.perform()
                    }
                }
            }
        case nil:
            EmptyView()
        }
    }
}

/// 36x36 cell, no fill, glyph in `ink.secondary` (D-31).
private struct DSHeaderIconButton: View {
    let icon: DSIconAction

    var body: some View {
        Button(action: icon.action.perform) {
            icon.icon
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: DSGlyphSize.headerIcon, height: DSGlyphSize.headerIcon)
                .foregroundStyle(DSInk.secondary.color)
                .frame(width: DSControlHeight.iconCell, height: DSControlHeight.iconCell)
                .contentShape(Rectangle())
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityLabel(icon.action.title)
        .accessibilityIdentifier(icon.action.accessibilityIdentifier)
    }
}

/// 32pt white circle with a leading chevron, in a 36pt tap cell.
private struct DSBackButton: View {
    let action: DSAction
    let onPhoto: Bool

    var body: some View {
        Button(action: action.perform) {
            DSChevronGlyph(direction: .leading)
                .frame(width: DSControlHeight.iconButton, height: DSControlHeight.iconButton)
                .dsSurface(.backCircle(onPhoto: onPhoto))
                .frame(width: DSControlHeight.iconCell, height: DSControlHeight.iconCell)
                .contentShape(Rectangle())
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityLabel(action.title)
        .accessibilityIdentifier(action.accessibilityIdentifier)
    }
}

#if DEBUG
#Preview("DSNavigationHeader") {
    ScrollView { DSCatalogSheet(component: .navigationHeader) }
}
#endif
