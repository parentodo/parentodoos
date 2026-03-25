import SwiftUI

private struct ChildCountOption: Identifiable {
    let id: String
    let count: Int
    let isTwins: Bool
    let label: String
    let illustration: FeltDollIllustration.Variant
    let imageAssetName: String
}

struct ChildCountView: View {
    @Bindable var state: OnboardingState
    var onBack: () -> Void

    private let options: [ChildCountOption] = [
        ChildCountOption(
            id: "single", count: 1, isTwins: false, label: "1人",
            illustration: .singleBaby, imageAssetName: "child_single"
        ),
        ChildCountOption(
            id: "twins", count: 2, isTwins: true, label: "双子",
            illustration: .twins, imageAssetName: "child_twins"
        ),
        ChildCountOption(
            id: "two_kids", count: 2, isTwins: false, label: "2人",
            illustration: .twoKids, imageAssetName: "child_two_kids"
        )
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Header (Figma: centered)
                    VStack(spacing: 8) {
                        Text("子供は何人ですか？")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(.parentodoText)
                        Text("お腹の子供も含めて")
                            .font(.system(size: 15))
                            .foregroundColor(.parentodoTextSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 20)

                    // Card options - matching Figma large cards with illustrations
                    VStack(spacing: 12) {
                        ForEach(options) { option in
                            Button {
                                state.selectedChildCount = option.count
                                state.isTwins = option.isTwins
                            } label: {
                                ChildCountCard(
                                    illustration: option.illustration,
                                    imageAssetName: option.imageAssetName,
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

    private func isOptionSelected(_ option: ChildCountOption) -> Bool {
        if option.isTwins {
            return state.isTwins
        }
        return state.selectedChildCount == option.count && !state.isTwins
    }
}

// MARK: - Child Count Card (Figma-matched large cards with illustrations)

struct ChildCountCard: View {
    let illustration: FeltDollIllustration.Variant
    let imageAssetName: String
    let label: String
    let isSelected: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // Card with illustration (photo or fallback)
            IllustrationImageView(
                assetName: imageAssetName,
                fallbackVariant: illustration,
                height: 150
            )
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
