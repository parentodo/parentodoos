import SwiftUI

struct StartView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // Figma 1:4034: the title block starts 160 below the top of the frame, status bar included.
    private static let titleTop: CGFloat = 160

    private var taglineMetrics: DSTextMetrics {
        DSTextMetrics.resolve(.titleSection, category: UIContentSizeCategory(dynamicTypeSize))
    }

    var body: some View {
        VStack(spacing: DSSpacing.space20) {
            Text(AppStrings.common("app.name", defaultValue: "ParenTodo"))
                .font(.zenMaru(DSFont.displayBrand, relativeTo: .largeTitle))

            Text(tagline)
                .font(.zenMaru(DSFont.titleSection, relativeTo: .title3))
                .lineSpacing(taglineMetrics.lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Figma draws the title and tagline in white on the photo; no DS ink role is white.
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(.horizontal, DSSpacing.space24)
        .padding(.top, Self.titleTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(edges: .top)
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
            DSButton(
                AppStrings.onboarding("onboarding.start.next", defaultValue: "Next"),
                width: .fill,
                accessibilityIdentifier: "start-next-button"
            ) {
                appState.currentFlow = .login
            }
            .padding(.horizontal, DSSpacing.space24)
            .padding(.top, DSSpacing.space20)
            .padding(.bottom, DSSpacing.space36)
        }
    }

    private var tagline: String {
        AppStrings.onboarding("onboarding.start.tagline1", defaultValue: "Everything parents") + "\n"
            + AppStrings.onboarding("onboarding.start.tagline2", defaultValue: "need to do, in one place")
    }
}
