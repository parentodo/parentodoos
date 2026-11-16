import SwiftUI
@testable import Parentodo

/// Scenes copied from Figma nodes 1:4069 (onboarding01 bottom bar) and 1:5213 (main "リスケ" card),
/// plus shapes that exercise the other tile paths.
@MainActor
enum FeltScenes {
    static let pink = Color(red: 1, green: 0xAA / 255, blue: 0xAA / 255)
    static let cardShadow = FeltShadow(color: Color(red: 0x4B / 255, green: 0x4B / 255, blue: 0x4B / 255).opacity(0.16),
                                       y: 4, blur: 20)

    static var bottomBar: some View {
        HStack(spacing: 20) {
            ForEach(0..<2, id: \.self) { _ in
                Color.clear.frame(width: 153.5, height: 52)
                    .feltSurface(FeltSurface(color: pink, shape: .capsule, brushWidth: 18))
            }
        }
        .padding(EdgeInsets(top: 20, leading: 24, bottom: 36, trailing: 24))
        .frame(width: 375, height: 108)
        .background(Color.white)
    }

    static var sectionCard: some View {
        Color.clear.frame(width: 341, height: 50)
            .feltSurface(FeltSurface(color: .white, shape: .rounded(16), brushWidth: 19, shadow: cardShadow))
            .frame(width: 375, height: 90)
            .background(Color.white)
    }

    static var extras: some View {
        VStack(alignment: .leading, spacing: 30) {
            Color.clear.frame(width: 327, height: 140)
                .feltSurface(FeltSurface(color: .white, shape: .rounded(28), brushWidth: 21, shadow: cardShadow))
            HStack(spacing: 30) {
                Color.clear.frame(width: 48, height: 24)
                    .feltSurface(FeltSurface(color: pink, shape: .capsule, brushWidth: 12))
                Color.clear.frame(width: 32, height: 32)
                    .feltSurface(FeltSurface(color: pink, shape: .capsule, brushWidth: 12))
            }
        }
        .padding(EdgeInsets(top: 30, leading: 24, bottom: 30, trailing: 24))
        .frame(width: 375, height: 260, alignment: .topLeading)
        .background(Color.white)
    }
}
