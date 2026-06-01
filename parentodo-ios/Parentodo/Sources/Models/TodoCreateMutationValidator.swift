import Foundation

enum TodoCreateMutationValidator {
    // swiftlint:disable:next function_parameter_count
    static func validateCustomTodoCreate(
        familyId: String,
        title: String,
        memberIds: [String],
        subjectKind: SubjectKind,
        guideId: String?,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        actorMemberId: String
    ) throws {
        try requireNonEmpty(familyId, message: "Family not loaded. Please try again.")
        try requireNonEmpty(actorMemberId, message: "Choose an active parent before saving this Todo.")
        try requireNonEmpty(title, message: "Enter a Todo title before saving.")
        if let guideId {
            try requireNonEmpty(guideId, message: "Choose a valid guide before saving this Todo.")
        }
        try validateSubject(subjectKind: subjectKind, memberIds: memberIds)
        let (startDate, endDate) = try validateWindow(start: windowStart, end: windowEnd)

        let subjectMemberId = subjectKind == .member ? memberIds.first : nil
        try TodoContract(
            id: "create-preflight",
            guideId: guideId,
            title: title,
            subjectKind: subjectKind,
            subjectMemberId: subjectMemberId,
            anchorRef: nil,
            anchorOffset: nil,
            scheduleRule: nil,
            shiftIntent: .pinned(windowStart: startDate, windowEnd: endDate, precision: precision),
            status: .pending
        ).validatePersistence()
    }

    static func validateGuideCreate(
        familyId: String,
        guide: Guide,
        memberId: String
    ) throws {
        try requireNonEmpty(familyId, message: "Family not loaded. Please try again.")
        try requireNonEmpty(memberId, message: "Choose a member before creating guide Todos.")
        try requireNonEmpty(guide.id, message: "Choose a valid guide before creating Todos.")
        try requireNonEmpty(guide.title, message: "Choose a valid guide before creating Todos.")

        for item in guide.items {
            try requireNonEmpty(item.id, message: "Guide contains an invalid Todo item.")
            try requireNonEmpty(item.title, message: "Guide contains an invalid Todo item.")
            try validateGuideItemSchedule(item.scheduleRule, memberId: memberId, guideId: guide.id)
        }
    }

    // swiftlint:disable:next function_parameter_count
    static func validateTodoDocumentCreate(
        todoId: String,
        title: String,
        subjectKind: SubjectKind,
        subjectMemberId: String?,
        guideId: String?,
        subscriptionId: String?,
        anchorRef: AnchorRef?,
        anchorOffset: DateComponents?,
        scheduleRule: ScheduleRule?,
        shiftIntent: ShiftIntent,
        status: TodoStatus
    ) throws {
        try TodoContract(
            id: todoId,
            guideId: guideId,
            subscriptionId: subscriptionId,
            title: title,
            subjectKind: subjectKind,
            subjectMemberId: subjectMemberId,
            anchorRef: anchorRef,
            anchorOffset: anchorOffset,
            scheduleRule: scheduleRule,
            shiftIntent: shiftIntent,
            status: status
        ).validatePersistence()
    }

    static func validateSubject(subjectKind: SubjectKind, memberIds: [String]) throws {
        for memberId in memberIds {
            try requireNonEmpty(memberId, message: "Choose an active family member before saving.")
        }
        switch subjectKind {
        case .member:
            guard !memberIds.isEmpty else {
                throw error("Choose a member, Family, or Undetermined before saving this Todo.")
            }
        case .family:
            guard memberIds.isEmpty else {
                throw error("Family Todos cannot include selected members.")
            }
        case .undetermined:
            guard memberIds.isEmpty else {
                throw error("Undetermined Todos cannot include selected members.")
            }
        }
    }

    @discardableResult
    static func validateWindow(start: String, end: String) throws -> (Date, Date) {
        guard let startDate = exactISODate(start),
              let endDate = exactISODate(end) else {
            throw error("Choose a valid date-only schedule before saving this Todo.")
        }
        guard startDate <= endDate else {
            throw error("Todo schedule start must be on or before the end date.")
        }
        return (startDate, endDate)
    }

    private static func validateGuideItemSchedule(
        _ rule: ScheduleRule,
        memberId: String,
        guideId: String
    ) throws {
        guard rule.calendar == .gregorian else {
            throw error("Guide Todo schedule calendar must be Gregorian.")
        }
        try TodoContract(
            id: "guide-create-preflight",
            guideId: guideId,
            subscriptionId: "guide-subscription-preflight",
            title: "Guide Todo",
            subjectKind: .member,
            subjectMemberId: memberId,
            anchorRef: AnchorRef(memberId: memberId, kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: rule,
            shiftIntent: .none,
            status: .pending
        ).validatePersistence()
        if let unsupportedFields = unsupportedGuideTargetFields(rule.target),
           !unsupportedFields.isEmpty {
            let fields = unsupportedFields.joined(separator: ", ")
            throw error("Guide Todo schedule target uses unsupported fields: \(fields).")
        }
        if let unsupportedFields = rule.windowDuration?.dateComponents?.unsupportedTodoSchedulingFields,
           !unsupportedFields.isEmpty {
            let fields = unsupportedFields.joined(separator: ", ")
            throw error("Guide Todo window duration uses unsupported fields: \(fields).")
        }
    }

    private static func exactISODate(_ value: String) -> Date? {
        guard let date = Date.fromISODateString(value), date.isoDateString == value else {
            return nil
        }
        return date
    }

    private static func requireNonEmpty(_ value: String, message: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw error(message)
        }
    }

    private static func unsupportedGuideTargetFields(_ components: DateComponents?) -> [String]? {
        guard let components else { return nil }
        let supportedFields: Set<String> = ["year", "month", "weekOfYear", "weekOfMonth", "day"]
        return [
            "era", "hour", "minute", "second", "nanosecond",
            "weekday", "weekdayOrdinal", "quarter", "yearForWeekOfYear"
        ]
            .filter { !supportedFields.contains($0) && components.value(forNamedComponent: $0) != nil }
    }

    private static func error(_ message: String) -> NSError {
        NSError(
            domain: "TodoCreateMutationValidator",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

private extension DateComponents {
    func value(forNamedComponent name: String) -> Int? {
        switch name {
        case "era": return era
        case "hour": return hour
        case "minute": return minute
        case "second": return second
        case "nanosecond": return nanosecond
        case "weekday": return weekday
        case "weekdayOrdinal": return weekdayOrdinal
        case "quarter": return quarter
        case "yearForWeekOfYear": return yearForWeekOfYear
        default: return nil
        }
    }
}
