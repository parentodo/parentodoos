import SwiftUI

struct TutorialView: View {
    @Environment(AppState.self) private var appState
    @State private var currentPage = 0

    private let pages: [(title: String, description: String, icon: String)] = [
        ("はじめる前に\n使い方を少しだけ\n案内します", "", "hand.wave.fill"),
        ("時間カテゴリで管理", "正確な日付がなくても\n「今週どこかで」のように\n登録できます", "clock.fill"),
        ("自動リスケジュール", "期限が過ぎたタスクは\n自動で「リスケ」に\n移動します", "arrow.uturn.forward"),
        ("家族で共有", "家族のメンバーに\n割り当てて進捗を\n追跡できます", "person.2.fill"),
    ]

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            VStack(spacing: 32) {
                Spacer()

                // Icon
                Image(systemName: pages[currentPage].icon)
                    .font(.system(size: 64))
                    .foregroundColor(.parentodoPinkDark)

                // Title
                Text(pages[currentPage].title)
                    .font(.system(size: 24, weight: .bold))
                    .multilineTextAlignment(.center)

                // Description
                if !pages[currentPage].description.isEmpty {
                    Text(pages[currentPage].description)
                        .font(.system(size: 16))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }

                Spacer()

                // Page indicator
                HStack(spacing: 8) {
                    ForEach(0..<pages.count, id: \.self) { index in
                        Circle()
                            .fill(index == currentPage ? Color.parentodoPinkDark : Color.gray.opacity(0.3))
                            .frame(width: 8, height: 8)
                    }
                }

                // Button
                BottomActionButton(title: currentPage < pages.count - 1 ? "次へ" : "はじめる") {
                    if currentPage < pages.count - 1 {
                        withAnimation { currentPage += 1 }
                    } else {
                        appState.currentFlow = .main
                    }
                }
            }
        }
    }
}
