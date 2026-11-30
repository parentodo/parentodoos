import Foundation
import Testing
@testable import Parentodo

@Suite("Account deletion email-link re-login and prediction")
@MainActor
struct AccountDeletionReauthLinkTests {
    private func makeSUT() -> (AccountDeletionViewModel, MockAuthRepository, MockUserRepository) {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let appState = AppState()
        appState.currentFlow = .main
        appState.currentUserUID = "uid"
        let viewModel = AccountDeletionViewModel(
            service: AccountDeletionService(authRepository: auth, userRepository: user, session: MockSession(auth: auth)),
            appState: appState
        )
        return (viewModel, auth, user)
    }

    @Test("sending the link remembers that a deletion waits for it", ProcessWideStateSerialized())
    func sendingLinkSetsPendingFlag() async {
        defer { PreferenceStore.setAccountDeletionReauthPending(false) }
        let (viewModel, auth, user) = makeSUT()
        user.accountDeletionResponses = [.success(.reauthenticationRequired)]
        await viewModel.confirmDeletion(prediction: .noFamily)

        await viewModel.sendReauthenticationLink()

        #expect(auth.reauthenticationLinkSent)
        #expect(viewModel.reauthenticationLinkSent)
        #expect(PreferenceStore.accountDeletionReauthPending())
        #expect(viewModel.phase == .needsReauthentication(.emailPassword))
    }

    @Test("the returning link re-authenticates and reopens the confirm step", ProcessWideStateSerialized())
    func returningLinkReopensConfirm() async throws {
        defer { PreferenceStore.setAccountDeletionReauthPending(false) }
        PreferenceStore.setAccountDeletionReauthPending(true)
        let (viewModel, auth, user) = makeSUT()
        let link = try #require(URL(string: "https://example.test/auth/action?oobCode=abc"))

        await viewModel.completeLinkReauthentication(url: link)

        #expect(auth.reauthentications == ["emailLink"])
        #expect(viewModel.phase == .confirming)
        #expect(!PreferenceStore.accountDeletionReauthPending())
        #expect(user.accountDeletionRequests.isEmpty, "the user confirms again; the link alone deletes nothing")
    }

    @Test("the pending flag is user data that a sign-out erases")
    func pendingFlagIsUserData() {
        #expect(PreferenceStore.userDataKeys.contains(PreferenceStore.accountDeletionReauthPendingKey))
    }

    private func member(_ id: String, role: String, userId: String? = nil, archived: Bool = false) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id, name: id, role: role, gender: "unspecified", isBorn: true, birthDate: nil,
            archivedAt: archived ? Date(timeIntervalSince1970: 1_700_000_000) : nil, userId: userId
        )
    }

    @Test("no family predicts that only the account goes")
    func predictsNoFamily() {
        #expect(AccountDeletionViewModel.Prediction.make(familyId: nil, members: [], currentUserUID: "me") == .noFamily)
    }

    @Test("a sole parent is told the whole family goes, also when the other parent already left")
    func predictsLastParent() {
        let members = [
            member("me", role: "parent", userId: "me"),
            member("left", role: "parent", userId: "other", archived: true),
            member("child", role: "child")
        ]
        let prediction = AccountDeletionViewModel.Prediction.make(familyId: "f", members: members, currentUserUID: "me")
        #expect(prediction == .lastParent)
    }

    @Test("another signed-in parent keeps the family")
    func predictsShared() {
        let members = [member("me", role: "parent", userId: "me"), member("other", role: "parent", userId: "other")]
        let prediction = AccountDeletionViewModel.Prediction.make(familyId: "f", members: members, currentUserUID: "me")
        #expect(prediction == .shared)
    }

    @Test("the confirm screen states the irreversible deletion, the family outcome, the timing and crash reports")
    func pointsCoverTheDesign() {
        let (viewModel, _, _) = makeSUT()
        let none = viewModel.points(for: .noFamily)
        let shared = viewModel.points(for: .shared)
        let last = viewModel.points(for: .lastParent)
        #expect(none.count == 3)
        #expect(shared.count == 4)
        #expect(last.count == 4)
        #expect(shared != last)
    }
}
