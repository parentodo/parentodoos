import SwiftUI

struct StartView: View {
    @Environment(AppState.self) private var appState

    private enum Layout {
        static let buttonHeight: CGFloat = 56
        static let buttonCornerRadius: CGFloat = 28  // pill shape = height / 2
    }

    var body: some View {
        ZStack {
            Color.parentodoWarmBg.ignoresSafeArea()

            // Figma layout: title ~30% from top, illustration center, subtitle below
            VStack(spacing: 0) {
                Spacer().frame(maxHeight: 60)

                Text("父母手帳")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(.parentodoText)

                Spacer().frame(height: 12)

                if let heroImage = ImageAsset.startHero.image {
                    heroImage
                        .resizable()
                        .scaledToFit()
                        .padding(.horizontal, 40)
                        .background(Color.parentodoWarmBg) // mask image boundary
                } else {
                    VStack(spacing: 0) {
                        HStack(alignment: .bottom, spacing: 6) {
                            FeltDollAvatar(style: .toddlerBoy, size: 64)
                            FeltDollAvatar(style: .toddlerGirl, size: 64)
                            FeltDollAvatar(style: .baby, size: 52)
                        }
                        BookBaseShape()
                            .fill(Color(red: 0.98, green: 0.94, blue: 0.9))
                            .frame(width: 160, height: 24)
                            .offset(y: -4)
                    }
                }

                Spacer().frame(height: 12)

                VStack(spacing: 4) {
                    Text("親のやるべきことが")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.parentodoTextSecondary)
                    Text("すぐわかる育児手帳")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.parentodoTextSecondary)
                }

                Spacer()
            }
        }
        .safeAreaInset(edge: .bottom) {
            // 次へ button — reserves space so content centers in remaining area
            Button {
                appState.currentFlow = .onboarding
            } label: {
                Text("次へ")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color.parentodoPinkButton)
                    .cornerRadius(Layout.buttonCornerRadius)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 48)
            .background(Color.parentodoWarmBg)
        }
    }
}
