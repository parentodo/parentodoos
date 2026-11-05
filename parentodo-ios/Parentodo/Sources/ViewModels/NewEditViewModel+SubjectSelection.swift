import Foundation
extension NewEditViewModel {
    func selectGuide(_ guide: GuideRecord?) {
        selectedGuide = guide
        if let guide {
            selectedChildIds = Set(
                guide.guideSubscriptions.compactMap(\.subjectMemberId)
            )
            selectedSubjectKind = .member
        }
    }

    func selectFamilySubject() {
        selectedSubjectKind = .family
        selectedChildIds.removeAll()
    }

    func selectUndeterminedSubject() {
        selectedSubjectKind = .undetermined
        selectedChildIds.removeAll()
    }

    func toggleMemberSubject(_ id: String) {
        selectedSubjectKind = .member
        if selectedChildIds.contains(id) {
            selectedChildIds.remove(id)
        } else {
            selectedChildIds.insert(id)
        }
    }

    func selectSubjectOption(_ option: SubjectPickerOption) {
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
        guard !isCreatingExtendedMember else { return }
        let label = extendedMemberLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else {
            extendedMemberError = AppStrings.localized(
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
