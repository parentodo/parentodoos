import SwiftUI

struct StartView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        ZStack {
            // Figma: fullscreen background image
            if let heroImage = ImageAsset.startHero.image {
                heroImage
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
            } else {
                Color.parentodoWarmBg.ignoresSafeArea()
            }

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.55), location: 0),
                    .init(color: .black.opacity(0.30), location: 0.45),
                    .init(color: .clear, location: 0.75)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .accessibilityHidden(true)

            // Figma: white text overlay, pt-160 from top
            VStack(spacing: 20) {
                // Figma: Zen Maru Gothic Bold 40px, white, lineHeight 1.2
                Text(AppStrings.localized("app.name", defaultValue: "Parentodo"))
                    .font(.zenMaru(40, relativeTo: .largeTitle))
                    .foregroundStyle(.white)
                    .lineSpacing(40 * 0.2)

                // Figma: Zen Maru Gothic Bold 20px, white, lineHeight 1.6
                VStack(spacing: 0) {
                    Text(AppStrings.localized("onboarding.start.tagline1", defaultValue: "Everything parents"))
                        .font(.zenMaru(20, relativeTo: .title3))
                        .foregroundStyle(.white)
                        .lineSpacing(20 * 0.6)
                    Text(AppStrings.localized("onboarding.start.tagline2", defaultValue: "need to do, in one place"))
                        .font(.zenMaru(20, relativeTo: .title3))
                        .foregroundStyle(.white)
                        .lineSpacing(20 * 0.6)
                }
            }
            .padding(.top, 160)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .overlay(alignment: .bottom) {
            // Figma: high-contrast semantic CTA, h52, rounded 30
            Button {
                appState.currentFlow = .login
            } label: {
                Text(AppStrings.localized("onboarding.start.next", defaultValue: "Next"))
                    .font(.zenMaru(16, relativeTo: .headline))
                    .foregroundStyle(Color.onboardingPrimaryActionForeground)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: OnboardingLayout.controlMinHeight)
                    .padding(.vertical, DSSpacing.componentPaddingYSm)
                    .background(Color.onboardingPrimaryActionBackground)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.capsuleButton))
            }
            .accessibilityIdentifier("start-next-button")
            .padding(.horizontal, 24)
            .padding(.bottom, 60)
        }
    }
}
