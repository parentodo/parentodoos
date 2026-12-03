import Testing
import Foundation
@testable import Parentodo

// MARK: - SettingViewModel Coverage Tests

@Suite("SettingViewModel Coverage")
struct SettingViewModelCoverageTests {

    @MainActor
    private func makeVM(uid: String? = "test-uid", familyId: String? = "family-1") -> SettingViewModel {
        let appState = AppState()
        appState.currentUserUID = uid
        let store = FamilyDataStore(familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        store.familyId = familyId
        return SettingViewModel(
            session: MockSession(auth: MockAuthRepository()),
            store: store,
            appState: appState
        )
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
        let store = FamilyDataStore(familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        store.familyId = "family-1"
        let vm = SettingViewModel(
            session: MockSession(auth: MockAuthRepository()),
            store: store,
            appState: appState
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

    @Test("createAndShareInvite shares the link the store creates for its family")
    @MainActor func configureInvite() async throws {
        let appState = AppState()
        appState.currentUserUID = "test-uid"
        let familyRepo = MockFamilyRepository()
        let store = FamilyDataStore(familyRepo: familyRepo, userRepo: MockUserRepository())
        store.familyId = "family-1"
        let vm = SettingViewModel(
            session: MockSession(auth: MockAuthRepository()),
            store: store,
            appState: appState
        )

        vm.createAndShareInvite()
        while vm.isCreatingInvite {
            await Task.yield()
        }

        #expect(familyRepo.createInviteCalled)
        #expect(familyRepo.capturedInviteFamilyId == "family-1")
        #expect(familyRepo.capturedInviteUserId == "test-uid")
        #expect(vm.inviteError == nil)
        #expect(vm.inviteURL?.contains("mock-invite-token") == true)
    }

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
