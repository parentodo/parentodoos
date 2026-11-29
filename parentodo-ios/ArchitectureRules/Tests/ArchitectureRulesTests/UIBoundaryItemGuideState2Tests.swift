import XCTest
@testable import architecture_check

// The code each UI_NO_GUIDE_STATE item moves out of the UI layer, copied from commit 8756773e (before the move).
// Each fixture sits at the path it came from and must report UI_NO_GUIDE_STATE; the same text in Store/ must not.
final class UIBoundaryItemGuideState2Tests: XCTestCase {
    // Views/Setting/SettingView+Rows.swift:35-57 at 8756773e
    func testU22_Rows() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/Setting/SettingView+Rows.swift", #"""
        struct Fixture {
            func unsubscribeGuide(_ record: GuideRecord) async {
                do {
                    try await store.unsubscribeGuide(record)
                } catch {
                    lifecycleError = AppStrings.settings(
                        "settings.guide.remove_failed",
                        defaultValue: "Failed to remove guide."
                    )
                    CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "unsubscribeGuide"]))
                }
            }

            func approveGuideUpgrade(_ record: GuideRecord) async {
                do {
                    try await store.approveGuideUpgrade(record)
                } catch {
                    lifecycleError = AppStrings.settings(
                        "settings.guide.upgrade_failed",
                        defaultValue: "Failed to approve guide upgrade."
                    )
                    CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "approveGuideUpgrade"]))
                }
            }
        }
        """#)
    }

    // Views/Setting/SettingView+Sections.swift:63-69 at 8756773e
    func testU22_Sections() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/Setting/SettingView+Sections.swift", #"""
        struct Fixture {
            private var activeGuideRows: [SettingViewModel.GuidePresentationRow] {
                viewModel?.guidePresentationRows(
                    records: store.activeGuides,
                    availableGuides: store.availableGuides,
                    membersById: store.membersById
                ) ?? []
            }
        }
        """#)
    }

    // ViewModels/SettingViewModel.swift:150-171 at 8756773e
    func testU23() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "ViewModels/SettingViewModel.swift", #"""
        struct Fixture {
            func updateBirthDate(member: FamilyMemberInfo, to date: Date) async -> String? {
                guard let uid = appState.currentUserUID,
                      let familyRepository,
                      let userRepository else {
                    return FamilyDataStoreLifecycleError.familyUnavailable.localizedDescription
                }
                do {
                    guard let familyID = try await userRepository.fetchFamilyId(uid: uid),
                          !familyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        return FamilyDataStoreLifecycleError.familyUnavailable.localizedDescription
                    }
                    try await familyRepository.updateMemberBirthDate(
                        familyId: familyID,
                        memberId: member.id,
                        birthDate: date,
                        anchors: member.anchors
                    )
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
        }
        """#)
    }

    // Views/Main/HomeView+Alerts.swift:93-96 at 8756773e
    func testU24() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/Main/HomeView+Alerts.swift", #"""
        struct Fixture {
            private var guideNoticeDialog: HomeDialog? {
                if let notice = store.guideUpgradeNotice { return .guideUpdate(notice) }
                return store.guideEndedNotice.map { .guideAddNotice($0) }
            }
        }
        """#)
    }

    // Views/Main/HomeViewComponents.swift:65 at 8756773e
    func testU26() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/Main/HomeViewComponents.swift", #"""
        func fixture() { _ = Row(
                    canEdit: todo.guideId == nil
        ) }
        """#)
    }

    // Views/Shared/GuideTodoTitlePreview.swift:12-14 at 8756773e
    func testU27() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/Shared/GuideTodoTitlePreview.swift", #"""
        struct Fixture {
            private var sortedItems: [GuideItem] {
                guide.items.sorted { $0.sortOrder < $1.sortOrder }
            }
        }
        """#)
    }

    // App/ParentodoApp.swift:238-240, 242-249 at 8756773e
    func testU28() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "App/ParentodoApp.swift", #"""
        struct Fixture {
            private var notificationNamesAndGuides: [[String]] {
                [familyDataStore.members.flatMap { [$0.id, $0.name] }, familyDataStore.availableGuides.map(\.id)]
            }

            private func updateNotificationSnapshot() {
                guard let session = notificationSession else { return }
                rescheduleCoordinator.updateSnapshot(
                    todos: TodoTitleResolver.displayTitled(familyDataStore.todos, guides: familyDataStore.availableGuides),
                    members: familyDataStore.members,
                    for: session
                )
            }
        }
        """#)
    }

    // the onboarding Guide selection screen in Views/Onboarding (its file name predates the Guide term, glossary-baseline.json), lines 20-22 at 8756773e
    func testU30() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/Onboarding/OnboardingGuideSelectionView.swift", #"""
        struct Fixture {
            private var selectedGuideCount: Int {
                state.selectedGuides.count
            }
        }
        """#)
    }
}
