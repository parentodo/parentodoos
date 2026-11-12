import SwiftUI

struct TodoExpansionPanelView: View {
    let memo: String?
    let deleteTitle: String
    let canDelete: Bool
    let archiveTitle: String
    let canArchive: Bool
    let canEdit: Bool
    let onDelete: () -> Void
    let onArchive: () -> Void
    let onEdit: () -> Void
    let onComplete: () -> Void
    let intervalStatus: IntervalStatus
    @State private var showCheckAnimation = false

    var body: some View {
        VStack(spacing: 12) {
            photoPlaceholder
            memoView
            if canEdit { editButton }
            intervalStatusView
            actions
        }
        .padding(.horizontal, DSSpacing.cardInset)
        .padding(.vertical, DSSpacing.componentPaddingYSm)
        .background(Color.onboardingSurface)
    }

    private var photoPlaceholder: some View {
        RoundedRectangle(cornerRadius: 15)
            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6]))
            .foregroundColor(Color.onboardingBorder)
            .frame(height: 198)
            .overlay {
                Image(systemName: "photo")
                    .parentodoFont(28)
                    .foregroundColor(Color.onboardingSecondaryText.opacity(0.6))
            }
    }

    @ViewBuilder
    private var memoView: some View {
        if let memo, !memo.isEmpty {
            Text(memo)
                .font(.zenMaru(14, relativeTo: .body))
                .foregroundColor(Color.onboardingBodyText)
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
            .parentodoFont(13, weight: .medium)
            .foregroundColor(.red)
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
            .parentodoFont(13, weight: .medium)
            .foregroundColor(.secondary)
            .accessibilityLabel(
                AppStrings.common(
                    "todo.interval.unknown.accessibility",
                    defaultValue: "Minimum interval cannot be determined"
                )
            )
        }
    }

    private var editButton: some View {
        Button(action: onEdit) {
            Label(
                AppStrings.home("home.lifecycle.edit", defaultValue: "Edit"),
                systemImage: "pencil"
            )
            .font(.zenMaru(16, relativeTo: .headline))
            .foregroundColor(Color.onboardingBodyText)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 48)
            .background(Color.onboardingFillMuted)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.panel))
        }
        .accessibilityLabel(AppStrings.home("home.lifecycle.edit", defaultValue: "Edit"))
        .accessibilityIdentifier("todo-edit-button")
    }

    private var actions: some View {
        HStack(spacing: DSSpacing.gapMd) {
            archiveButton
            deleteButton
            completeButton
        }
    }

    private var deleteButton: some View {
        Button(action: onDelete) {
            Text(deleteTitle)
                .font(.zenMaru(16, relativeTo: .headline))
                .foregroundColor(
                    canDelete ? Color.onboardingError : Color.onboardingError.opacity(0.4)
                )
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .background(Color.onboardingFillMuted)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.panel))
        }
        .disabled(!canDelete)
        .accessibilityLabel(AppStrings.home("home.lifecycle.delete", defaultValue: "Delete"))
        .accessibilityIdentifier("todo-delete-button")
    }

    private var archiveButton: some View {
        Button(action: onArchive) {
            Text(archiveTitle)
                .font(.zenMaru(16, relativeTo: .headline))
                .foregroundColor(
                    canArchive ? Color.onboardingBodyText : Color.onboardingBodyText.opacity(0.4)
                )
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .background(Color.onboardingFillMuted)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.panel))
        }
        .disabled(!canArchive)
        .accessibilityLabel(archiveTitle)
        .accessibilityIdentifier("todo-archive-button")
    }

    private var completeButton: some View {
        Button {
            withAnimation(.spring()) { showCheckAnimation = true }
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                onComplete()
            }
        } label: {
            HStack(spacing: 4) {
                if showCheckAnimation {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(Color.onboardingPrimaryActionForeground)
                        .transition(.scale)
                }
                Text(AppStrings.home("home.lifecycle.complete", defaultValue: "Complete"))
                    .font(.zenMaru(16, relativeTo: .headline))
            }
            .foregroundColor(Color.onboardingPrimaryActionForeground)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 48)
            .background(Color.onboardingPrimaryActionBackground)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.panel))
        }
        .accessibilityLabel(AppStrings.home("home.lifecycle.complete", defaultValue: "Complete"))
        .accessibilityIdentifier("todo-complete-button")
    }
}
