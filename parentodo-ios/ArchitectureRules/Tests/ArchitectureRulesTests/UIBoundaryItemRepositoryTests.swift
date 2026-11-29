import XCTest
@testable import architecture_check

// The code each UI_NO_REPOSITORY item moves out of the UI layer, copied from commit 8756773e (before the move).
// Each fixture sits at the path it came from and must report UI_NO_REPOSITORY; the same text in Store/ must not.
final class UIBoundaryItemRepositoryTests: XCTestCase {
    // Views/Auth/ATTPromptView.swift:7, 61-69 at 8756773e
    func testRepo_A_ATTPromptView() throws {
        try expectRedHere("UI_NO_REPOSITORY", at: "Views/Auth/ATTPromptView.swift", #"""
        struct Fixture {
            let userRepository: UserRepositoryProtocol

            private func requestATT() async {
                // Calling requestTrackingAuthorization before the scene is fully active
                // causes iOS to return .denied without showing the modal.
                guard sceneIsReady else { return }

                let status = await ATTrackingManager.requestTrackingAuthorization()
                try? await userRepository.updateATTStatus(uid: uid, status: status.statusString)
                appState.currentFlow = .main
            }
        }
        """#)
    }

    // ViewModels/SettingViewModel.swift:136 at 8756773e
    func testRepo_B_SettingViewModelDepartParent() throws {
        try expectRedHere("UI_NO_REPOSITORY", at: "ViewModels/SettingViewModel.swift", #"""
        func fixture() async throws {
                    try await familyRepository.departParent(familyId: familyID, memberId: memberID, userId: uid)
        }
        """#)
    }

    // Store/FamilyDataStoreLifecycleGuideMember.swift:82-95 at 8756773e
    func testRepo_B_StoreDepartParentIsGreen() throws {
        try expectGreen("UI_NO_REPOSITORY", at: "Store/FamilyDataStoreLifecycleGuideMember.swift", #"""
        struct Fixture {
            func departParent(memberId: String, userId: String) async throws {
                guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
                try await familyRepo.departParent(
                    familyId: familyId,
                    memberId: memberId,
                    userId: userId
                )
                members = members.map {
                    $0.id == memberId ? $0.lifecycleCopy(archivedAt: clock.now(), archivedBy: userId) : $0
                }
                if !members.contains(where: { $0.isParent && !$0.isArchived }) {
                    self.familyId = nil
                }
            }
        }
        """#)
    }

    // App/RootView.swift:165 at 8756773e
    func testRepo_C_RootViewLookupInvite() throws {
        try expectRedHere("UI_NO_REPOSITORY", at: "App/RootView.swift", #"""
        func fixture() async throws {
                    let invite = try await familyRepository.lookupInvite(token: token)
        }
        """#)
    }

    // App/RootView.swift:97 at 8756773e
    func testRepo_C_RootViewCheckOnboarded() throws {
        try expectRedHere("UI_NO_REPOSITORY", at: "App/RootView.swift", #"""
        func fixture() async throws {
                        let onboarded = await userRepository.checkOnboarded(uid: result.uid)
        }
        """#)
    }

    // App/Session.swift:8 at 8756773e
    func testRepo_C_SessionGraphIsGreen() throws {
        try expectGreen("UI_NO_REPOSITORY", at: "App/Session.swift", #"""
        struct Fixture {
            let userRepository: UserRepositoryProtocol
        }
        """#)
    }
}
