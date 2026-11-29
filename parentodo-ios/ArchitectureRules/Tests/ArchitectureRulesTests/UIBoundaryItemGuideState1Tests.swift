import XCTest
@testable import architecture_check

// The code each UI_NO_GUIDE_STATE item moves out of the UI layer, copied from commit 8756773e (before the move).
// Each fixture sits at the path it came from and must report UI_NO_GUIDE_STATE; the same text in Store/ must not.
final class UIBoundaryItemGuideState1Tests: XCTestCase {
    // ViewModels/OnboardingFlowViewModel.swift:190-232 at 8756773e
    func testU1() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "ViewModels/OnboardingFlowViewModel.swift", #"""
        struct Fixture {
            private func createTodosFromSelectedGuides(
                childMemberIds: [String],
                selectedGuideIds: Set<String>,
                children: [Child],
                childInputs: [ChildInput]
            ) async throws {
                let allGuides = GuideLoader.loadAll()
                let selectedGuides = allGuides.filter { selectedGuideIds.contains($0.id) }

                for guide in selectedGuides {
                    for (index, child) in children.enumerated() {
                        guard index < childInputs.count,
                              index < childMemberIds.count else { continue }
                        let input = childInputs[index]
                        let memberId = childMemberIds[index]

                        // Match Guide anchor type to child status
                        let matches: Bool
                        switch guide.anchorType {
                        case .dueDate:
                            matches = !child.isBorn
                        case .birthDate, .schoolEntryDate:
                            matches = child.isBorn
                        case .weddingDate:
                            matches = false
                        }

                        guard matches else { continue }

                        let anchorDate = ScheduleResolver.resolveAnchorDate(
                            anchorType: guide.anchorType,
                            birthDate: input.birthDate,
                            isBorn: input.isBorn,
                            schoolSystem: guide.schoolSystem
                        )
                        try await familyDataStore.createFromGuide(
                            guide: guide,
                            memberId: memberId,
                            anchorDate: anchorDate
                        )
                    }
                }
            }
        }
        """#)
    }

    // Views/Contents/GuideDetailView.swift:44-53 at 8756773e
    func testU2() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/Contents/GuideDetailView.swift", #"""
        struct Fixture {
            private var availableChildren: [FamilyMemberInfo] {
                let assignedIds = Set(
                    store.activeGuides
                        .filter { $0.sourceGuideId == guide.id }
                        .flatMap(\.guideSubscriptions)
                        .filter(\.isActive)
                        .compactMap(\.subjectMemberId)
                )
                return store.childMembers.filter { !assignedIds.contains($0.id) }
            }
        }
        """#)
    }

    // the onboarding Guide selection screen in Views/Onboarding (its file name predates the Guide term, glossary-baseline.json), lines 11 at 8756773e
    func testU12() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/Onboarding/OnboardingGuideSelectionView.swift", #"""
        struct Fixture {
            private let guides = GuideLoader.loadAll()
        }
        """#)
    }

    // the onboarding Guide selection screen in Views/Onboarding (its file name predates the Guide term, glossary-baseline.json), lines 13-18, 150-163, 172-174 at 8756773e
    func testU13() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/Onboarding/OnboardingGuideSelectionView.swift", #"""
        struct Fixture {
            private var availableGuides: [Guide] {
                guard !state.children.isEmpty else { return guides }
                return guides.filter { guide in
                    state.children.contains { guide.isApplicable(to: $0) }
                }
            }

            private func targetText(for guide: Guide) -> String {
                guard !state.children.isEmpty else {
                    return AppStrings.onboarding(
                        "onboarding.guides.target.generic",
                        defaultValue: "Applies to matching child profiles"
                    )
                }
                let count = state.children.filter { guide.isApplicable(to: $0) }.count
                return AppStrings.format(
                    "Onboarding", "onboarding.guides.target.count",
                    defaultValue: "Applies to %d child profiles",
                    count
                )
            }

            private func removeUnavailableSelections() {
                state.keepOnlyGuides(withIDs: Set(availableGuides.map(\.id)))
            }
        }
        """#)
    }

    // the onboarding Guide selection screen in Views/Onboarding (its file name predates the Guide term, glossary-baseline.json), lines 176-182 at 8756773e
    func testU14() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "Views/Onboarding/OnboardingGuideSelectionView.swift", #"""
        struct Fixture {
            private func toggleSelection(for guide: Guide) {
                if state.selectedGuides.contains(guide.id) {
                    state.selectedGuides.remove(guide.id)
                } else {
                    state.selectedGuides.insert(guide.id)
                }
            }
        }
        """#)
    }

    // ViewModels/NewEditViewModel+SubjectSelection.swift:3-16, 28-33 at 8756773e
    func testU15() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "ViewModels/NewEditViewModel+SubjectSelection.swift", #"""
        struct Fixture {
            func selectGuide(_ guide: GuideRecord?) {
                selectedGuide = guide
                guard let guide else { return }
                let covered = coveredMemberIds(for: guide)
                guard !covered.isEmpty else { return }
                selectedChildIds = covered
                selectedSubjectKind = .member
            }

