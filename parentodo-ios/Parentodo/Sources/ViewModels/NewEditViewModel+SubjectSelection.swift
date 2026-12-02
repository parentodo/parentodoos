import Foundation
extension NewEditViewModel {
    func selectGuide(_ guideRecordID: String?) {
        selectedGuide = guideRecordID.flatMap { id in
            store.guides?.subscribed.first { $0.id == id }
        }
        guard let guide = selectedGuide else { return }
        let covered = coveredMemberIds(for: guide)
        guard !covered.isEmpty else { return }
        selectedChildIds = covered
        selectedSubjectKind = .member
    }

    /// Subscription members that still have a visible card, so the lock never hides every card.
    private func coveredMemberIds(for guide: GuideSubscriptionSummary) -> Set<String> {
        let visible = Set(subjectMembers.map(\.id))
        return Set(guide.subjectMemberIds).intersection(visible)
    }

    func selectFamilySubject() {
        selectedSubjectKind = .family
        selectedChildIds.removeAll()
    }

    func selectUndeterminedSubject() {
        selectedSubjectKind = .undetermined
        selectedChildIds.removeAll()
    }

    /// Members a selected Guide covers, or nil when no Guide constrains the subject.
    var lockedSubjectMemberIds: Set<String>? {
        guard let guide = selectedGuide else { return nil }
        let ids = coveredMemberIds(for: guide)
        return ids.isEmpty ? nil : ids
    }

    func isSubjectOptionEnabled(_ option: SubjectPickerOption) -> Bool {
        guard let locked = lockedSubjectMemberIds else { return true }
        switch option.category {
        case .member, .extended:
            return option.memberId.map(locked.contains) ?? false
        case .family:
            return false
        case .undetermined:
            return false
        }
    }

    func toggleMemberSubject(_ id: String) {
        // A Guide already fixes the subject, so a locked card cannot be removed either.
        if lockedSubjectMemberIds != nil { return }
        selectedSubjectKind = .member
        if selectedChildIds.contains(id) {
            selectedChildIds.remove(id)
        } else {
            selectedChildIds.insert(id)
        }
    }

    func selectSubjectOption(_ option: SubjectPickerOption) {
        guard isSubjectOptionEnabled(option) else { return }
        switch option.category {
        case .family:
            selectFamilySubject()
        case .undetermined:
            selectUndeterminedSubject()
        case .member, .extended:
            guard let memberId = option.memberId else { return }
            toggleMemberSubject(memberId)
        }
    }

    func isSubjectOptionSelected(_ option: SubjectPickerOption) -> Bool {
        switch option.category {
        case .family:
            selectedSubjectKind == .family && selectedChildIds.isEmpty
        case .undetermined:
            selectedSubjectKind == .undetermined && selectedChildIds.isEmpty
        case .member, .extended:
            selectedSubjectKind == .member
                && (option.memberId.map(selectedChildIds.contains) ?? false)
        }
    }

    func createAndSelectExtendedMember() async {
        guard !isCreatingExtendedMember, lockedSubjectMemberIds == nil else { return }
        let label = extendedMemberLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else {
            extendedMemberError = AppStrings.todos(
                "newedit.error.extended_label_empty",
                defaultValue: "Enter a label before adding an extended member."
            )
            return
        }

        isCreatingExtendedMember = true
        extendedMemberError = nil
        do {
            let member = try await store.createExtendedMember(label: label)
            selectedSubjectKind = .member
            selectedChildIds = [member.id]
            extendedMemberLabel = ""
        } catch {
            extendedMemberError = error.localizedDescription
        }
        isCreatingExtendedMember = false
    }
}
