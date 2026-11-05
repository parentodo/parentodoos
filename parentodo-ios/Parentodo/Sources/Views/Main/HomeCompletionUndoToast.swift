import SwiftUI

struct CompletionUndoPrompt: Identifiable, Equatable {
    let id = UUID()
    let todoId: String
    let todoTitle: String
}

struct CompletionUndoToast: View {
    let todoTitle: String
    let onUndo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            label
            Spacer()
            undoButton
            dismissButton
        }
        .padding(14)
        .background(Color.black.opacity(0.86))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(radius: 12, y: 4)
        .onAppear {
            AccessibilityNotification.Announcement(
                String(
                    format: AppStrings.localized("home.toast.announcement", defaultValue: "%@ completed"),
                    todoTitle
                )
            ).post()
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(AppStrings.localized("home.toast.completed", defaultValue: "Completed"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.white)
            Text(todoTitle)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(todoTitle) \(AppStrings.localized("home.toast.completed", defaultValue: "completed"))"
        )
    }

    private var undoButton: some View {
        Button(AppStrings.localized("home.toast.undo", defaultValue: "Undo"), action: onUndo)
            .font(.callout.weight(.bold))
            .foregroundColor(.parentodoPinkDark)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(Color.parentodoCardBg)
            .clipShape(Capsule())
            .accessibilityLabel(AppStrings.localized("home.toast.undo.accessibility", defaultValue: "Undo completion"))
            .accessibilityHint(
                String(
                    format: AppStrings.localized("home.toast.undo.hint", defaultValue: "Restores %@ to pending"),
                    todoTitle
                )
            )
            .accessibilityIdentifier("todo-completion-undo-button")
    }

    private var dismissButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.caption.weight(.bold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(AppStrings.localized("home.toast.dismiss.accessibility", defaultValue: "Dismiss undo"))
        .accessibilityHint(
            AppStrings.localized("home.toast.dismiss.hint", defaultValue: "Closes the completion undo message")
        )
        .accessibilityIdentifier("todo-completion-undo-dismiss")
    }
}
