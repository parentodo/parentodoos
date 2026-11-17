import SwiftUI

/// Where the system draws a vertical tab bar (iPhone Duo, closed), page margins are measured from
/// the bar, not from the safe-area edge.
///
/// On that side the safe-area inset is the whole status column (84pt on the closed Duo: clock,
/// camera and bar share it), but the bar capsule starts `gap` beyond the safe-area edge. Measured
/// on the iOS 27.3 Duo simulator: inset 84, capsule at 72.5 from the display edge. No public API
/// reports the capsule edge: `UITabBar.frame` starts at 69pt and `contentLayoutGuide` equals the
/// safe area.
enum VerticalBarSafeArea {
    static let gap: CGFloat = 11.5
}

extension View {
    /// Narrows the safe area on the vertical tab bar's side so content reaches the bar.
    /// Apply once per page, inside any `NavigationStack`: a stack restores the window insets.
    func verticalBarSafeArea() -> some View {
        modifier(VerticalBarEdgeReader())
    }
}

/// `toolbarVerticalEdge` exists only in the iOS 27.1 SDK; Xcode 26 build Macs compile without it.
private struct VerticalBarEdgeReader: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            content.modifier(VerticalBarEdgeEnvironment())
        } else {
            content
        }
        #else
        content
        #endif
    }
}

#if compiler(>=6.4)
@available(iOS 27.1, *)
private struct VerticalBarEdgeEnvironment: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var edge

    func body(content: Content) -> some View {
        content.modifier(VerticalBarInset(barEdge: edge))
    }
}
#endif

/// `barEdge` nil (a bottom bar, or the open inner display in portrait) leaves the layout as is.
struct VerticalBarInset: ViewModifier {
    let barEdge: HorizontalEdge?
    /// The inherited safe area, read outside the override. Nil until the first layout, so the
    /// first frame keeps the system inset instead of drawing under the bar.
    @State private var inherited: EdgeInsets?

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.leading, inset(.leading))
            .safeAreaPadding(.trailing, inset(.trailing))
            .ignoresSafeArea(.container, edges: overriddenEdges)
            .onGeometryChange(for: EdgeInsets.self, of: { $0.safeAreaInsets }, action: { inherited = $0 })
    }

    private var overriddenEdges: Edge.Set {
        guard inherited != nil else { return [] }
        switch barEdge {
        case .leading: return .leading
        case .trailing: return .trailing
        case nil: return []
        }
    }

    private func inset(_ edge: HorizontalEdge) -> CGFloat {
        guard let inherited, barEdge == edge else { return 0 }
        let side = edge == .leading ? inherited.leading : inherited.trailing
        return max(side - VerticalBarSafeArea.gap, 0)
    }
}
