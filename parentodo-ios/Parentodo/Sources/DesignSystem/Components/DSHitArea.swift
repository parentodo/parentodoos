import SwiftUI

// A tappable control keeps the size Figma draws and grows only its hit area, centered, to
// `DSHitArea.minimum` on each axis. A side already that large is left alone.

struct DSMinimumHitShape: Shape {
    func path(in rect: CGRect) -> Path {
        let width = max(rect.width, DSHitArea.minimum)
        let height = max(rect.height, DSHitArea.minimum)
        return Path(CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height))
    }
}

extension View {
    /// Hit-tests as a rectangle at least `DSHitArea.minimum` wide and tall around this view.
    /// Layout size is unchanged.
    func dsMinimumHitArea() -> some View {
        contentShape(DSMinimumHitShape())
    }
}
