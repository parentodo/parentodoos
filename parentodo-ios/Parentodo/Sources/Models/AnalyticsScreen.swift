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
    case onboardingCompletion = "onboarding_completion"
    case onboardingSaving = "onboarding_saving"
    case sheetNewTodo = "sheet_new_todo"
    case sheetFilter = "sheet_filter"
    case sheetArchived = "sheet_archived"
    case sheetScheduleEdit = "sheet_schedule_edit"
    case sheetCompletionDate = "sheet_completion_date"
    case sheetTodoEdit = "sheet_todo_edit"
    case sheetChildBirthDateEdit = "sheet_child_birth_date_edit"
    case sheetGuideDetail = "sheet_guide_detail"
    case pushSettingsDebug = "push_settings_debug"
    case pushAccountDeletion = "push_account_deletion"
}
