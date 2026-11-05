import SwiftUI

struct StartView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        ZStack {
            if let heroImage = ImageAsset.startHero.image {
                heroImage
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
            } else {
                Color.parentodoWarmBg.ignoresSafeArea()
            }

            VStack(spacing: 20) {
                Text(AppStrings.localized("app.name", defaultValue: "Parentodo"))
                    .font(.zenMaru(40, relativeTo: .largeTitle))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                VStack(spacing: 0) {
                    Text(AppStrings.localized("onboarding.start.tagline1", defaultValue: "Everything parents"))
                        .font(.zenMaru(20, relativeTo: .title3))
                        .foregroundStyle(.white)
                        .lineSpacing(12)
                    Text(AppStrings.localized("onboarding.start.tagline2", defaultValue: "need to do, in one place"))
                        .font(.zenMaru(20, relativeTo: .title3))
                        .foregroundStyle(.white)
                        .lineSpacing(12)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 160)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                appState.currentFlow = .login
            } label: {
                Text(AppStrings.localized("onboarding.start.next", defaultValue: "Next"))
                    .font(.zenMaru(16, relativeTo: .headline))
                    .foregroundStyle(Color.onboardingPrimaryActionForeground)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: DSControlHeight.field)
                    .background(Color.onboardingPrimaryActionBackground)
                    .clipShape(Capsule())
            }
            .accessibilityIdentifier("start-next-button")
            .padding(.horizontal, OnboardingLayout.screenMargin)
            .padding(.top, DSSpacing.sectionGap)
            .padding(.bottom, 36)
            .background(Color.white)
        }
    }
}
