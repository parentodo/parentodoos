import SwiftUI

struct StartView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: DSSpacing.space20) {
            Text(AppStrings.common("app.name", defaultValue: "ParenTodo"))
                .font(.zenMaru(DSFont.displayBrand, relativeTo: .largeTitle))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            VStack(spacing: 0) {
                Text(AppStrings.onboarding("onboarding.start.tagline1", defaultValue: "Everything parents"))
                    .font(.zenMaru(DSFont.titleSection, relativeTo: .title3))
                    .foregroundStyle(.white)
                    .lineSpacing(12)
                Text(AppStrings.onboarding("onboarding.start.tagline2", defaultValue: "need to do, in one place"))
                    .font(.zenMaru(DSFont.titleSection, relativeTo: .title3))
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
                    DSColor.surfaceHero.ignoresSafeArea()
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
                    .font(.zenMaru(DSFont.body, relativeTo: .headline))
                    .foregroundStyle(DSColor.inkOnPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: DSControlHeight.field)
                    .background(DSColor.fillPrimary)
                    .clipShape(Capsule())
            }
            .accessibilityIdentifier("start-next-button")
            .padding(.horizontal, DSSpacing.space24)
            .padding(.top, DSSpacing.space20)
            .padding(.bottom, DSSpacing.space36)
        }
    }
}
