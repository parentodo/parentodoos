import SwiftUI

struct StartView: View {
    @Environment(AppState.self) private var appState

    private enum Layout {
        static let buttonHeight: CGFloat = 56
        static let buttonCornerRadius: CGFloat = 28  // pill shape = height / 2
    }

    var body: some View {
        ZStack {
            // Background layer
            Color.parentodoWarmBg.ignoresSafeArea()

            if let heroImage = ImageAsset.startHero.image {
                // Hero image from asset catalog
                heroImage
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
            }

            // Content overlay — always visible on top of hero image
            VStack(spacing: 0) {
                if ImageAsset.startHero.image == nil {
                    // Fallback: programmatic illustration when no hero asset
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

                Spacer().frame(height: 40)

                // Title: 父母手帳
                Text("父母手帳")
                    .font(.system(size: 36, weight: .bold))
                    .foregroundColor(.primary)

                Spacer().frame(height: 12)

                // Subtitle
                VStack(spacing: 4) {
                    Text("親のやるべきことが")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.secondary)
                    Text("すぐわかる育児手帳")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.secondary)
                }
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
