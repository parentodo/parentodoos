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
    private static func makeSUT(familyId: String? = "family-1") -> (SettingViewModel, MockFamilyRepository, FamilyDataStore) {
        let user = MockUserRepository()
        user.stubbedFamilyId = familyId
        let family = MockFamilyRepository()
        let appState = AppState()
        appState.currentFlow = .main
        appState.currentUserUID = "uid-1"
        let viewModel = SettingViewModel(
            session: MockSession(auth: MockAuthRepository()),
            userRepository: user,
            familyRepository: family,
            appState: appState
        )
        // S3 U23: the correction goes through the store, which owns the family id and the member's anchors.
        let store = FamilyDataStore(familyRepo: family)
        store.familyId = familyId
        store.members = [Self.member]
        return (viewModel, family, store)
    }

    @Test("writes the corrected date and the member's anchors to the repository")
    @MainActor func writesThroughRepository() async {
        let (viewModel, family, store) = Self.makeSUT()
        let corrected = Date(timeIntervalSince1970: 1_700_000_000)

        let message = await viewModel.updateBirthDate(member: Self.member, to: corrected, store: store)

        #expect(message == nil)
        #expect(family.capturedBirthDateUpdate?.familyId == "family-1")
        #expect(family.capturedBirthDateUpdate?.memberId == "child-1")
        #expect(family.capturedBirthDateUpdate?.birthDate == corrected)
        #expect(family.capturedBirthDateUpdate?.anchors == Self.member.anchors)
    }

    @Test("a missing family id surfaces the unavailable message and writes nothing")
    @MainActor func missingFamilyWritesNothing() async {
        let (viewModel, family, store) = Self.makeSUT(familyId: nil)

        let message = await viewModel.updateBirthDate(member: Self.member, to: Date(), store: store)

        #expect(message == FamilyDataStoreLifecycleError.familyUnavailable.localizedDescription)
        #expect(family.capturedBirthDateUpdate == nil)
    }
}
