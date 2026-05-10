import SwiftUI

// Concurrency conformance for the auto-generated DSFontConfig.
// All stored properties are value types (String + CGFloat + Int), so the
// struct is trivially safe — but Swift 6 forbids non-`@unchecked` retroactive
// conformance from a different file, and the Phase 9 iOS exporter does not
// emit `: Sendable` on the struct declaration today.
// TODO(phase-9): teach `ds export --target ios` to emit `: Sendable`, then
// drop this extension on the next regen.
extension DSFontConfig: @unchecked Sendable {}

// Bridges the auto-generated DSFontConfig (in Tokens/DSFont.swift) to SwiftUI's
// Font primitive. Until custom font families are bundled with the app, families
// fall back to the system font; size and weight are honored.
public extension DSFontConfig {
    var swiftUIFont: Font {
        .system(size: size, weight: Self.swiftUIWeight(from: weight))
    }

    /// Maps a DTCG fontWeight integer (100..900) to SwiftUI's Font.Weight.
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
