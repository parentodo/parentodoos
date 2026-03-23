import SwiftUI

struct ChildCountView: View {
    @Bindable var state: OnboardingState
    var onBack: () -> Void

    private let options: [(count: Int, isTwins: Bool, label: String, illustration: FeltDollIllustration.Variant)] = [
        (1, false, "1人", .singleBaby),
        (2, true, "双子", .twins),
        (2, false, "2人", .twoKids),
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Header
                    VStack(alignment: .leading, spacing: 8) {
                        Text("子供は何人ですか？")
                            .font(.system(size: 24, weight: .bold))
                        Text("お腹の子供も含めて")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 20)

                    // Card options - matching Figma large cards with illustrations
                    VStack(spacing: 12) {
                        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                            Button {
                                state.selectedChildCount = option.count
                                state.isTwins = option.isTwins
                            } label: {
                                ChildCountCard(
                                    illustration: option.illustration,
                                    label: option.label,
                                    isSelected: isOptionSelected(option)
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }

            // Dual buttons matching Figma (戻る + 次へ)
            DualBottomButtons(
                onBack: onBack,
                onNext: {
                    state.currentChildIndex = 0
                    state.children = []
                    state.step = .childProfile
                }
            )
        }
        .navigationBarBackButtonHidden()
    }

    private func isOptionSelected(_ option: (count: Int, isTwins: Bool, label: String, illustration: FeltDollIllustration.Variant)) -> Bool {
        if option.isTwins {
            return state.isTwins
        }
        return state.selectedChildCount == option.count && !state.isTwins
    }
}

// MARK: - Child Count Card (Figma-matched large cards with illustrations)

struct ChildCountCard: View {
    let illustration: FeltDollIllustration.Variant
    let label: String
    let isSelected: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // Card with illustration
            FeltDollIllustration(variant: illustration, height: 150)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(isSelected ? Color.parentodoPinkDark : Color.clear, lineWidth: 3)
                )

            // Label
            Text(label)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(.primary.opacity(0.7))
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 4)
    }
}
