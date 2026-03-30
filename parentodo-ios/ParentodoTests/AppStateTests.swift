import Testing
@testable import Parentodo

// MARK: - AppState Tests

@Suite("AppState")
struct AppStateTests {

    @Test("initial flow is splash")
    @MainActor func initialFlow() {
        let state = AppState()
        #expect(state.currentFlow == .splash)
    }

    @Test("currentUserUID starts nil")
    @MainActor func initialUserNil() {
        let state = AppState()
        #expect(state.currentUserUID == nil)
    }

    @Test("flow can transition to all values")
    @MainActor func flowTransitions() {
        let state = AppState()
        let flows: [AppState.AppFlow] = [.splash, .start, .login, .onboarding, .tutorial, .att, .main]
        for flow in flows {
            state.currentFlow = flow
            #expect(state.currentFlow == flow)
        }
    }
}

// MARK: - OnboardingState Tests

@Suite("OnboardingState")
struct OnboardingStateTests {

    @Test("initial state")
    @MainActor func initialState() {
        let state = OnboardingState()
        #expect(state.step == .childCount)
        #expect(state.selectedChildCount == 1)
        #expect(state.isTwins == false)
        #expect(state.children.isEmpty)
        #expect(state.currentChildIndex == 0)
        #expect(state.selectedTodoSets.isEmpty)
    }

    @Test("totalChildrenToRegister without twins")
    @MainActor func totalChildrenNoTwins() {
        let state = OnboardingState()
        state.selectedChildCount = 3
        #expect(state.totalChildrenToRegister == 3)
    }

    @Test("totalChildrenToRegister with twins overrides to 2")
    @MainActor func totalChildrenTwins() {
        let state = OnboardingState()
        state.isTwins = true
        state.selectedChildCount = 1
        #expect(state.totalChildrenToRegister == 2)
    }

    @Test("currentChildLabel for single child")
    @MainActor func labelSingleChild() {
        let state = OnboardingState()
        state.selectedChildCount = 1
        state.currentChildIndex = 0
        #expect(state.currentChildLabel == "Child's Profile")
    }

    @Test("currentChildLabel for two children")
    @MainActor func labelTwoChildren() {
        let state = OnboardingState()
        state.selectedChildCount = 2
        state.currentChildIndex = 0
        #expect(state.currentChildLabel == "Youngest Child's Profile")
        state.currentChildIndex = 1
        #expect(state.currentChildLabel == "Oldest Child's Profile")
    }

    @Test("currentChildLabel for three children")
    @MainActor func labelThreeChildren() {
        let state = OnboardingState()
        state.selectedChildCount = 3
        state.currentChildIndex = 0
        #expect(state.currentChildLabel == "Youngest Child's Profile")
        state.currentChildIndex = 1
        #expect(state.currentChildLabel == "Middle Child's Profile")
        state.currentChildIndex = 2
        #expect(state.currentChildLabel == "Oldest Child's Profile")
    }

    @Test("reset clears all state")
    @MainActor func resetState() {
        let state = OnboardingState()
        state.selectedChildCount = 3
        state.isTwins = true
        state.currentChildIndex = 2
        state.selectedTodoSets = ["A", "B"]
        state.step = .todoSetSelection

        state.reset()

        #expect(state.step == .invitePrompt)
        #expect(state.selectedChildCount == 1)
        #expect(state.isTwins == false)
        #expect(state.children.isEmpty)
        #expect(state.currentChildIndex == 0)
        #expect(state.selectedTodoSets.isEmpty)
    }
}

// MARK: - AppState Additional Tests

@Suite("AppState Additional")
struct AppStateAdditionalTests {

    @Test("pendingMagicLinkURL starts nil")
    @MainActor func pendingMagicLinkNil() {
        let state = AppState()
        #expect(state.pendingMagicLinkURL == nil)
    }

    @Test("pendingMagicLinkURL can be set and read")
    @MainActor func pendingMagicLinkSet() {
        let state = AppState()
        let url = URL(string: "https://example.com/magic-link")!
        state.pendingMagicLinkURL = url
        #expect(state.pendingMagicLinkURL == url)
    }

    @Test("currentUserUID can be set and read")
    @MainActor func currentUserUID() {
        let state = AppState()
        state.currentUserUID = "test-uid-123"
        #expect(state.currentUserUID == "test-uid-123")
    }
}
