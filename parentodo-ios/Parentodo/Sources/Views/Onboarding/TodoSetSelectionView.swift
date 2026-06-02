import SwiftUI

struct GuideSelectionView: View {
    @Bindable var state: OnboardingState
    var isCompleting = false
    var onBack: () -> Void
    var onComplete: () -> Void

    // Load once, not per render
    private let guides = GuideLoader.loadAll()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Header - Figma: "Guides" / "Save many todos at once"
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Guides")
                            .font(.system(size: 24, weight: .bold))
                        Text("Save many todos at once")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 20)

                    // Guide cards
                    VStack(spacing: 16) {
                        ForEach(guides) { guide in
                            Button {
                                if state.selectedGuides.contains(guide.id) {
                                    state.selectedGuides.remove(guide.id)
                                } else {
                                    state.selectedGuides.insert(guide.id)
                                }
                            } label: {
                                GuideSelectionCard(
                                    guide: guide,
                                    isSelected: state.selectedGuides.contains(guide.id)
                                )
                            }
                            .accessibilityIdentifier("onboarding-guide-\(guide.id)")
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .padding(.bottom, 16)
            }

            // Dual buttons - "Next" with selected count badge
            DualBottomButtons(
                backTitle: "Back",
                nextTitle: isCompleting ? "Saving..." : state.selectedCountLabel,
                backIdentifier: "onboarding-guide-back",
                nextIdentifier: "onboarding-guide-next",
                backDisabled: isCompleting,
                nextDisabled: isCompleting || state.selectedGuides.isEmpty,
                onBack: onBack,
                onNext: onComplete
            )
        }
        .navigationBarBackButtonHidden()
    }
}

// MARK: - Guide Selection Card

private struct GuideSelectionCard: View {
    let guide: Guide
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 16) {
            // Emoji icon area
            Text(guide.icon)
                .font(.system(size: 36))
                .frame(width: 80, height: 80)
                .background(
                    RoundedRectangle(cornerRadius: 16)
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

            // Title + subtitle + item count
            VStack(alignment: .leading, spacing: 6) {
                Text(guide.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.primary)

                Text(guide.subtitle)
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text("\(guide.items.count)개 항목")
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
