import Testing
import Foundation
@testable import Parentodo

@Suite("SettingViewModel birth date")
struct SettingViewModelBirthDateTests {
    private static let member = FamilyMemberInfo(
        id: "child-1",
        name: "Aki",
        role: MemberRole.child.rawValue,
        gender: "Girl",
        isBorn: true,
        birthDate: Date(timeIntervalSince1970: 1_500_000_000),
        anchors: [MemberAnchor(memberId: "child-1", kind: .birthDate, date: Date(timeIntervalSince1970: 1_500_000_000))]
    )

    @MainActor
    private static func makeSUT(familyId: String? = "family-1") -> (SettingViewModel, MockFamilyRepository) {
        let family = MockFamilyRepository()
        let store = FamilyDataStore(familyRepo: family, userRepo: MockUserRepository())
        store.familyId = familyId
        store.members = [Self.member]
        let appState = AppState()
        appState.currentFlow = .main
        appState.currentUserUID = "uid-1"
        let viewModel = SettingViewModel(
            session: MockSession(auth: MockAuthRepository()),
            store: store,
            appState: appState
        )
        return (viewModel, family)
    }

    @Test("writes the corrected date and the member's anchors to the repository")
    @MainActor func writesThroughRepository() async {
        let (viewModel, family) = Self.makeSUT()
        let corrected = Date(timeIntervalSince1970: 1_700_000_000)

        let message = await viewModel.updateBirthDate(member: Self.member, to: corrected)

        #expect(message == nil)
        #expect(family.capturedBirthDateUpdate?.familyId == "family-1")
        #expect(family.capturedBirthDateUpdate?.memberId == "child-1")
        #expect(family.capturedBirthDateUpdate?.birthDate == corrected)
        #expect(family.capturedBirthDateUpdate?.anchors == Self.member.anchors)
    }

    @Test("a missing family id surfaces the unavailable message and writes nothing")
    @MainActor func missingFamilyWritesNothing() async {
        let (viewModel, family) = Self.makeSUT(familyId: nil)

        let message = await viewModel.updateBirthDate(member: Self.member, to: Date())

        #expect(message == FamilyDataStoreLifecycleError.familyUnavailable.localizedDescription)
        #expect(family.capturedBirthDateUpdate == nil)
    }
}
