import Foundation
import SwiftUI
import Testing
@testable import Parentodo

// Lane B onboarding screens (child count, child profile, invite) through ScreenCapture with fixed
// fixture data. PNGs go to $DS_CAPTURE_OUT/onboarding/. Numbering follows baseline §6 Lane B.

@Suite("Onboarding screen capture", .serialized, .enabled(if: ScreenCapture.isRequested))
@MainActor
struct OnboardingScreenCaptureTests {
    private func capture<V: View>(_ view: V, name: String) throws {
        try ScreenCapture.capture(view, as: "onboarding/\(name)")
    }

    private static let birthDate = Calendar(identifier: .gregorian)
        .date(from: DateComponents(year: 2025, month: 5, day: 10)) ?? Date()

    private func childCount(_ count: Int?, twins: Bool = false) -> OnboardingState {
        let state = OnboardingState()
        if let count {
            state.selectChildCount(count, isTwins: twins)
        }
        return state
    }

    private func profile(children: Int, index: Int, draft: ChildProfileDraft? = nil) -> OnboardingState {
        let state = childCount(children)
        state.prepareChildDrafts()
        state.currentChildIndex = index
        if let draft {
            state.updateDraft(draft, at: index)
        }
        return state
    }

    private func captureCount(_ state: OnboardingState, name: String, parentName: String = "", invited: Bool = false)
        throws {
        let view = ChildCountView(state: state, parentName: .constant(parentName), onBack: {}, isInvited: invited)
        try capture(view, name: name)
    }

    private func captureProfile(_ state: OnboardingState, name: String) throws {
        try capture(ChildProfileView(state: state, onBack: {}, onComplete: {}), name: name)
    }

    @Test("child count: first open, twins, three or more, invited with a name")
    func childCountScreens() throws {
        try captureCount(childCount(nil), name: "03_child_count")
        try captureCount(childCount(2, twins: true), name: "03_child_count_twins")
        try captureCount(childCount(3), name: "03_child_count_more")
        try captureCount(childCount(1), name: "03_child_count_invited_name", parentName: "はるか", invited: true)
    }

    @Test("child profile: only, youngest, middle, oldest")
    func childProfileScreens() throws {
        try captureProfile(profile(children: 1, index: 0), name: "04_child_profile")
        try captureProfile(profile(children: 2, index: 0), name: "04_child_profile_youngest")
        try captureProfile(profile(children: 3, index: 1), name: "08_child_profile_middle")
        try captureProfile(profile(children: 3, index: 2), name: "09_child_profile_oldest")
    }

    @Test("child profile: filled, validation error, date sheet")
    func childProfileStates() throws {
        let filled = ChildProfileDraft(name: "ハル", birthDate: Self.birthDate, gender: .male, isBorn: true)
        try captureProfile(profile(children: 1, index: 0, draft: filled), name: "04_child_profile_filled")

        var invalid = ChildProfileView(state: profile(children: 1, index: 0), onBack: {}, onComplete: {})
        invalid.attemptedSubmit = true
        try capture(invalid, name: "04_child_profile_error")

        var sheet = ChildProfileView(
            state: profile(children: 1, index: 0, draft: filled), onBack: {}, onComplete: {}
        )
        sheet.datePickerValue = Self.birthDate
        try capture(sheet.datePickerSheet, name: "x_child_date_sheet")
    }

    @Test("invite prompt and code entry")
    @MainActor func inviteScreens() throws {
        try capture(InvitePromptView(onYes: {}, onNo: {}), name: "x_invite_prompt")
        let service = FamilyOnboardingService(
            familyRepository: MockFamilyRepository(),
            userRepository: MockUserRepository(),
            store: FamilyDataStore(todoRepo: MockTodoRepository())
        )
        try capture(
            InviteCodeEntryView(service: service, onResolved: { _ in }, onBack: {}),
            name: "x_invite_code"
        )
    }

    @Test("dialogs: join error with and without retry, root invite error and notice")
    func dialogs() throws {
        let message = "家族に参加できませんでした。通信状況を確認して、もう一度お試しください。"
        let retryable = OnboardingFlowView.joinErrorModal(message: message, retryable: true, dismiss: {}, retry: {})
        let final = OnboardingFlowView.joinErrorModal(message: message, retryable: false, dismiss: {}, retry: {})
        try capture(Color.white.dsModal(retryable), name: "x_join_error_retry")
        try capture(Color.white.dsModal(final), name: "x_join_error")
        let rootError = RootView.inviteErrorModal(message: message, dismiss: {})
        let rootNotice = RootView.inviteNoticeModal(message: message, dismiss: {})
        try capture(Color.white.dsModal(rootError), name: "x_root_invite_error")
        try capture(Color.white.dsModal(rootNotice), name: "x_root_invite_notice")
    }
}
