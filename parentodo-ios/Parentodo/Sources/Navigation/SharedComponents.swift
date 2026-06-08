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

// MARK: - Design Tokens

enum Radius {
    static let capsuleButton: CGFloat = 30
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
    var identifier: String = "bottom-action-button"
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
            .accessibilityIdentifier(identifier)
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
    var backIdentifier: String = "dual-back"
    var nextIdentifier: String = "dual-next"
    var backDisabled: Bool = false
    var nextDisabled: Bool = false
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
                    .background(backDisabled ? Color.gray.opacity(0.5) : Color.parentodoPink)
                    .clipShape(RoundedRectangle(cornerRadius: 30)) // Figma: rounded-30
            }
            .disabled(backDisabled)
            .accessibilityIdentifier(backIdentifier)

            Button(action: onNext) {
                Text(nextTitle)
                    .font(.zenMaru(16))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(nextDisabled ? Color.gray.opacity(0.5) : Color.parentodoPink)
                    .clipShape(RoundedRectangle(cornerRadius: 30))
            }
            .disabled(nextDisabled)
            .accessibilityIdentifier(nextIdentifier)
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

// MARK: - Guide Image View (Photo with SF Symbol fallback)

struct GuideImageView: View {
    let guide: SampleGuide
    var size: CGFloat = 56

    var body: some View {
        if let assetName = guide.imageAssetName,
           let photo = ImageAsset(rawValue: assetName)?.image {
            photo
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            Image(systemName: guide.icon)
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
