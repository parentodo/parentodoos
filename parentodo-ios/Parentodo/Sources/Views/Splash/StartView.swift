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
                Text("父母手帳")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineSpacing(40 * 0.2)

                // Figma: Zen Maru Gothic Bold 20px, white, lineHeight 1.6
                VStack(spacing: 0) {
                    Text("親のやるべきことが")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .lineSpacing(20 * 0.6)
                    Text("すぐわかる育児手帳")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .lineSpacing(20 * 0.6)
                }
            }
            .padding(.top, 160)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .safeAreaInset(edge: .bottom) {
            // Figma: pink capsule button, #FAA, h52, rounded 30, pb36
            VStack(spacing: 0) {
                Button {
                    appState.currentFlow = .onboarding
                } label: {
                    Text("次へ")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color(red: 1.0, green: 0.67, blue: 0.67)) // #FAA
                        .cornerRadius(30)
                }
                .padding(.horizontal, 24)
            }
            .padding(.bottom, 36)
            .padding(.top, 20)
        }
    }
}
