import Testing
@testable import Parentodo

@Suite("OnboardingState Additional")
struct OnboardingStateAdditionalTests {

    // MARK: - Step transitions

    @Test("step can be set to all values")
    @MainActor func allSteps() {
        let state = OnboardingState()
        let steps: [OnboardingState.OnboardingStep] = [
            .invitePrompt, .inviteCodeEntry, .childCount, .childProfile, .todoSetSelection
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

    // MARK: - selectedTodoSets operations

    @Test("selectedTodoSets can be added and removed")
    @MainActor func todoSetManipulation() {
        let state = OnboardingState()
        state.selectedTodoSets.insert("Birth Prep")
        state.selectedTodoSets.insert("Vaccinations")
        #expect(state.selectedTodoSets.count == 2)
        state.selectedTodoSets.remove("Birth Prep")
        #expect(state.selectedTodoSets.count == 1)
        #expect(state.selectedTodoSets.contains("Vaccinations"))
    }

    // MARK: - reset from different states

    @Test("reset from todoSetSelection returns to invitePrompt")
    @MainActor func resetFromTodoSelection() {
        let state = OnboardingState()
        state.step = .todoSetSelection
        state.selectedChildCount = 2
        state.isTwins = true
        state.children.append(Child(name: "A", birthday: "2024/01/01", gender: .male, avatarStyle: .baby))
        state.currentChildIndex = 1
        state.selectedTodoSets = ["Set A"]

        state.reset()

        #expect(state.step == .invitePrompt)
        #expect(state.selectedChildCount == 1)
        #expect(state.isTwins == false)
        #expect(state.children.isEmpty)
        #expect(state.currentChildIndex == 0)
        #expect(state.selectedTodoSets.isEmpty)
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
