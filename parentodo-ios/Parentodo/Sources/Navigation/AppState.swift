import SwiftUI

// MARK: - App Navigation State

@Observable @MainActor
final class AppState {
    var currentFlow: AppFlow = .splash
    var currentUserUID: String?
    var pendingMagicLinkURL: URL?
    var pendingInviteToken: String?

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
    var selectedGuides: Set<String> = []

    enum OnboardingStep {
        case invitePrompt
        case inviteCodeEntry
        case childCount
        case childProfile
        case guideSelection
    }

    var totalChildrenToRegister: Int {
        isTwins ? 2 : selectedChildCount
    }

    var currentChildLabel: String {
        let count = totalChildrenToRegister
        if count == 1 {
            return "Child's Profile"
        }
        switch currentChildIndex {
        case 0: return "Youngest Child's Profile"
        case 1 where count == 2: return "Oldest Child's Profile"
        case 1: return "Middle Child's Profile"
        case 2: return "Oldest Child's Profile"
        default: return "Child's Profile"
        }
    }

    var selectedCountLabel: String {
        let count = selectedGuides.count
        if count > 0 {
            return "Next (\(count))"
        }
        return "Next"
    }

    func reset() {
        step = .invitePrompt
        selectedChildCount = 1
        isTwins = false
        children = []
        currentChildIndex = 0
        selectedGuides = []
    }
}

// MARK: - Main Tab

enum MainTab: Int, CaseIterable {
    case home = 0
    case contents
    case activity
    case status
    case setting

    var title: String {
        switch self {
        case .home: return "Home"
        case .contents: return "Contents"
        case .activity: return "Activity"
        case .status: return "Status"
        case .setting: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .contents: return "doc.text.fill"
        case .activity: return "clock.arrow.circlepath"
        case .status: return "chart.bar.fill"
        case .setting: return "gearshape.fill"
        }
    }
}
