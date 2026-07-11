import Testing
import Foundation
@testable import Parentodo

// MARK: - SettingViewModel Coverage Tests

@Suite("SettingViewModel Coverage")
struct SettingViewModelCoverageTests {

    @MainActor
    private func makeVM(uid: String? = "test-uid") -> SettingViewModel {
        let appState = AppState()
        appState.currentUserUID = uid
        let vm = SettingViewModel(
            authRepository: MockAuthRepository(),
            todoRepository: MockTodoRepository(),
            appState: appState
        )
        vm.configureInvite(
            userRepository: MockUserRepository(),
            familyRepository: MockFamilyRepository()
        )
        return vm
    }

    // MARK: - Initial State

    @Test("initial state has no errors and is not loading")
    @MainActor func initialState() {
        let vm = makeVM()
        #expect(vm.showLogoutConfirmation == false)
        #expect(vm.logoutError == nil)
        #expect(vm.isLoggingOut == false)
        #expect(vm.isCreatingInvite == false)
        #expect(vm.inviteURL == nil)
        #expect(vm.inviteError == nil)
    }

    // MARK: - performLogout

    @Test("performLogout clears state on success")
    @MainActor func performLogoutSuccess() async {
        let appState = AppState()
        appState.currentUserUID = "test-uid"
        appState.currentFlow = .main
        let vm = SettingViewModel(
            authRepository: MockAuthRepository(),
            todoRepository: MockTodoRepository(),
            appState: appState
        )
        vm.configureInvite(
            userRepository: MockUserRepository(),
            familyRepository: MockFamilyRepository()
        )

        await vm.requestLogoutConfirmation()
        await vm.performLogout()

        #expect(appState.currentFlow == .login)
        #expect(appState.currentUserUID == nil)
        #expect(appState.pendingMagicLinkURL == nil)
        #expect(vm.isLoggingOut == false)
        #expect(vm.logoutError == nil)
    }

    @Test("performLogout guards against double call")
    @MainActor func performLogoutGuard() async {
        let vm = makeVM()
        vm.isLoggingOut = true
        await vm.performLogout()
        // Should not have changed anything since guard triggered
        #expect(vm.isLoggingOut == true)
    }

    // MARK: - configureInvite

    @Test("configureInvite wires repositories for invite creation")
    @MainActor func configureInvite() async throws {
        let appState = AppState()
        appState.currentUserUID = "test-uid"
        let vm = SettingViewModel(authRepository: MockAuthRepository(), appState: appState)
        let userRepo = MockUserRepository()
        let familyRepo = MockFamilyRepository()
        vm.configureInvite(userRepository: userRepo, familyRepository: familyRepo)

        vm.createAndShareInvite()
        while vm.isCreatingInvite {
            try await Task.sleep(nanoseconds: 1_000_000)
        }

        #expect(familyRepo.createInviteCalled)
        #expect(vm.inviteError == nil)
        #expect(vm.inviteURL?.contains("mock-invite-token") == true)
    }

    // MARK: - createAndShareInvite

    @Test("createAndShareInvite does nothing without UID")
    @MainActor func createInviteNoUID() {
        let vm = makeVM(uid: nil)
        vm.createAndShareInvite()
        #expect(vm.isCreatingInvite == false)
    }

    @Test("createAndShareInvite does nothing when already creating")
    @MainActor func createInviteGuard() {
        let vm = makeVM()
        vm.isCreatingInvite = true
        vm.createAndShareInvite()
        // Should remain true (not reset)
        #expect(vm.isCreatingInvite == true)
    }

    @Test("createAndShareInvite sets isCreatingInvite")
    @MainActor func createInviteStartsLoading() {
        let vm = makeVM()
        vm.createAndShareInvite()
        #expect(vm.isCreatingInvite == true)
    }
}
