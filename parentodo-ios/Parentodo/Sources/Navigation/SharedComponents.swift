import SwiftUI

// MARK: - Color Extension

extension Color {
    static let parentodoPink = Color(red: 0.96, green: 0.76, blue: 0.78)        // F5C1C7 soft pink
    static let parentodoPinkDark = Color(red: 0.93, green: 0.58, blue: 0.63)     // ED94A1 button pink
    static let parentodoBg = Color(red: 0.98, green: 0.97, blue: 0.96)           // warm white
    static let parentodoWarmBg = Color(red: 0.95, green: 0.93, blue: 0.91)       // warm beige (start screen)
    static let parentodoCardBg = Color(red: 0.96, green: 0.95, blue: 0.94)       // card background
    static let parentodoText = Color(red: 0.2, green: 0.2, blue: 0.2)            // #333 Figma dark gray (not pure black)
    static let parentodoTextSecondary = Color(red: 0.5, green: 0.5, blue: 0.5)   // #808080 Figma medium gray
    static let parentodoPinkButton = LinearGradient(
        colors: [Color(red: 0.95, green: 0.68, blue: 0.72), Color(red: 0.93, green: 0.58, blue: 0.63)],
        startPoint: .leading, endPoint: .trailing
    )
}

// MARK: - Bottom Action Button (Single)

struct BottomActionButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: action) {
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color.parentodoPinkButton)
                    .cornerRadius(28)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .background(Color.white)
    }
}

// MARK: - Dual Bottom Buttons (戻る + 次へ)

struct DualBottomButtons: View {
    var backTitle: String = "戻る"
    var nextTitle: String = "次へ"
    var onBack: () -> Void
    var onNext: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onBack) {
                Text(backTitle)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.parentodoPinkDark)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color.parentodoPink.opacity(0.4))
                    .cornerRadius(28)
            }

            Button(action: onNext) {
                Text(nextTitle)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color.parentodoPinkButton)
                    .cornerRadius(28)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(Color.white)
    }
}

// MARK: - Section Header

struct SectionHeader: View {
    let title: String

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

// MARK: - Equatable for AppFlow

extension AppState.AppFlow: Equatable {}

// MARK: - Avatar Image View (Photo with fallback)

struct AvatarImageView: View {
    let style: FamilyMember.FamilyAvatarStyle
    var size: CGFloat = 36

    var body: some View {
        if let photo = style.imageAsset.image {
            photo
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            FeltDollAvatar(style: style, size: size)
        }
    }
}

// MARK: - Todo Set Image View (Photo with SF Symbol fallback)

struct TodoSetImageView: View {
    let todoSet: TodoSet
    var size: CGFloat = 56

    var body: some View {
        if let assetName = todoSet.imageAssetName,
           let photo = ImageAsset(rawValue: assetName)?.image {
            photo
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            Image(systemName: todoSet.icon)
                .font(.system(size: size * 0.5))
                .foregroundColor(.parentodoPinkDark)
                .frame(width: size, height: size)
                .background(Color.parentodoPink.opacity(0.3))
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}

// MARK: - Illustration Image View (Photo with programmatic fallback)

struct IllustrationImageView: View {
    let assetName: String
    let fallbackVariant: FeltDollIllustration.Variant
    var height: CGFloat = 140

    var body: some View {
        if let photo = ImageAsset(rawValue: assetName)?.image {
            photo
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: 16))
        } else {
            FeltDollIllustration(variant: fallbackVariant, height: height)
        }
    }
}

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
            RoundedRectangle(cornerRadius: 16)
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
            HStack(spacing: 16) {
                FeltDollAvatar(style: .baby, size: 55)
                FeltDollAvatar(style: .toddlerBoy, size: 70)
            }
        case .familyOnBook:
            VStack(spacing: 0) {
                HStack(spacing: 8) {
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
