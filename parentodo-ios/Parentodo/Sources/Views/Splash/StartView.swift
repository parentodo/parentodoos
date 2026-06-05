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

            // Figma: white text overlay, pt-160 from top
            VStack(spacing: 20) {
                // Figma: Zen Maru Gothic Bold 40px, white, lineHeight 1.2
                Text(AppStrings.localized("app.name", defaultValue: "Parentodo"))
                    .font(.custom("ZenMaruGothic-Bold", size: 40))
                    .foregroundColor(.white)
                    .lineSpacing(40 * 0.2)

                // Figma: Zen Maru Gothic Bold 20px, white, lineHeight 1.6
                VStack(spacing: 0) {
                    Text(AppStrings.localized("onboarding.start.tagline1", defaultValue: "Everything parents"))
                        .font(.custom("ZenMaruGothic-Bold", size: 20))
                        .foregroundColor(.white)
                        .lineSpacing(20 * 0.6)
                    Text(AppStrings.localized("onboarding.start.tagline2", defaultValue: "need to do, in one place"))
                        .font(.custom("ZenMaruGothic-Bold", size: 20))
                        .foregroundColor(.white)
                        .lineSpacing(20 * 0.6)
                }
            }
            .padding(.top, 160)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .overlay(alignment: .bottom) {
            // Figma: pink capsule button, #FAA, h52, rounded 30
            Button {
                appState.currentFlow = .login
            } label: {
                Text(AppStrings.localized("onboarding.start.next", defaultValue: "Next"))
                    .font(.custom("ZenMaruGothic-Bold", size: 16))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color(red: 1.0, green: 0.67, blue: 0.67)) // #FAA
                    .clipShape(RoundedRectangle(cornerRadius: Radius.capsuleButton))
            }
            .accessibilityIdentifier("start-next-button")
            .padding(.horizontal, 24)
            .padding(.bottom, 60)
        }
    }
}
