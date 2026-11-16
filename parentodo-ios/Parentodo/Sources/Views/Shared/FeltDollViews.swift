import SwiftUI

// MARK: - Felt Doll Avatar (Small - for lists)

struct FeltDollAvatar: View {
    let style: FamilyMember.FamilyAvatarStyle
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            // Base face circle
            Circle()
                .fill(skinColor)
                .frame(width: size, height: size)

            // Hair/hat
            hairView

            // Eyes
            HStack(spacing: size * 0.15) {
                Circle().fill(Color(red: 0.2, green: 0.15, blue: 0.1))
                    .frame(width: size * 0.09, height: size * 0.09)
                Circle().fill(Color(red: 0.2, green: 0.15, blue: 0.1))
                    .frame(width: size * 0.09, height: size * 0.09)
            }
            .offset(y: size * 0.02)

            // Smile
            SmilePath()
                .stroke(Color(red: 0.3, green: 0.2, blue: 0.15), lineWidth: max(1, size * 0.03))
                .frame(width: size * 0.2, height: size * 0.08)
                .offset(y: size * 0.16)

            // Blush
            HStack(spacing: size * 0.3) {
                Circle().fill(Color.pink.opacity(0.2))
                    .frame(width: size * 0.12, height: size * 0.08)
                Circle().fill(Color.pink.opacity(0.2))
                    .frame(width: size * 0.12, height: size * 0.08)
            }
            .offset(y: size * 0.1)
        }
        .drawingGroup()
    }

    private var skinColor: Color {
        Color(red: 0.98, green: 0.92, blue: 0.86) // warm peach
    }

    @ViewBuilder
    private var hairView: some View {
        switch style {
        case .mama:
            // Brown hair on top
            Ellipse()
                .fill(Color(red: 0.55, green: 0.35, blue: 0.2))
                .frame(width: size * 0.85, height: size * 0.45)
                .offset(y: -size * 0.28)
        case .papa:
            // Short dark hair
            Ellipse()
                .fill(Color(red: 0.25, green: 0.18, blue: 0.12))
                .frame(width: size * 0.8, height: size * 0.35)
                .offset(y: -size * 0.32)
        case .baby:
            // White hood
            Circle()
                .stroke(Color.white, lineWidth: size * 0.12)
                .frame(width: size * 0.95, height: size * 0.95)
            Circle()
                .trim(from: 0.55, to: 1.0)
                .fill(Color.white)
                .frame(width: size * 1.05, height: size * 1.05)
        case .toddlerBoy:
            // Brown hair
            Ellipse()
                .fill(Color(red: 0.45, green: 0.3, blue: 0.15))
                .frame(width: size * 0.82, height: size * 0.4)
                .offset(y: -size * 0.3)
        case .toddlerGirl:
            // Yellow hat
            Ellipse()
                .fill(Color(red: 0.95, green: 0.82, blue: 0.3))
                .frame(width: size * 0.9, height: size * 0.45)
                .offset(y: -size * 0.3)
        }
    }
}

// MARK: - Smile Path

struct SmilePath: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.midX, y: rect.maxY)
        )
        return path
    }
}

// MARK: - Large Felt Doll Illustration (for onboarding cards)

struct FeltDollIllustration: View {
    let variant: Variant
    var height: CGFloat = 140

    enum Variant {
        case singleBaby
        case twins
        case twoKids
        case familyOnBook
        case babyProfile
    }

    var body: some View {
        ZStack {
            // Warm background
            RoundedRectangle(cornerRadius: DSRadius.card)
                .fill(Self.cardGradient)
                .frame(height: height)

            illustrationContent
        }
    }

    private static let cardGradient = LinearGradient(
        colors: [
            Color(red: 0.96, green: 0.94, blue: 0.92),
            Color(red: 0.94, green: 0.92, blue: 0.9)
        ],
        startPoint: .top, endPoint: .bottom
    )

    @ViewBuilder
    private var illustrationContent: some View {
        switch variant {
        case .singleBaby:
            FeltDollAvatar(style: .baby, size: 80)
        case .twins:
            HStack(spacing: -10) {
                FeltDollAvatar(style: .baby, size: 70)
                FeltDollAvatar(style: .baby, size: 70)
            }
        case .twoKids:
            HStack(spacing: DSSpacing.space16) {
                FeltDollAvatar(style: .baby, size: 55)
                FeltDollAvatar(style: .toddlerBoy, size: 70)
            }
        case .familyOnBook:
            VStack(spacing: 0) {
                HStack(spacing: DSSpacing.space8) {
                    FeltDollAvatar(style: .toddlerBoy, size: 56)
                    FeltDollAvatar(style: .toddlerGirl, size: 56)
                    FeltDollAvatar(style: .baby, size: 48)
                }
                // Book base
                BookBaseShape()
                    .fill(Color(red: 0.98, green: 0.94, blue: 0.9))
                    .frame(width: 160, height: 24)
                    .offset(y: -4)
            }
        case .babyProfile:
            FeltDollAvatar(style: .baby, size: 120)
        }
    }
}

// MARK: - Book Base Shape (decorative)

struct BookBaseShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + 8, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - 8, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + 8, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        return path
    }
}
