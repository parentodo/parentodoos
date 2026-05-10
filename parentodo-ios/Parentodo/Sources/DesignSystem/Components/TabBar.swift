import SwiftUI

// MARK: - DSTabBar
//
// Phase 10b compound component. JSON spec: design-systems/parentodo-v10a/components/tab-bar.json.
//
// Plan §583 MainTabView refactor wraps SwiftUI's `TabView` with this view so
// the indicator (selected) tint and label color come from the design tokens
// instead of being hardcoded. The component is intentionally a thin wrapper —
// SwiftUI already owns layout, accessibility, and orientation behavior.
//
// Variants in tab-bar.json (tabCount: 3 / 4 / 5) all share the same slot
// values, so we don't expose a variant axis here — the caller passes any
// number of tabs via the @ViewBuilder content closure.
//
// Slot mapping:
//   container.bg          → not applied directly; SwiftUI's TabView uses
//                           UITabBarAppearance which would require UIKit
//                           bridging. Skipping in v0.1.0 — system bg is
//                           visually close to surface.elevated.default.
//   indicator.color       → `.tint(DSColor.interactivePrimaryDefaultColor)`
//   icon.color/label.color (unselected) → SwiftUI default; refining requires
//                           UITabBarAppearance.
//
// TODO(v0.2): when a UIKit bridge for UITabBarAppearance lands, wire in
//             container.bg + container.borderColor + content.tertiary
//             unselected color from tab-bar.json explicitly.
//
public struct DSTabBar<Content: View>: View {
    @Binding public var selection: Int
    private let content: Content

    public init(
        selection: Binding<Int>,
        @ViewBuilder content: () -> Content
    ) {
        self._selection = selection
        self.content = content()
    }

    public var body: some View {
        TabView(selection: $selection) {
            content
        }
        .tint(DSColor.interactivePrimaryDefaultColor)
    }
}
