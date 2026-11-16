import SwiftUI

// Spec §6.10 and D-32. The bar only: the caller keeps its own pages (a `TabView` with the system
// bar hidden, or a switch) and places the bar with `.safeAreaInset(edge: .bottom, spacing: 0)`.
// Icons only. Each tab is a `Button` that keeps today's label as its accessibility label and
// the caller's identifier, so `app.buttons["tab-home"]` still finds it.
//
//   extension MainTab: DSTabItem {          // in Views/Main, not DesignSystem
//       var icon: Image { ... }
//       var accessibilityLabel: String { title }
//       var accessibilityIdentifier: String { "tab-\(slug)" }
//   }
//   DSTabBar(selection: $appState.selectedTab, tabs: MainTab.allCases)

/// What the bar needs from each tab. The caller's enum conforms once.
protocol DSTabItem: Hashable {
    var icon: Image { get }
    var accessibilityLabel: String { get }
    var accessibilityIdentifier: String { get }
}

struct DSTabBar<Tab: DSTabItem>: View {
    @Binding private var selection: Tab
    private let tabs: [Tab]

    init(selection: Binding<Tab>, tabs: [Tab]) {
        _selection = selection
        self.tabs = tabs
    }

    var body: some View {
        // Figma spreads the cells evenly between the side paddings (centers 46.5 / 140 / 234 /
        // 328.5 on the 375 frame), so the gap is what is left, not §6.10's 42.
        HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                if index > 0 { Spacer(minLength: 0) }
                cell(tab)
            }
        }
        .padding(.top, DSSpacing.space12)
        .padding(.horizontal, DSSpacing.space28)
        .frame(maxWidth: .infinity, minHeight: DSControlHeight.tabBar, alignment: .top)
        .dsSurface(.tabBar)
    }

    private func cell(_ tab: Tab) -> some View {
        let isSelected = tab == selection
        return Button { selection = tab } label: {
            tab.icon
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: DSGlyphSize.tab.width, height: DSGlyphSize.tab.height)
                .foregroundStyle(DSColor.fillPrimary)
                .frame(width: DSControlHeight.iconCell, height: DSControlHeight.iconCell)
                .opacity(isSelected ? 1 : DSOpacity.tabInactive)
                .contentShape(Rectangle())
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityLabel(tab.accessibilityLabel)
        .accessibilityIdentifier(tab.accessibilityIdentifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#if DEBUG
#Preview("DSTabBar") {
    ScrollView { DSCatalogSheet(component: .tabBar) }
}
#endif
