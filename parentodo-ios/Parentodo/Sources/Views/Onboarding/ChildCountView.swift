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
            id: "single", count: 1, isTwins: false, label: "1 Child",
            illustration: .singleBaby, imageAssetName: "child_single"
        ),
        ChildCountOption(
            id: "twins", count: 2, isTwins: true, label: "Twins",
            illustration: .twins, imageAssetName: "child_twins"
        ),
        ChildCountOption(
            id: "two_kids", count: 2, isTwins: false, label: "2 Children",
            illustration: .twoKids, imageAssetName: "child_two_kids"
        )
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 24) {
                    // Header — Figma: H4 20px Bold, centered, #616161 + H7 14px #9E9E9E
                    VStack(spacing: 4) {
                        Text("How many children do you have?")
                            .font(.zenMaru(20))
                            .foregroundColor(.parentodoText)
                        Text("Including unborn children")
                            .font(.zenMaru(14))
                            .foregroundColor(.parentodoTextSecondary)
                    }
                    .frame(maxWidth: .infinity)

                    // Card options — Figma: h=169, rounded=36, gap=8
                    VStack(spacing: 8) {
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
                            .accessibilityIdentifier("onboarding-child-count-\(option.id)")
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }

            // Dual buttons matching Figma (back + next)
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
            // Figma: h=169, rounded=36, image fills card
            IllustrationImageView(
                assetName: imageAssetName,
                fallbackVariant: illustration,
                height: 169
            )
            .overlay(
                RoundedRectangle(cornerRadius: 36)
                    .stroke(isSelected ? Color.parentodoPink : Color.white, lineWidth: 3)
            )

            // Figma: H4 20px Bold, #7D6E6A (warm-dark-grey), padding 24
            Text(label)
                .font(.zenMaru(20))
                .foregroundColor(.parentodoTextWarm)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
        }
        .clipShape(RoundedRectangle(cornerRadius: 36))
    }
}
