import SwiftUI

struct SplashView: View {
    @Environment(AppState.self) private var appState
    @State private var opacity: Double = 0

    private let pageSize = CGSize(width: 59, height: 73)
    private let bookPink = DSColor.fillPrimary

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            HStack(spacing: 0) {
                ZStack {
                    BookPageShape(isLeft: true)
                        .stroke(bookPink, lineWidth: 6)
                    Text("父")
                        .font(.zenMaru(DSFont.displayBrand, relativeTo: .largeTitle))
                        .foregroundColor(bookPink)
                }
                .frame(width: pageSize.width, height: pageSize.height)

                ZStack {
                    BookPageShape(isLeft: false)
                        .stroke(bookPink, lineWidth: 6)
                    Text("母")
                        .font(.zenMaru(DSFont.displayBrandLarge, relativeTo: .largeTitle))
                        .foregroundColor(bookPink)
                }
                .frame(width: pageSize.width, height: pageSize.height)
            }
            .opacity(opacity)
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

struct BookPageShape: Shape {
    let isLeft: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if isLeft {
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX + 8, y: rect.minY))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX, y: rect.minY + 8),
                control: CGPoint(x: rect.minX, y: rect.minY)
            )
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - 8))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + 8, y: rect.maxY),
                control: CGPoint(x: rect.minX, y: rect.maxY)
            )
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX, y: rect.minY),
                control: CGPoint(x: rect.maxX - 10, y: rect.midY)
            )
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - 8, y: rect.minY))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX, y: rect.minY + 8),
                control: CGPoint(x: rect.maxX, y: rect.minY)
            )
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 8))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX - 8, y: rect.maxY),
                control: CGPoint(x: rect.maxX, y: rect.maxY)
            )
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX, y: rect.minY),
                control: CGPoint(x: rect.minX + 10, y: rect.midY)
            )
        }
        return path
    }
}
