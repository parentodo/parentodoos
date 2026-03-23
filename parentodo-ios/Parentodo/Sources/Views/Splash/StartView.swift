import SwiftUI

struct StartView: View {
    @Environment(AppState.self) private var appState

    private enum Layout {
        static let buttonHeight: CGFloat = 56
        static let buttonCornerRadius: CGFloat = 28  // pill shape = height / 2
    }

    var body: some View {
        ZStack {
            // Warm beige background matching Figma
            Color.parentodoWarmBg.ignoresSafeArea()

            // Main content — vertically centered in space above the button
            VStack(spacing: 0) {
                // Family illustration on book
                VStack(spacing: 0) {
                    // Felt doll family
                    HStack(alignment: .bottom, spacing: 6) {
                        FeltDollAvatar(style: .toddlerBoy, size: 64)
                        FeltDollAvatar(style: .toddlerGirl, size: 64)
                        FeltDollAvatar(style: .baby, size: 52)
                    }

                    // Open book base
                    ZStack {
                        // Book shadow
                        Ellipse()
                            .fill(Color.black.opacity(0.05))
                            .frame(width: 180, height: 20)
                            .offset(y: 12)

                        // Book pages
                        HStack(spacing: 1) {
                            BookPageShape(isLeft: true)
                                .fill(Color(red: 0.98, green: 0.95, blue: 0.92))
                                .frame(width: 85, height: 22)
                            BookPageShape(isLeft: false)
                                .fill(Color(red: 0.98, green: 0.95, blue: 0.92))
                                .frame(width: 85, height: 22)
                        }

                        // Book cover edges
                        HStack(spacing: 1) {
                            BookPageShape(isLeft: true)
                                .stroke(Color.parentodoPink.opacity(0.5), lineWidth: 1.5)
                                .frame(width: 85, height: 22)
                            BookPageShape(isLeft: false)
                                .stroke(Color.parentodoPink.opacity(0.5), lineWidth: 1.5)
                                .frame(width: 85, height: 22)
                        }
                    }
                    .offset(y: -6)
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
