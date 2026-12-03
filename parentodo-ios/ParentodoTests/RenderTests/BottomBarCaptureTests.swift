import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Captures every screen that pins a shared bottom bar (DualBottomButtons, OnboardingBottomBar)
// through ScreenCapture, so the bar's distance from the home indicator shows. PNGs go to
// $DS_CAPTURE_OUT/bottom-bar/.

@Suite("Bottom bar capture", .serialized, .enabled(if: ScreenCapture.isRequested))
@MainActor
struct BottomBarCaptureTests {
    private func capture<V: View>(_ view: V, name: String) throws {
        try ScreenCapture.capture(view, as: "bottom-bar/\(name)")
    }

    private func onboarding(children: Int) -> OnboardingState {
        let state = OnboardingState()
        state.selectChildCount(children, isTwins: false)
        state.prepareChildDrafts()
        return state
    }

    private func guideState(selected: Bool) -> OnboardingState {
        let state = onboarding(children: 1)
        state.children = [Child(name: "ハル", birthday: "2024/01/15", gender: .male, avatarStyle: .baby)]
        if selected {
            state.selectedGuides = Set(GuideLoader.loadAll().prefix(1).map(\.id))
        }
        return state
    }

    private var scheduleTodo: Todo {
        Todo(
            id: "capture-todo", guideId: "g1", title: "予防接種",
            scheduleRule: nil, sortOrder: 1,
            windowStart: "2026-06-01", windowEnd: "2026-06-07",
            precision: .week, dueAt: nil, memo: nil,
            status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
    }

    @Test("child count, nothing chosen and chosen")
    func childCount() throws {
        try capture(
            ChildCountView(state: OnboardingState(), parentName: .constant(""), onBack: {}),
            name: "child_count_disabled"
        )
        try capture(
            ChildCountView(state: onboarding(children: 1), parentName: .constant(""), onBack: {}),
            name: "child_count"
        )
    }

    @Test("child profile")
    func childProfile() throws {
        try capture(ChildProfileView(state: onboarding(children: 1), onBack: {}), name: "child_profile")
    }

    @Test("Guide selection, nothing chosen and chosen")
    func guideSelection() throws {
        try capture(
            GuideSelectionView(
                state: guideState(selected: false),
                guides: FamilyDataStore().guides,
                onBack: {},
                onComplete: {}
            ),
            name: "guide_selection_disabled"
        )
        try capture(
            GuideSelectionView(
                state: guideState(selected: true),
                guides: FamilyDataStore().guides,
                onBack: {},
                onComplete: {}
            ),
            name: "guide_selection"
        )
    }

    @Test("invite code")
    @MainActor func inviteCode() throws {
        let service = FamilyOnboardingService(
            familyRepository: MockFamilyRepository(),
            userRepository: MockUserRepository(),
            store: FamilyDataStore(todoRepo: MockTodoRepository())
        )
        let view = InviteCodeEntryView(service: service, onResolved: { _ in }, onBack: {})
        try capture(view, name: "invite_code")
    }

    @Test("completion")
    func completion() throws {
        let view = OnboardingCompletionView(childCount: 1, guideCount: 1, joinedFamily: false, onContinue: {})
        try capture(view, name: "completion")
    }

    @Test("tutorial")
    func tutorial() throws {
        try capture(TutorialView(), name: "tutorial")
    }

    @Test("new Todo sheet, Save disabled")
    func newEdit() throws {
        try capture(NewEditView(store: FamilyDataStore()), name: "new_edit")
    }

    @Test("schedule edit")
    func scheduleEdit() throws {
        let viewModel = ScheduleEditViewModel(todo: scheduleTodo, store: FamilyDataStore())
        try capture(ScheduleEditSheet(viewModel: viewModel), name: "schedule_edit")
    }
}
