import SwiftUI

struct TodoExpansionPanelView: View {
    let memo: String?
    let archiveTitle: String
    let canArchive: Bool
    let canEdit: Bool
    let onArchive: () -> Void
    let onEdit: () -> Void
    let onComplete: () -> Void
    let intervalStatus: IntervalStatus
    @State private var showCheckAnimation = false

    var body: some View {
        VStack(spacing: DSSpacing.space12) {
            memoView
            if canEdit { editButton }
            intervalStatusView
            actions
        }
        .padding(.horizontal, DSSpacing.space10)
        .padding(.vertical, DSSpacing.space8)
    }

    @ViewBuilder
    private var memoView: some View {
        if let memo, !memo.isEmpty {
            Text(memo)
                .dsText(.bodySmall, ink: .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @ViewBuilder
    private var intervalStatusView: some View {
        switch intervalStatus {
        case .satisfied:
            EmptyView()
        case .violated:
            Label(
                AppStrings.common("todo.interval.violated", defaultValue: "Interval conflict"),
                systemImage: "exclamationmark.triangle.fill"
            )
            .dsText(.bodySmall, ink: .accent)
            .accessibilityLabel(
                AppStrings.common(
                    "todo.interval.violated.accessibility",
                    defaultValue: "Minimum interval is not satisfied"
                )
            )
        case .unknown:
            Label(
                AppStrings.common("todo.interval.unknown", defaultValue: "Interval unknown"),
                systemImage: "questionmark.circle"
            )
            .dsText(.bodySmall, ink: .secondary)
            .accessibilityLabel(
                AppStrings.common(
                    "todo.interval.unknown.accessibility",
                    defaultValue: "Minimum interval cannot be determined"
                )
            )
        }
    }

    private var editButton: some View {
        DSButton(
            AppStrings.home("home.lifecycle.edit", defaultValue: "Edit"),
            icon: Image(systemName: "pencil"),
            variant: .grey, size: .panel, width: .fill,
            accessibilityIdentifier: "todo-edit-button",
            action: onEdit
        )
    }

    private var actions: some View {
        HStack(spacing: DSSpacing.space12) {
            DSButton(
                archiveTitle,
                variant: .grey, size: .panel, width: .fill,
                accessibilityIdentifier: "todo-archive-button",
                action: onArchive
            )
            .disabled(!canArchive)
            completeButton
        }
    }

    private var completeButton: some View {
        DSButton(
            AppStrings.home("home.lifecycle.complete", defaultValue: "Complete"),
            icon: showCheckAnimation ? Image(systemName: "checkmark.circle.fill") : nil,
            variant: .pink, size: .panel, width: .fill,
            accessibilityIdentifier: "todo-complete-button"
        ) {
            withAnimation(.spring()) { showCheckAnimation = true }
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                onComplete()
            }
        }
    }
}
