enum AnalyticsScreen: String, CaseIterable, Sendable {
    case splash
    case start
    case login
    case tutorial
    case att
    case tabHome = "tab_home"
    case tabContents = "tab_contents"
    case tabStatus = "tab_status"
    case tabSettings = "tab_settings"
    case onboardingInvitePrompt = "onboarding_invite_prompt"
    case onboardingInviteCodeEntry = "onboarding_invite_code_entry"
    case onboardingChildCount = "onboarding_child_count"
    case onboardingChildProfile = "onboarding_child_profile"
    case onboardingGuideSelection = "onboarding_guide_selection"
}
