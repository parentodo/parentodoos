import SwiftUI

struct StartView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 20) {
            Text(AppStrings.common("app.name", defaultValue: "ParenTodo"))
                .font(.zenMaru(40, relativeTo: .largeTitle))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            VStack(spacing: 0) {
                Text(AppStrings.onboarding("onboarding.start.tagline1", defaultValue: "Everything parents"))
                    .font(.zenMaru(20, relativeTo: .title3))
                    .foregroundStyle(.white)
                    .lineSpacing(12)
                Text(AppStrings.onboarding("onboarding.start.tagline2", defaultValue: "need to do, in one place"))
                    .font(.zenMaru(20, relativeTo: .title3))
                    .foregroundStyle(.white)
                    .lineSpacing(12)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 80)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                if let heroImage = ImageAsset.startHero.image {
                    heroImage
                        .resizable()
                        .scaledToFill()
                        .ignoresSafeArea()
                } else {
                    Color.parentodoWarmBg.ignoresSafeArea()
                }

                if dynamicTypeSize.isAccessibilitySize {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.6), location: 0),
                            .init(color: .black.opacity(0.45), location: 0.6),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea()
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                appState.currentFlow = .login
            } label: {
                Text(AppStrings.onboarding("onboarding.start.next", defaultValue: "Next"))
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
        }
    }
}
