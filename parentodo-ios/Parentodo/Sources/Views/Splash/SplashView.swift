import SwiftUI

struct SplashView: View {
    @Environment(AppState.self) private var appState
    @State private var opacity: Double = 0

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            // Book icon with 父母 - filled style matching Figma
            HStack(spacing: 2) {
                ZStack {
                    BookPageShape(isLeft: true)
                        .fill(Color.parentodoPink.opacity(0.5))
                    BookPageShape(isLeft: true)
                        .stroke(Color.parentodoPink, lineWidth: 2)
                    Text("P")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundColor(.parentodoPink)
                        .offset(x: -2)
                }
                .frame(width: 50, height: 62)

                ZStack {
                    BookPageShape(isLeft: false)
                        .fill(Color.parentodoPink.opacity(0.5))
                    BookPageShape(isLeft: false)
                        .stroke(Color.parentodoPink, lineWidth: 2)
                    Text("T")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundColor(.parentodoPink)
                        .offset(x: 2)
                }
                .frame(width: 50, height: 62)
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
