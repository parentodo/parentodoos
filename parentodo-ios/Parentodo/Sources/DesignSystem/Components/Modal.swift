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
                // text size) stacks the buttons instead. One Layout measures and places each
                // button once, so the accessibility tree holds no hidden copy.
                DSModalButtonLayout(rowSpacing: DSSpacing.space24, stackSpacing: DSSpacing.space20) { stack }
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

/// Buttons side by side at equal widths while every label fits its share on one line, else
/// stacked. The row needs the widest label's one-line width per button; when the offered width
/// is smaller, the same subviews stack instead.
struct DSModalButtonLayout: Layout {
    let rowSpacing: CGFloat
    let stackSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rowWidth = idealRowWidth(subviews)
        guard fitsInRow(proposal.width, subviews) else {
            let width = proposal.width ?? rowWidth
            let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
            return CGSize(width: width, height: heights.reduce(0, +) + stackGaps(subviews))
        }
        let width = proposal.width ?? rowWidth
        let cell = cellWidth(width, subviews)
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard fitsInRow(bounds.width, subviews) else {
            var originY = bounds.minY
            for subview in subviews {
                let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subview.place(
                    at: CGPoint(x: bounds.midX, y: originY),
                    anchor: .top,
                    proposal: ProposedViewSize(width: bounds.width, height: size.height)
                )
                originY += size.height + stackSpacing
            }
            return
        }
        let cell = cellWidth(bounds.width, subviews)
        for (index, subview) in subviews.enumerated() {
            let originX = bounds.minX + CGFloat(index) * (cell + rowSpacing)
            subview.place(
                at: CGPoint(x: originX, y: bounds.minY),
                proposal: ProposedViewSize(width: cell, height: bounds.height)
            )
        }
    }

    private func fitsInRow(_ width: CGFloat?, _ subviews: Subviews) -> Bool {
        guard let width else { return true }
        return idealRowWidth(subviews) <= width
    }

    private func idealRowWidth(_ subviews: Subviews) -> CGFloat {
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return widest * CGFloat(subviews.count) + rowGaps(subviews)
    }

    private func rowGaps(_ subviews: Subviews) -> CGFloat {
        rowSpacing * CGFloat(max(subviews.count - 1, 0))
    }

    private func stackGaps(_ subviews: Subviews) -> CGFloat {
        stackSpacing * CGFloat(max(subviews.count - 1, 0))
    }

    private func cellWidth(_ width: CGFloat, _ subviews: Subviews) -> CGFloat {
        (width - rowGaps(subviews)) / CGFloat(max(subviews.count, 1))
    }
}
