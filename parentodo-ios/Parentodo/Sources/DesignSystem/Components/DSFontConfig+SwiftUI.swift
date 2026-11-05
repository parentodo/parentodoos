import SwiftUI

// The DTCG fontWeight integer maps onto the three bundled Zen Maru Gothic
// faces; weight 900 has no bundled file, so it renders Bold.
public extension DSFontConfig {
    var swiftUIFont: Font {
        .custom(Self.postScriptName(from: weight), size: size, relativeTo: .body)
    }

    static func postScriptName(from dtcg: Int) -> String {
        switch dtcg {
        case 500..<700: return "ZenMaruGothic-Medium"
        case 700...: return "ZenMaruGothic-Bold"
        default: return "ZenMaruGothic-Regular"
        }
    }

    static func swiftUIWeight(from dtcg: Int) -> Font.Weight {
        switch dtcg {
        case ...300: return .light
        case 400: return .regular
        case 500: return .medium
        case 600: return .semibold
        case 700: return .bold
        case 800: return .heavy
        case 900...: return .black
        default: return .regular
        }
    }
}

extension DSFontConfig: @unchecked Sendable {}
