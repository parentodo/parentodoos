import Testing
@testable import Parentodo

@Suite("OnboardingState Additional")
struct OnboardingStateAdditionalTests {

    // MARK: - Step transitions

    @Test("step can be set to all values")
    @MainActor func allSteps() {
        let state = OnboardingState()
        let steps: [OnboardingState.OnboardingStep] = [
            .invitePrompt, .inviteCodeEntry, .childCount, .childProfile, .guideSelection
        ]
        for step in steps {
            state.step = step
            #expect(state.step == step)
        }
    }

    // MARK: - totalChildrenToRegister edge cases

    @Test("totalChildrenToRegister with 3 children no twins")
    @MainActor func threeChildrenNoTwins() {
        let state = OnboardingState()
        state.selectedChildCount = 3
        state.isTwins = false
        #expect(state.totalChildrenToRegister == 3)
    }

    @Test("totalChildrenToRegister with twins always returns 2")
    @MainActor func twinsAlwaysTwo() {
        let state = OnboardingState()
        state.isTwins = true
        state.selectedChildCount = 3
        #expect(state.totalChildrenToRegister == 2)
        state.selectedChildCount = 1
        #expect(state.totalChildrenToRegister == 2)
    }

    // MARK: - currentChildLabel edge cases

    @Test("currentChildLabel for index beyond expected returns default")
    @MainActor func labelBeyondRange() {
        let state = OnboardingState()
        state.selectedChildCount = 3
        state.currentChildIndex = 5
        #expect(state.currentChildLabel == "Child's Profile")
    }

    @Test("currentChildLabel for twins shows youngest/oldest")
    @MainActor func labelForTwins() {
        let state = OnboardingState()
        state.isTwins = true
        state.currentChildIndex = 0
        #expect(state.currentChildLabel == "Youngest Child's Profile")
        state.currentChildIndex = 1
        #expect(state.currentChildLabel == "Oldest Child's Profile")
    }

    // MARK: - Children array operations

    @Test("children can be appended and counted")
    @MainActor func childrenManipulation() {
        let state = OnboardingState()
        #expect(state.children.isEmpty)
        state.children.append(Child(name: "A", birthday: "2024/01/01", gender: .male, avatarStyle: .baby))
        #expect(state.children.count == 1)
        state.children.append(Child(name: "B", birthday: "2024/02/01", gender: .female, avatarStyle: .toddlerGirl))
        #expect(state.children.count == 2)
    }

    // MARK: - selectedGuides operations

    @Test("selectedGuides can be added and removed")
    @MainActor func guideManipulation() {
        let state = OnboardingState()
        state.selectedGuides.insert("Birth Prep")
        state.selectedGuides.insert("Vaccinations")
        #expect(state.selectedGuides.count == 2)
        state.selectedGuides.remove("Birth Prep")
        #expect(state.selectedGuides.count == 1)
        #expect(state.selectedGuides.contains("Vaccinations"))
    }

    @Test("keepOnlyGuides removes selections that no longer apply")
    @MainActor func keepOnlyApplicableGuides() {
        let state = OnboardingState()
        state.selectedGuides = ["born-guide", "expecting-guide"]

        state.keepOnlyGuides(withIDs: ["born-guide"])

        #expect(state.selectedGuides == Set(["born-guide"]))
    }

    @Test("child count selection is explicit and prepares draft slots")
    @MainActor func childCountSelectionPreparesDrafts() {
        let state = OnboardingState()

        #expect(state.hasSelectedChildCount == false)
        state.selectChildCount(4, isTwins: false)

        #expect(state.hasSelectedChildCount)
        #expect(state.totalChildrenToRegister == 4)
        #expect(state.childDrafts.count == 4)
    }

    @Test("child profile draft validates required fields and date policy")
    func childProfileDraftValidation() {
        let referenceDate = Date(timeIntervalSince1970: 1_735_689_600)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let fixedCalendar = utc
        let clock = AppClock(now: { referenceDate }, calendar: { fixedCalendar })
        var draft = ChildProfileDraft()
        #expect(draft.validation(clock: clock) == .nameRequired)

        draft.name = "  Avery  "
        #expect(draft.validation(clock: clock) == .dateRequired)

        draft.birthDate = referenceDate.addingTimeInterval(86_400)
        #expect(draft.validation(clock: clock) == .birthDateInFuture)

        draft.isBorn = false
        draft.birthDate = referenceDate.addingTimeInterval(-86_400)
        #expect(draft.validation(clock: clock) == .dueDateInPast)

        draft.birthDate = referenceDate.addingTimeInterval(86_400)
        #expect(draft.validation(clock: clock) == nil)
    }

    // MARK: - reset from different states

    @Test("reset from guideSelection returns to invitePrompt")
    @MainActor func resetFromTodoSelection() {
        let state = OnboardingState()
        state.step = .guideSelection
        state.selectedChildCount = 2
        state.isTwins = true
        state.children.append(Child(name: "A", birthday: "2024/01/01", gender: .male, avatarStyle: .baby))
        state.currentChildIndex = 1
        state.selectedGuides = ["Set A"]

        state.reset()

        #expect(state.step == .invitePrompt)
        #expect(state.selectedChildCount == 1)
        #expect(state.isTwins == false)
        #expect(state.children.isEmpty)
        #expect(state.currentChildIndex == 0)
        #expect(state.selectedGuides.isEmpty)
    }

    @Test("reset from inviteCodeEntry")
    @MainActor func resetFromInviteCodeEntry() {
        let state = OnboardingState()
        state.step = .inviteCodeEntry
        state.reset()
        #expect(state.step == .invitePrompt)
    }
}

// MARK: - AppState pendingInviteToken Tests

@Suite("AppState pendingInviteToken")
struct AppStatePendingInviteTokenTests {

    @Test("pendingInviteToken starts nil")
    @MainActor func initialNil() {
        let state = AppState()
        #expect(state.pendingInviteToken == nil)
    }

    @Test("pendingInviteToken can be set and read")
    @MainActor func setAndRead() {
        let state = AppState()
        state.pendingInviteToken = "test-token"
        #expect(state.pendingInviteToken == "test-token")
    }

    @Test("pendingInviteToken can be cleared")
    @MainActor func clear() {
        let state = AppState()
        state.pendingInviteToken = "test-token"
        state.pendingInviteToken = nil
        #expect(state.pendingInviteToken == nil)
    }
}