            /// Subscription members that still have a visible card, so the lock never hides every card.
            private func coveredMemberIds(for guide: GuideRecord) -> Set<String> {
                let visible = Set(subjectMembers.map(\.id))
                return Set(guide.guideSubscriptions.compactMap(\.subjectMemberId)).intersection(visible)
            }

            /// Members a selected Guide covers, or nil when no Guide constrains the subject.
            var lockedSubjectMemberIds: Set<String>? {
                guard let guide = selectedGuide else { return nil }
                let ids = coveredMemberIds(for: guide)
                return ids.isEmpty ? nil : ids
            }
        }
        """#)
    }

    // ViewModels/NewEditViewModel+Presentation.swift:71-84 at 8756773e
    func testU16() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "ViewModels/NewEditViewModel+Presentation.swift", #"""
        struct Fixture {
            var guideDisplayItems: [GuideDisplayItem] {
                store.activeGuides.compactMap { record in
                    guard let guide = store.availableGuides.first(
                        where: { $0.id == record.sourceGuideId }
                    ) else {
                        return nil
                    }
                    return GuideDisplayItem(
                        record: record,
                        title: guide.displayTitle,
                        icon: guide.icon
                    )
                }
            }
        }
        """#)
    }

    // ViewModels/NewEditViewModel+Presentation.swift:86-95 at 8756773e
    func testU17() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "ViewModels/NewEditViewModel+Presentation.swift", #"""
        struct Fixture {
            var monthChips: [DateChipCategory] {
                let maxEnd: String? = {
                    guard let guideId = selectedGuide?.id else { return nil }
                    return store.todos
                        .filter { $0.guideId == guideId && $0.status.isActive }
                        .map(\.windowEnd)
                        .max()
                }()
                return DateSelection.monthChips(guideMaxWindowEnd: maxEnd, calendar: calendar)
            }
        }
        """#)
    }

    // ViewModels/ScheduleEditViewModel+Presentation.swift:44-56 at 8756773e
    func testU18() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "ViewModels/ScheduleEditViewModel+Presentation.swift", #"""
        struct Fixture {
            var isGuideTodo: Bool {
                todo.guideId != nil
            }

            var guideName: String? {
                guard let guideId = todo.guideId else { return nil }
                guard let guideRecord = store.activeGuides.first(where: { $0.id == guideId }) else {
                    return nil
                }
                return store.availableGuides.first(
                    where: { $0.id == guideRecord.sourceGuideId }
                )?.displayTitle
            }
        }
        """#)
    }

    // ViewModels/SettingViewModel+GuidePresentation.swift:4-52 at 8756773e
    func testU21() throws {
        try expectRedHere("UI_NO_GUIDE_STATE", at: "ViewModels/SettingViewModel+GuidePresentation.swift", #"""
        struct Fixture {
            func guidePresentationRows(
                records: [GuideRecord],
                availableGuides: [Guide],
                membersById: [String: FamilyMemberInfo]
            ) -> [GuidePresentationRow] {
                records.filter { $0.unsubscribedAt == nil }.map { record in
                    let guide = availableGuides.first { $0.id == record.sourceGuideId }
                    if guide == nil {
                        CrashLogger.debugLog(
                            "[SettingViewModel] missing Guide metadata: \(record.sourceGuideId)"
                        )
                    }
                    return GuidePresentationRow(
                        id: record.id,
                        record: record,
                        icon: guide?.icon ?? "📌",
                        title: guide?.displayTitle ?? AppStrings.settings(
                            "settings.guide.unavailable",
                            defaultValue: "Unavailable Guide"
                        ),
                        subjectSummary: guideSubjectSummary(
                            record,
                            membersById: membersById
                        ),
                        hasPendingUpgrade: record.pendingUpgradeTo != nil
                    )
                }
            }

            private func guideSubjectSummary(
                _ record: GuideRecord,
                membersById: [String: FamilyMemberInfo]
            ) -> String {
                let names = record.guideSubscriptions.compactMap { subscription in
                    subscription.subjectMemberId.flatMap { membersById[$0]?.name }
                }
                let subject = names.isEmpty
                    ? AppStrings.settings("settings.family.title", defaultValue: "Family")
                    : names.joined(separator: ", ")
                guard let pending = record.pendingUpgradeTo else { return subject }
                return String(
                    format: AppStrings.settings(
                        "settings.guide.upgrade_available",
                        defaultValue: "%@ · upgrade v%d available"
                    ),
                    subject,
                    pending
                )
            }
        }
        """#)
    }
}
