import Testing
@testable import Parentodo

@Suite("SettingViewModel")
struct SettingViewModelTests {
    private struct TestFailure: Error {}

    @MainActor
    private static func makeSUT(
        authError: Error? = nil
    ) -> (SettingViewModel, MockAuthRepository, FamilyDataStore, AppState) {
        let auth = MockAuthRepository()
        auth.stubbedError = authError
        let store = FamilyDataStore(familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        store.familyId = "family-1"
        let appState = AppState()
        appState.currentFlow = .main
        appState.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(
            session: MockSession(auth: auth),
            store: store,
            appState: appState
        )
        return (viewModel, auth, store, appState)
    }

    @Test("REQ-013 logout confirmation does not inspect a removed local queue")
    @MainActor func req013LogoutConfirmationIsImmediate() async {
        let (viewModel, _, _, _) = Self.makeSUT()

        await viewModel.requestLogoutConfirmation()

        #expect(viewModel.showLogoutConfirmation)
        #expect(viewModel.confirmationAction == .logout)
        #expect(viewModel.logoutError == nil)
    }

    @Test("REQ-013 logout signs out without local queue cleanup")
    @MainActor func req013PerformLogoutSuccess() async {
        let (viewModel, auth, _, appState) = Self.makeSUT()
        await viewModel.requestLogoutConfirmation()

        await viewModel.performLogout()

        #expect(auth.signOutCalled)
        #expect(viewModel.eventEvidence == [
            "logout.auth.signOut.started",
            "logout.auth.signOut.committed"
        ])
        #expect(appState.currentFlow == .login)
        #expect(appState.currentUserUID == nil)
    }

    @Test("auth failure preserves app state")
    @MainActor func authFailurePreventsLogout() async {
        let (viewModel, auth, _, appState) = Self.makeSUT(authError: TestFailure())
        await viewModel.requestLogoutConfirmation()

        await viewModel.performLogout()

        #expect(auth.signOutCalled)
        #expect(appState.currentFlow == .main)
        #expect(appState.currentUserUID == "test-uid")
        #expect(viewModel.logoutError != nil)
    }

    @Test("leaving a family departs remotely without local queue cleanup")
    @MainActor func performLeaveSuccess() async {
        let family = MockFamilyRepository()
        let store = FamilyDataStore(familyRepo: family, userRepo: MockUserRepository())
        store.familyId = "family-1"
        store.members = [makeMember(id: "member-1", role: .parent, userId: "test-uid")]
        let state = AppState()
        state.currentFlow = .main
        state.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(
            session: MockSession(auth: MockAuthRepository()), store: store, appState: state
        )

        await viewModel.requestLeaveConfirmation(memberID: "member-1")
        await viewModel.performLeave()

        #expect(family.departParentCalled)
        #expect(family.capturedDepartedFamilyId == "family-1")
        #expect(family.capturedDepartedMemberId == "member-1")
        #expect(family.capturedDepartedUserId == "test-uid")
        #expect(viewModel.eventEvidence == [
            "leave.remoteDeparture.started",
            "leave.remoteDeparture.committed"
        ])
        #expect(state.currentFlow == .onboarding)
        #expect(store.familyId == nil)
    }

    @Test("failed remote departure preserves main flow")
    @MainActor func performLeaveFailure() async {
        let family = MockFamilyRepository()
        family.departParentError = TestFailure()
        let store = FamilyDataStore(familyRepo: family, userRepo: MockUserRepository())
        store.familyId = "family-1"
        store.members = [makeMember(id: "member-1", role: .parent, userId: "test-uid")]
        let state = AppState()
        state.currentFlow = .main
        state.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(
            session: MockSession(auth: MockAuthRepository()), store: store, appState: state
        )

        await viewModel.requestLeaveConfirmation(memberID: "member-1")
        await viewModel.performLeave()

        #expect(state.currentFlow == .main)
        #expect(viewModel.logoutError == AppStrings.settings(
            "settings.leave.failed",
            defaultValue: "Leaving the family failed. Try again."
        ))
        #expect(viewModel.eventEvidence == [
            "leave.remoteDeparture.started",
            "leave.remoteDeparture.failed"
        ])
        #expect(store.members[0].isArchived == false)
    }

    @Test("leaving a family archives the Member in the store's list")
    @MainActor func performLeaveRefreshesStoreMembers() async {
        let family = MockFamilyRepository()
        let store = FamilyDataStore(familyRepo: family, userRepo: MockUserRepository())
        store.familyId = "family-1"
        store.members = [
            makeMember(id: "member-1", role: .parent, userId: "test-uid"),
            makeMember(id: "member-2", role: .parent, userId: "other-uid")
        ]
        let state = AppState()
        state.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(
            session: MockSession(auth: MockAuthRepository()), store: store, appState: state
        )

        await viewModel.requestLeaveConfirmation(memberID: "member-1")
        await viewModel.performLeave()

        #expect(store.members.first { $0.id == "member-1" }?.isArchived == true)
        #expect(store.members.first { $0.id == "member-2" }?.isArchived == false)
    }

    @Test("leaving after the store lost its family sends nothing and shows the unavailable message")
    @MainActor func leaveAfterStoreLostFamily() async {
        let (viewModel, _, store, appState) = Self.makeSUT()
        await viewModel.requestLeaveConfirmation(memberID: "member-1")
        #expect(viewModel.showLogoutConfirmation)
        store.familyId = nil

        await viewModel.performLeave()

        #expect(viewModel.eventEvidence.isEmpty)
        #expect(appState.currentFlow == .main)
        #expect(viewModel.logoutError == AppStrings.settings(
            "settings.leave.unavailable",
            defaultValue: "Family information could not be loaded. Try again shortly."
        ))
    }

    @Test("leave confirmation reads the family id the store already knows")
    @MainActor func leaveConfirmationUsesStoreFamilyId() async {
        let (viewModel, _, _, _) = Self.makeSUT()

        await viewModel.requestLeaveConfirmation(memberID: "member-1")

        #expect(viewModel.showLogoutConfirmation)
        #expect(viewModel.confirmationAction == .leaveFamily)
        #expect(viewModel.logoutError == nil)
    }

    @Test("leave confirmation without a family in the store shows the missing-family message")
    @MainActor func leaveConfirmationWithoutFamily() async {
        let (viewModel, _, store, _) = Self.makeSUT()
        store.familyId = nil

        await viewModel.requestLeaveConfirmation(memberID: "member-1")

        #expect(viewModel.showLogoutConfirmation == false)
        #expect(viewModel.logoutError == AppStrings.settings(
            "settings.pending.family_missing",
            defaultValue: "Family information was not found. Set up a family first."
        ))
    }

    @Test("concurrent logout guard performs no auth side effect")
    @MainActor func performLogoutGuard() async {
        let (viewModel, auth, _, _) = Self.makeSUT()
        viewModel.isLoggingOut = true

        await viewModel.performLogout()

        #expect(auth.signOutCalled == false)
        #expect(viewModel.isLoggingOut)
    }

    @Test("an invite without a signed-in user produces a diagnosed error")
    @MainActor func missingInviteDependenciesAreVisible() {
        let (viewModel, _, _, appState) = Self.makeSUT()
        appState.currentUserUID = nil

        viewModel.createAndShareInvite()

        #expect(viewModel.inviteError != nil)
        #expect(viewModel.isCreatingInvite == false)
    }

    @Test("an invite without a family in the store or the server shows the missing-family message")
    @MainActor func inviteWithoutFamily() async {
        let user = MockUserRepository()
        user.stubbedFamilyId = nil
        let store = FamilyDataStore(familyRepo: MockFamilyRepository(), userRepo: user)
        store.familyId = nil
        let appState = AppState()
        appState.currentFlow = .main
        appState.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(
            session: MockSession(auth: MockAuthRepository()),
            store: store,
            appState: appState
        )

        viewModel.createAndShareInvite()
        while viewModel.isCreatingInvite { await Task.yield() }

        #expect(viewModel.inviteURL == nil)
        #expect(viewModel.inviteError == AppStrings.settings(
            "settings.invite.family_missing",
            defaultValue: "Family was not found. Set up a family first."
        ))
    }

    @Test("a failing invite request shows the invite-failed message")
    @MainActor func inviteRepositoryFailure() async {
        let family = MockFamilyRepository()
        family.stubbedCreateInviteError = TestFailure()
        let store = FamilyDataStore(familyRepo: family, userRepo: MockUserRepository())
        store.familyId = "family-1"
        let appState = AppState()
        appState.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(
            session: MockSession(auth: MockAuthRepository()), store: store, appState: appState
        )

        viewModel.createAndShareInvite()
        while viewModel.isCreatingInvite { await Task.yield() }

        #expect(family.createInviteCalled)
        #expect(viewModel.inviteURL == nil)
        #expect(viewModel.inviteError == AppStrings.settings(
            "settings.invite.failed",
            defaultValue: "The invite link could not be created. Try again."
        ))
    }
}
