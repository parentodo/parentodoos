// swiftlint:disable file_length
import SwiftUI

// MARK: - Color Extension

extension Color {
    // Figma design tokens (extracted via Figma MCP)
    static let parentodoPink = Color(hex: 0xFFAAAA)       // --vivid-pink: buttons, accents
    static let parentodoPinkDark = Color(hex: 0xFFAAAA)    // same as vivid-pink in Figma
    static let parentodoBg = Color.white                    // screen backgrounds
    static let parentodoWarmBg = Color(red: 0.95, green: 0.93, blue: 0.91) // start screen bg
    static let parentodoCardBg = Color.white                // card backgrounds
    static let parentodoText = Color(hex: 0x616161)        // --dark-grey: primary text
    static let parentodoTextSecondary = Color(hex: 0x9E9E9E) // --grey: secondary text
    static let parentodoTextWarm = Color(hex: 0x7D6E6A)    // --warm-dark-grey: card text
    static let parentodoLighterGrey = Color(hex: 0xF7F7F7) // --lighter-grey: borders
    static let parentodoPinkButton = Color(hex: 0xFFAAAA)   // solid pink, not gradient

    // Hex initializer
    init(hex: UInt, alpha: Double = 1.0) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

// MARK: - Figma Font Helpers

extension Font {
    static func zenMaru(_ size: CGFloat) -> Font {
        .custom("ZenMaruGothic-Bold", size: size)
    }
    static func zenMaruRegular(_ size: CGFloat) -> Font {
        .custom("ZenMaruGothic-Regular", size: size)
    }
    static func zenMaruMedium(_ size: CGFloat) -> Font {
        .custom("ZenMaruGothic-Medium", size: size)
    }
}

// MARK: - Bottom Action Button (Single)

struct BottomActionButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: action) {
                Text(title)
                    .font(.zenMaru(16))            // Figma: H6 16px Bold
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)             // Figma: h-52
                    .background(Color.parentodoPink)
                    .clipShape(RoundedRectangle(cornerRadius: 30)) // Figma: rounded-30
            }
            .padding(.horizontal, 24)             // Figma: px-24
            .padding(.top, 20)                    // Figma: pt-20
            .padding(.bottom, 36)                 // Figma: pb-36
        }
        .background(Color.white)
    }
}

// MARK: - Dual Bottom Buttons (Back + Next)

struct DualBottomButtons: View {
    var backTitle: String = "Back"
    var nextTitle: String = "Next"
    var onBack: () -> Void
    var onNext: () -> Void

    var body: some View {
        HStack(spacing: 20) {                    // Figma: gap-20
            Button(action: onBack) {
                Text(backTitle)
                    .font(.zenMaru(16))           // Figma: H6 16px Bold
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)            // Figma: h-52
                    .background(Color.parentodoPink)
                    .clipShape(RoundedRectangle(cornerRadius: 30)) // Figma: rounded-30
            }

            Button(action: onNext) {
                Text(nextTitle)
                    .font(.zenMaru(16))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.parentodoPink)
                    .clipShape(RoundedRectangle(cornerRadius: 30))
            }
        }
        .padding(.horizontal, 24)             // Figma: px-24
        .padding(.top, 20)                    // Figma: pt-20
        .padding(.bottom, 36)                 // Figma: pb-36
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
