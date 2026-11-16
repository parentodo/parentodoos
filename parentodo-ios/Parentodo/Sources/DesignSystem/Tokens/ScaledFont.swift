import SwiftUI

struct ScaledSystemFontModifier: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var scaledSize: CGFloat = 16
    private let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight) {
        _scaledSize = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: scaledSize, weight: weight))
    }
}

extension View {
    func symbolFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(ScaledSystemFontModifier(size: size, weight: weight))
    }
}

extension Font {
    static func zenMaru(
        _ role: DSFontConfig,
        relativeTo textStyle: Font.TextStyle = .body
    ) -> Font {
        .custom(DSFontConfig.postScriptName(from: role.weight), size: role.size, relativeTo: textStyle)
    }
}
