import SwiftUI

struct TodoSetSelectionView: View {
    @Bindable var state: OnboardingState
    var onBack: () -> Void
    var onComplete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Header - Figma: "Todo Sets" / "Save many todos at once"
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Todo Sets")
                            .font(.system(size: 24, weight: .bold))
                        Text("Save many todos at once")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 20)

                    // Large image cards - Figma style
                    VStack(spacing: 16) {
                        ForEach(HardcodedData.todoSets) { todoSet in
                            Button {
                                if state.selectedTodoSets.contains(todoSet.title) {
                                    state.selectedTodoSets.remove(todoSet.title)
                                } else {
                                    state.selectedTodoSets.insert(todoSet.title)
                                }
                            } label: {
                                TodoSetSelectionCard(
                                    todoSet: todoSet,
                                    isSelected: state.selectedTodoSets.contains(todoSet.title)
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .padding(.bottom, 16)
            }

            // Dual buttons - "Next" with selected count badge
            DualBottomButtons(
                backTitle: "Back",
                nextTitle: selectedCountLabel,
                onBack: onBack,
                onNext: onComplete
            )
        }
        .navigationBarBackButtonHidden()
    }

    private var selectedCountLabel: String {
        let count = state.selectedTodoSets.count
        if count > 0 {
            return "Next (\(count))"
        }
        return "Next"
    }
}

// MARK: - Todo Set Selection Card (Large image card - Figma style)

private struct TodoSetSelectionCard: View {
    let todoSet: TodoSet
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 16) {
            // Large icon image area - ~80px with prominent background
            TodoSetSelectionIcon(icon: todoSet.icon, size: 80)

            // Title + multi-line description
            VStack(alignment: .leading, spacing: 6) {
                Text(todoSet.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.primary)

                Text(todoSet.subtitle)
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text("\(todoSet.items.count) items")
                    .font(.system(size: 12))
                    .foregroundColor(.parentodoPinkDark)
            }

            Spacer()

            // Selection indicator
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 26))
                .foregroundColor(isSelected ? .parentodoPinkDark : .gray.opacity(0.3))
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    isSelected ? Color.parentodoPinkDark : Color.gray.opacity(0.15),
                    lineWidth: isSelected ? 2.5 : 1
                )
        )
        .shadow(color: .black.opacity(0.04), radius: 6, y: 3)
    }
}

// MARK: - Todo Set Selection Icon (~80px icon with warm background)

private struct TodoSetSelectionIcon: View {
    let icon: String
    var size: CGFloat = 80

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.4))
            .foregroundColor(.parentodoPinkDark)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.2)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.parentodoPink.opacity(0.3),
                                Color.parentodoPink.opacity(0.15)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
    }
}
