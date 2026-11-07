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
