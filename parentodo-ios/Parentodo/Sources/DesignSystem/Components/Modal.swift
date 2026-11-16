import SwiftUI

// Spec §6.13. The dialog is a value, and showing it is `.dsModal(_:)` with an optional: nil
// hides it. The caller's state decides, and each action's `perform` clears that state.
//
// The layout is derived, never passed: exactly two actions and no destructive one sit side by
// side in a 290 card (109x52 each). Anything else stacks in a 300 card (252x52 each). A list
// body (rows of §6.6, 252 wide) forces the stacked layout.

enum DSModalLayout: Sendable {
    case horizontal, vertical

    static func derive(actions: [DSRoleAction], hasList: Bool) -> Self {
        !hasList && actions.count == 2 && !actions.contains { $0.role == .destructive } ? .horizontal : .vertical
    }

    var width: CGFloat {
        self == .horizontal ? DSComponentWidth.dialogHorizontal : DSComponentWidth.dialogVertical
    }
}

struct DSModal<List: View>: View {
    let layout: DSModalLayout
    private let title: String
    private let message: String?
    private let actions: [DSRoleAction]
    private let list: List

    init(title: String, message: String? = nil, actions: [DSRoleAction], @ViewBuilder list: () -> List) {
        self.layout = DSModalLayout.derive(actions: actions, hasList: true)
        self.title = title
        self.message = message
        self.actions = actions
        self.list = list()
    }

    var body: some View {
        VStack(spacing: layout == .horizontal ? DSSpacing.space32 : DSSpacing.space20) {
            VStack(spacing: DSSpacing.space12) {
                Text(title).dsText(.titleSection, ink: .body).accessibilityAddTraits(.isHeader)
                if let message { Text(message).dsText(.body) }
            }
            .multilineTextAlignment(.center)
            list
            buttons
        }
        .padding(.horizontal, DSSpacing.space24)
        .padding(.vertical, layout == .horizontal ? DSSpacing.space24 : DSSpacing.space36)
        .frame(width: layout.width)
        .dsSurface(.dialog)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var buttons: some View {
        let stack = ForEach(Array(actions.enumerated()), id: \.offset) { _, entry in
            entry.button
        }
        return Group {
            if layout == .horizontal {
                // A label that would wrap in its 109 half (「もう一度試す」, or any label at a large
                // text size) stacks the buttons instead.
                ViewThatFits(in: .horizontal) {
                    DSEqualWidthRow(spacing: DSSpacing.space24) { stack }
                    VStack(spacing: DSSpacing.space20) { stack }
                }
            } else {
                VStack(spacing: DSSpacing.space20) { stack }
            }
        }
    }
}

extension DSModal where List == EmptyView {
    init(title: String, message: String? = nil, actions: [DSRoleAction]) {
        self.layout = DSModalLayout.derive(actions: actions, hasList: false)
        self.title = title
        self.message = message
        self.actions = actions
        self.list = EmptyView()
    }
}

extension View {
    /// Covers this view with the scrim and centres `modal`. Apply it at the root the dialog
    /// must cover (above the tab bar when it must cover the tab bar).
    func dsModal<List: View>(_ modal: DSModal<List>?) -> some View {
        overlay {
            if let modal {
                ZStack {
                    Rectangle().fill(.clear).dsSurface(.scrim).ignoresSafeArea()
                    modal
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut, value: modal != nil)
    }
}

#if DEBUG
#Preview("DSModal") {
    ScrollView { DSCatalogSheet(component: .modal) }
}
#endif

/// Buttons side by side at equal widths. Its ideal width gives every button the widest label's
/// one-line width, so `ViewThatFits` rejects it whenever a label would wrap in its share.
private struct DSEqualWidthRow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let gaps = gapWidth(subviews)
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let width = proposal.width ?? widest * CGFloat(subviews.count) + gaps
        let cell = cellWidth(width, subviews)
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cell = cellWidth(bounds.width, subviews)
        for (index, subview) in subviews.enumerated() {
            let originX = bounds.minX + CGFloat(index) * (cell + spacing)
            subview.place(
                at: CGPoint(x: originX, y: bounds.minY),
                proposal: ProposedViewSize(width: cell, height: bounds.height)
            )
        }
    }

    private func gapWidth(_ subviews: Subviews) -> CGFloat {
        spacing * CGFloat(max(subviews.count - 1, 0))
    }

    private func cellWidth(_ width: CGFloat, _ subviews: Subviews) -> CGFloat {
        (width - gapWidth(subviews)) / CGFloat(max(subviews.count, 1))
    }
}
