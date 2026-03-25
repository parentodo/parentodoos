import SwiftUI

// MARK: - App Navigation State

@Observable @MainActor
final class AppState {
    var currentFlow: AppFlow = .splash
    var currentUserUID: String?
    var pendingMagicLinkURL: URL?

    enum AppFlow {
        case splash
        case start
        case login
        case onboarding
        case tutorial
        case att
        case main
    }
}

// MARK: - Onboarding State

@Observable @MainActor
final class OnboardingState {
    var step: OnboardingStep = .childCount
    var selectedChildCount: Int = 1
    var isTwins: Bool = false
    var children: [Child] = []
    var currentChildIndex: Int = 0
    var selectedTodoSets: Set<String> = []

    enum OnboardingStep {
        case childCount
        case childProfile
        case todoSetSelection
    }

    var totalChildrenToRegister: Int {
        isTwins ? 2 : selectedChildCount
    }

    var currentChildLabel: String {
        let count = totalChildrenToRegister
        if count == 1 {
            return "子供のプロフィール"
        }
        switch currentChildIndex {
        case 0: return "下の子のプロフィール"
        case 1 where count == 2: return "上の子のプロフィール"
        case 1: return "真ん中の子のプロフィール"
        case 2: return "上の子のプロフィール"
        default: return "子供のプロフィール"
        }
    }

    func reset() {
        step = .childCount
        selectedChildCount = 1
        isTwins = false
        children = []
        currentChildIndex = 0
        selectedTodoSets = []
    }
}

// MARK: - Main Tab

enum MainTab: Int, CaseIterable {
    case home = 0
    case contents
    case status
    case setting

    var title: String {
        switch self {
        case .home: return "ホーム"
        case .contents: return "コンテンツ"
        case .status: return "ステータス"
        case .setting: return "設定"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .contents: return "doc.text.fill"
        case .status: return "chart.bar.fill"
        case .setting: return "gearshape.fill"
        }
    }
}
