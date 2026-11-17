import SwiftUI

// Spec §6.12. Presentation stays SwiftUI's `.sheet`: the caller owns `isPresented` or `item` and
// the detents. `DSBottomSheet` is the sheet's root view. It sets the chrome (top radius 36, the
// page or cream ground, no drag handle) and pins an optional `DSActionBar`.
//
// `DSActionBar` is also used on its own: `.safeAreaInset(edge: .bottom, spacing: 0) { DSActionBar(...) }`.

enum DSSheetBackground: CaseIterable, Sendable {
    /// `surface.page`: the new/edit sheet.
    case page
    /// `fill.cream`: the login sheet (D-23).
    case cream

    var color: Color {
        switch self {
        case .page: DSColor.surfacePage
        case .cream: DSColor.fillCream
        }
    }
}

struct DSBottomSheet<Content: View>: View {
    static var topRadius: CGFloat { DSRadius.surface }

    private let background: DSSheetBackground
    private let actions: [DSRoleAction]
    private let content: Content
    init(background: DSSheetBackground = .page, actions: [DSRoleAction] = [], @ViewBuilder content: () -> Content) {
        self.background = background
        self.actions = actions
        self.content = content()
    }

    // The sheet spans the display, but a side system bar (iPhone Duo) insets only one side, which
    // pushed the content off the sheet's centre. The narrower side is padded up to the wider one,
    // so the content stays clear of the bar and centred on the sheet. The reader fills the size the
    // sheet offers, so the padding never feeds back into what it reads.
    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let side = max(insets.leading, insets.trailing)
            content
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !actions.isEmpty { DSActionBar(actions) }
                }
                .padding(.leading, side - insets.leading)
                .padding(.trailing, side - insets.trailing)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .presentationCornerRadius(Self.topRadius)
        .presentationBackground(background.color)
        .presentationDragIndicator(.hidden)
    }
}

/// 108 tall `surface.page` bar: 20 above, 36 below, 24 on the sides, buttons 20 apart and equal
/// in width. `raised` adds `shadow.tabBar` (the main screen's selection mode).
///
/// The buttons never grow wider than the 327 content column. Figma measures the 36 below the
/// buttons from the bottom of the 812 frame, home indicator included, so pinned with
/// `safeAreaInset` the bar pads `max(36 - inset, 8)` above the bottom safe area: 36 from the
/// screen edge without a home indicator, inset + 8 with one. Its surface paints the strip below.
struct DSActionBar: View {
    private let actions: [DSRoleAction]
    private let raised: Bool
    @State private var bottomSafeArea: CGFloat = 0

    init(_ actions: [DSRoleAction], raised: Bool = false) {
        self.actions = actions
        self.raised = raised
    }

    static func bottomPadding(safeArea: CGFloat) -> CGFloat {
        max(DSSpacing.space36 - safeArea, DSSpacing.space8)
    }

    var body: some View {
        HStack(spacing: DSSpacing.space20) {
            ForEach(Array(actions.enumerated()), id: \.offset) { _, entry in
                entry.button
            }
        }
        .frame(maxWidth: DSComponentWidth.pageContent)
        .padding(.horizontal, DSSpacing.space24)
        .padding(.top, DSSpacing.space20)
        .padding(.bottom, Self.bottomPadding(safeArea: bottomSafeArea))
        .frame(maxWidth: .infinity, alignment: .top)
        .onGeometryChange(
            for: CGFloat.self,
            of: { $0.safeAreaInsets.bottom.rounded() },
            action: { inset in if inset != bottomSafeArea { bottomSafeArea = inset } }
        )
        .dsSurface(.actionBar(raised: raised), bleed: .bottom)
    }
}

#if DEBUG
#Preview("DSBottomSheet") {
    ScrollView { DSCatalogSheet(component: .bottomSheet) }
}

#Preview("DSActionBar") {
    ScrollView { DSCatalogSheet(component: .actionBar) }
}
#endif
