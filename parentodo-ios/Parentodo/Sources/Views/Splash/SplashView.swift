import SwiftUI

struct SplashView: View {
    @Environment(AppState.self) private var appState
    @State private var opacity: Double = 0

    // Figma 1:4041: each page is 59x73, outlined at stroke 8 (1:4044), and the book sits 28 above center.
    private let pageSize = CGSize(width: 59, height: 73)
    private let bookStroke = StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
    private let bookPink = DSColor.fillPrimary

    var body: some View {
        ZStack {
            DSColor.surfacePage.ignoresSafeArea()

            HStack(spacing: 0) {
                ZStack {
                    BookPageShape(isLeft: true)
                        .stroke(bookPink, style: bookStroke)
                    Text("父")
                        .dsText(.displayBrand, ink: .brand)
                }
                .frame(width: pageSize.width, height: pageSize.height)

                ZStack {
                    BookPageShape(isLeft: false)
                        .stroke(bookPink, style: bookStroke)
                    Text("母")
                        .dsText(.displayBrandLarge, ink: .brand)
                }
                .frame(width: pageSize.width, height: pageSize.height)
            }
            // Fade the book as one layer so the two pages' spine strokes do not darken where they overlap.
            .compositingGroup()
            .opacity(opacity)
            .offset(y: -DSSpacing.space28)
        }
        .task {
            withAnimation(.easeIn(duration: 0.8)) {
                opacity = 1.0
            }
            do {
                try await Task.sleep(for: .seconds(2))
            } catch { return }
            appState.currentFlow = .start
        }
    }
}

// MARK: - Book Page Shape

/// One page of the open book (Figma Vector 11/12): top and bottom edges bow upward between the
/// straight outer edge and the spine.
struct BookPageShape: Shape {
    let isLeft: Bool

    func path(in rect: CGRect) -> Path {
        let bow = rect.height * 0.1
        let outerX = isLeft ? rect.minX : rect.maxX
        let spineX = isLeft ? rect.maxX : rect.minX
        var path = Path()
        path.move(to: CGPoint(x: spineX, y: rect.minY + bow))
        path.addQuadCurve(
            to: CGPoint(x: outerX, y: rect.minY + bow),
            control: CGPoint(x: rect.midX, y: rect.minY - bow)
        )
        path.addLine(to: CGPoint(x: outerX, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: spineX, y: rect.maxY),
            control: CGPoint(x: rect.midX, y: rect.maxY - bow * 2)
        )
        path.closeSubpath()
        return path
    }
}
