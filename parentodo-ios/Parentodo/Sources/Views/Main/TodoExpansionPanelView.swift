import SwiftUI

struct TodoExpansionPanelView: View {
    let memo: String?
    let deleteTitle: String
    let canDelete: Bool
    let archiveTitle: String
    let canArchive: Bool
    let onDelete: () -> Void
    let onArchive: () -> Void
    let onComplete: () -> Void
    let intervalStatus: IntervalStatus
    @State private var showCheckAnimation = false

    var body: some View {
        VStack(spacing: 12) {
            photoPlaceholder
            memoView
            intervalStatusView
            actions
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.white)
    }

    private var photoPlaceholder: some View {
        RoundedRectangle(cornerRadius: 8)
            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6]))
            .foregroundColor(.gray.opacity(0.4))
            .frame(height: 120)
            .overlay {
                Image(systemName: "photo")
                    .font(.system(size: 28))
                    .foregroundColor(.gray.opacity(0.3))
            }
    }

    @ViewBuilder
    private var memoView: some View {
        if let memo, !memo.isEmpty {
            Text(memo)
                .font(.system(size: 14))
                .foregroundColor(.secondary)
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
                AppStrings.localized("todo.interval.violated", defaultValue: "Interval conflict"),
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.red)
            .accessibilityLabel(
                AppStrings.localized(
                    "todo.interval.violated.accessibility",
                    defaultValue: "Minimum interval is not satisfied"
                )
            )
        case .unknown:
            Label(
                AppStrings.localized("todo.interval.unknown", defaultValue: "Interval unknown"),
                systemImage: "questionmark.circle"
            )
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.secondary)
            .accessibilityLabel(
                AppStrings.localized(
                    "todo.interval.unknown.accessibility",
                    defaultValue: "Minimum interval cannot be determined"
                )
            )
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            deleteButton
            archiveButton
            completeButton
        }
    }

    private var deleteButton: some View {
        Button(action: onDelete) {
            Text(deleteTitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(canDelete ? .red : .red.opacity(0.4))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.red.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .disabled(!canDelete)
        .accessibilityLabel(AppStrings.localized("home.lifecycle.delete", defaultValue: "Delete"))
        .accessibilityIdentifier("todo-delete-button")
    }

    private var archiveButton: some View {
        Button(action: onArchive) {
            Text(archiveTitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(canArchive ? .secondary : .secondary.opacity(0.4))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.gray.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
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
                        .foregroundColor(.green)
                        .transition(.scale)
                }
                Text(AppStrings.localized("home.lifecycle.complete", defaultValue: "Complete"))
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundColor(.parentodoPinkDark)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color.parentodoPinkDark.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel(AppStrings.localized("home.lifecycle.complete", defaultValue: "Complete"))
        .accessibilityIdentifier("todo-complete-button")
    }
}
