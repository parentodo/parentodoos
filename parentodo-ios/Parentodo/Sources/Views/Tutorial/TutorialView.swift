import SwiftUI

private struct TutorialPage {
    let title: String
    let description: String
    let icon: String
}

struct TutorialView: View {
    @Environment(AppState.self) private var appState
    @State private var currentPage = 0

    private let pages: [TutorialPage] = [
        TutorialPage(title: "はじめる前に\n使い方を少しだけ\n案内します", description: "", icon: "hand.wave.fill"),
        TutorialPage(title: "時間カテゴリで管理", description: "正確な日付がなくても\n「今週どこかで」のように\n登録できます", icon: "clock.fill"),
        TutorialPage(title: "自動リスケジュール", description: "期限が過ぎたタスクは\n自動で「リスケ」に\n移動します", icon: "arrow.uturn.forward"),
        TutorialPage(title: "家族で共有", description: "家族のメンバーに\n割り当てて進捗を\n追跡できます", icon: "person.2.fill")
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
