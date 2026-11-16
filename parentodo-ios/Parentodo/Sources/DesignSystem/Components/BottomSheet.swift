import SwiftUI

// Spec §6.12. Presentation stays SwiftUI's `.sheet`: the caller owns `isPresented` or `item` and
// the detents. `DSBottomSheet` is the sheet's root view. It sets the chrome (top radius 36, the
// page or cream ground, no drag handle) and pins an optional `DSActionBar`.
//
//   .sheet(item: $editing) { todo in
//       DSBottomSheet(actions: [
//           DSRoleAction(.secondary, DSAction("戻る", accessibilityIdentifier: "dual-back") { ... }),
//           DSRoleAction(.primary, DSAction("保存", accessibilityIdentifier: "dual-next") { ... })
//       ]) { NewEditForm(todo: todo) }
//   }
//   .sheet(isPresented: $showLogin) { DSBottomSheet(background: .cream) { LoginSheetBody() } }   // D-23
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
    /// Top corners of every sheet.
    static var topRadius: CGFloat { DSRadius.surface }

    private let background: DSSheetBackground
    private let actions: [DSRoleAction]
    private let content: Content

    init(background: DSSheetBackground = .page, actions: [DSRoleAction] = [], @ViewBuilder content: () -> Content) {
        self.background = background
        self.actions = actions
        self.content = content()
    }

    var body: some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !actions.isEmpty { DSActionBar(actions) }
            }
            .presentationCornerRadius(Self.topRadius)
            .presentationBackground(background.color)
            .presentationDragIndicator(.hidden)
    }
}

/// 108 tall `surface.page` bar: 20 above, 36 below, 24 on the sides, buttons 20 apart and equal
/// in width. `raised` adds `shadow.tabBar` (the main screen's selection mode).
struct DSActionBar: View {
    private let actions: [DSRoleAction]
    private let raised: Bool

    init(_ actions: [DSRoleAction], raised: Bool = false) {
        self.actions = actions
        self.raised = raised
    }

    var body: some View {
        HStack(spacing: DSSpacing.space20) {
            ForEach(Array(actions.enumerated()), id: \.offset) { _, entry in
                DSButton(
                    entry.action.title, variant: entry.role.variant, width: .fill,
                    accessibilityIdentifier: entry.action.accessibilityIdentifier
                ) { entry.action.perform() }
            }
        }
        .padding(.top, DSSpacing.space20)
        .padding(.horizontal, DSSpacing.space24)
        .padding(.bottom, DSSpacing.space36)
        .frame(maxWidth: .infinity, minHeight: DSControlHeight.actionBar, alignment: .top)
        .dsSurface(.actionBar(raised: raised))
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
