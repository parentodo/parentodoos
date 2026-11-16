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
        HStack(spacing: DSSpacing.space12) {
            label
            Spacer()
            undoButton
            dismissButton
        }
        .padding(14)
        .background(Color.black.opacity(0.86))
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card))
        .shadow(radius: 12, y: 4)
        .onAppear {
            AccessibilityNotification.Announcement(
                String(
                    format: AppStrings.home("home.toast.announcement", defaultValue: "%@ completed"),
                    todoTitle
                )
            ).post()
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space2) {
            Text(AppStrings.home("home.toast.completed", defaultValue: "Completed"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.white)
            Text(todoTitle)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(todoTitle) \(AppStrings.home("home.toast.completed", defaultValue: "completed"))"
        )
    }

    private var undoButton: some View {
        Button(AppStrings.home("home.toast.undo", defaultValue: "Undo"), action: onUndo)
            .font(.callout.weight(.bold))
            .foregroundColor(DSColor.inkAccent)
            .padding(.horizontal, DSSpacing.space12)
            .padding(.vertical, DSSpacing.space8)
            .frame(minHeight: 44)
            .background(DSColor.surfacePage)
            .clipShape(Capsule())
            .accessibilityLabel(AppStrings.home("home.toast.undo.accessibility", defaultValue: "Undo completion"))
            .accessibilityHint(
                String(
                    format: AppStrings.home("home.toast.undo.hint", defaultValue: "Restores %@ to pending"),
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
                .accessibilityHidden(true)
        }
        .accessibilityLabel(AppStrings.home("home.toast.dismiss.accessibility", defaultValue: "Dismiss undo"))
        .accessibilityHint(
            AppStrings.home("home.toast.dismiss.hint", defaultValue: "Closes the completion undo message")
        )
        .accessibilityIdentifier("todo-completion-undo-dismiss")
    }
}
