import Testing
@testable import Parentodo

@Suite("AnalyticsScreenMapping")
struct AnalyticsScreenMappingTests {

    @Test("every AppFlow case maps to its screen, containers map to nil")
    @MainActor func flowMapping() {
        #expect(AnalyticsScreen(flow: .splash) == .splash)
        #expect(AnalyticsScreen(flow: .start) == .start)
        #expect(AnalyticsScreen(flow: .login) == .login)
        #expect(AnalyticsScreen(flow: .tutorial) == .tutorial)
        #expect(AnalyticsScreen(flow: .att) == .att)
        #expect(AnalyticsScreen(flow: .onboarding) == nil)
        #expect(AnalyticsScreen(flow: .main) == nil)
    }

    @Test("every MainTab case maps to its tab screen")
    @MainActor func tabMapping() {
        for tab in MainTab.allCases {
            let screen = AnalyticsScreen(tab: tab)
            #expect(screen.rawValue.hasPrefix("tab_"), "\(screen.rawValue) for \(tab)")
        }
        #expect(AnalyticsScreen(tab: .home) == .tabHome)
        #expect(AnalyticsScreen(tab: .contents) == .tabContents)
        #expect(AnalyticsScreen(tab: .status) == .tabStatus)
        #expect(AnalyticsScreen(tab: .setting) == .tabSettings)
    }

    @Test("every OnboardingStep case maps to its onboarding screen")
    @MainActor func onboardingMapping() {
        let steps: [OnboardingState.OnboardingStep] = [
            .invitePrompt, .inviteCodeEntry, .childCount, .childProfile, .guideSelection
        ]
        for step in steps {
            let screen = AnalyticsScreen(onboardingStep: step)
            #expect(screen.rawValue.hasPrefix("onboarding_"), "\(screen.rawValue) for \(step)")
        }
        #expect(AnalyticsScreen(onboardingStep: .invitePrompt) == .onboardingInvitePrompt)
        #expect(AnalyticsScreen(onboardingStep: .inviteCodeEntry) == .onboardingInviteCodeEntry)
        #expect(AnalyticsScreen(onboardingStep: .childCount) == .onboardingChildCount)
        #expect(AnalyticsScreen(onboardingStep: .childProfile) == .onboardingChildProfile)
        #expect(AnalyticsScreen(onboardingStep: .guideSelection) == .onboardingGuideSelection)
    }

    @Test("screen set is exactly the tracked screens")
    func screenCount() {
        #expect(AnalyticsScreen.allCases.count == 14)
    }

    @Test("raw values are unique")
    func rawValuesUnique() {
        let rawValues = AnalyticsScreen.allCases.map(\.rawValue)
        #expect(Set(rawValues).count == rawValues.count)
    }
}
