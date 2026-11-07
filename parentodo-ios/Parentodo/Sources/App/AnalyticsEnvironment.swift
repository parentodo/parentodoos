import SwiftUI

private struct AnalyticsKey: EnvironmentKey {
    static let defaultValue: AnalyticsTracking = NoopAnalyticsTracker()
}

extension EnvironmentValues {
    var analytics: AnalyticsTracking {
        get { self[AnalyticsKey.self] }
        set { self[AnalyticsKey.self] = newValue }
    }
}

extension AnalyticsScreen {

    init?(flow: AppState.AppFlow) {
        switch flow {
        case .splash: self = .splash
        case .start: self = .start
        case .login: self = .login
        case .tutorial: self = .tutorial
        case .att: self = .att
        case .onboarding, .main: return nil
        }
    }

    init(tab: MainTab) {
        switch tab {
        case .home: self = .tabHome
        case .contents: self = .tabContents
        case .status: self = .tabStatus
        case .setting: self = .tabSettings
        }
    }

    init(onboardingStep: OnboardingState.OnboardingStep) {
        switch onboardingStep {
        case .invitePrompt: self = .onboardingInvitePrompt
        case .inviteCodeEntry: self = .onboardingInviteCodeEntry
        case .childCount: self = .onboardingChildCount
        case .childProfile: self = .onboardingChildProfile
        case .guideSelection: self = .onboardingGuideSelection
        }
    }
}
