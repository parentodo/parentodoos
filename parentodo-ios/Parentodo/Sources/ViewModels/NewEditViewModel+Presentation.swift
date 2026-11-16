import Foundation

extension NewEditViewModel {
    struct SubjectPickerOption: Identifiable {
        enum Category: String {
            case family
            case undetermined
            case member
            case extended
        }

        let id: String
        let label: String
        let category: Category
        let member: FamilyMemberInfo?

        var memberId: String? {
            member?.id
        }

        static let family = Self(
            id: "subject-family",
            label: AppStrings.todos("newedit.subject.family", defaultValue: "Family"),
            category: .family,
            member: nil
        )
    }

    struct GuideDisplayItem: Identifiable {
        let record: GuideRecord
        let title: String
        let icon: String

        var id: String {
            record.id
        }
    }

    var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && extendedMemberLabelSaveError == nil
            && subjectSelectionError == nil
            && !isSpecificDateSelectionIncomplete
    }

    var canCreateExtendedMember: Bool {
        lockedSubjectMemberIds == nil
            && !extendedMemberLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isCreatingExtendedMember
    }

    var childMembers: [FamilyMemberInfo] {
        store.childMembers
    }

    var subjectMembers: [FamilyMemberInfo] {
        store.subjectMembers
    }

    var subjectPickerOptions: [SubjectPickerOption] {
        [.family] + subjectMembers.map { member in
            SubjectPickerOption(
                id: "subject-member-\(member.id)",
                label: member.name,
                category: member.memberRole == .extended ? .extended : .member,
                member: member
            )
        }
    }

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

    var resolvedWindow: ResolvedWindow {
        DateSelection.resolve(
            chip: selectedChip,
            portion: selectedPortion,
            selectedDate: selectedDate,
            calendar: calendar,
            today: today
        )
    }

    var dateHeaderText: String {
        let window = resolvedWindow
        guard let start = Date.fromISODateString(window.windowStart) else { return "" }
        let dayText = Self.headerDayFormatter.string(from: start)

        switch window.precision {
        case .month:
            return Self.headerMonthFormatter.string(from: start)
        case .day:
            let showsWeekday = selectedChip == .today || selectedChip == .tomorrow
            return showsWeekday ? "\(dayText) \(Self.shortWeekdaySymbol(for: start))" : dayText
        default:
            guard let end = Date.fromISODateString(window.windowEnd) else { return dayText }
            return "\(dayText) - \(Self.headerDayFormatter.string(from: end))"
        }
    }

    static func shortWeekdaySymbol(for date: Date) -> String {
        let calendar = Calendar.current
        let index = calendar.component(.weekday, from: date) - 1
        let symbols = calendar.shortWeekdaySymbols
        return symbols.indices.contains(index) ? symbols[index] : ""
    }

    var showPortionRow: Bool {
        selectedChip.isMonth
    }

    var subjectSelectionError: String? {
        switch selectedSubjectKind {
        case .member:
            guard !selectedChildIds.isEmpty else {
                return AppStrings.todos(
                    "newedit.error.select_subject",
                    defaultValue: "Choose a member, Family, or Undetermined before saving."
                )
            }
            let selectableMemberIds = Set(subjectMembers.map(\.id))
            guard selectedChildIds.allSatisfy({ selectableMemberIds.contains($0) }) else {
                return AppStrings.todos(
                    "newedit.error.inactive_member",
                    defaultValue: "Choose an active family member before saving."
                )
            }
            return nil
        case .family:
            return selectedChildIds.isEmpty
                ? nil
                : AppStrings.todos(
                    "newedit.error.family_excludes_members",
                    defaultValue: "Family Todos cannot include selected members."
                )
        case .undetermined:
            return selectedChildIds.isEmpty
                ? nil
                : AppStrings.todos(
                    "newedit.error.undetermined_excludes_members",
                    defaultValue: "Undetermined Todos cannot include selected members."
                )
        }
    }

    var extendedMemberLabelSaveError: String? {
        guard !extendedMemberLabel.isEmpty else { return nil }
        let label = extendedMemberLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else {
            return AppStrings.todos(
                "newedit.error.extended_label_empty",
                defaultValue: "Enter a label before adding an extended member."
            )
        }
        return AppStrings.todos(
            "newedit.error.extended_label_conflict",
            defaultValue: "Add the extended member label or clear it before saving."
        )
    }
}
