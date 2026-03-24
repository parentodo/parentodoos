import SwiftUI

struct TodoSetSelectionView: View {
    @Bindable var state: OnboardingState
    var onBack: () -> Void
    var onComplete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Header
                    VStack(alignment: .leading, spacing: 8) {
                        Text("必要なものを選んでね")
                            .font(.system(size: 24, weight: .bold))
                        Text("後から追加・削除できます")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 20)

                    // Todo set list
                    LazyVStack(spacing: 12) {
                        ForEach(HardcodedData.todoSets) { todoSet in
                            let isSelected = state.selectedTodoSets.contains(todoSet.title)
                            Button {
                                if isSelected {
                                    state.selectedTodoSets.remove(todoSet.title)
                                } else {
                                    state.selectedTodoSets.insert(todoSet.title)
                                }
                            } label: {
                                HStack(spacing: 16) {
                                    TodoSetImageView(todoSet: todoSet, size: 48)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(todoSet.title)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundColor(.primary)
                                        Text(todoSet.subtitle)
                                            .font(.system(size: 13))
                                            .foregroundColor(.secondary)
                                    }

                                    Spacer()

                                    Image(systemName: isSelected
                                          ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 24))
                                        .foregroundColor(isSelected
                                            ? .parentodoPinkDark : .gray.opacity(0.4))
                                }
                                .padding(16)
                                .background(
                                    RoundedRectangle(cornerRadius: 16)
                                        .stroke(
                                            isSelected ? Color.parentodoPinkDark : Color.gray.opacity(0.2),
                                            lineWidth: 2
                                        )
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }

            // Dual buttons
            DualBottomButtons(
                backTitle: "戻る",
                nextTitle: "完了",
                onBack: onBack,
                onNext: onComplete
            )
        }
        .navigationBarBackButtonHidden()
    }
}
