import Foundation

enum TodoCreateMutationValidator {
    static func validateCustomTodoCreate(
        familyId: String,
        request: TodoCustomTodoRequest
    ) throws {
        try requireNonEmpty(familyId, message: "Family not loaded. Please try again.")
        try requireNonEmpty(
            request.actorMemberId,
            message: "Choose an active parent before saving this Todo."
        )
        try requireNonEmpty(request.title, message: "Enter a Todo title before saving.")
        try validateSubject(subjectKind: request.subjectKind, memberIds: request.memberIds)
        _ = try validateWindow(start: request.windowStart, end: request.windowEnd)
        if let selection = request.selection {
            guard selection.isValid,
                  let today = request.today,
                  CivilDatePolicy.isCanonical(today),
                  let firstWeekday = request.firstWeekday,
                  (1...7).contains(firstWeekday) else {
                throw error("Choose a valid date range before saving this Todo.")
            }
        }
        try validateCustomTodoIntent(request)

        let subjectMemberId = request.subjectKind == .member ? request.memberIds.first : nil
        try validateTodoDocumentCreate(
            request: TodoDocumentCreateValidationRequest(
                todoId: "create-preflight",
                title: request.title,
                subjectKind: request.subjectKind,
                subjectMemberId: subjectMemberId,
                guideId: request.guideId,
                subscriptionId: nil,
                anchorRef: nil,
                anchorOffset: nil,
                scheduleRule: nil,
                shiftIntent: .pinned(
                    start: request.windowStart,
                    end: request.windowEnd,
                    precision: request.precision
                ),
                status: .pending
            )
        )
    }

    private static func validateCustomTodoIntent(_ request: TodoCustomTodoRequest) throws {
        guard request.title.trimmingCharacters(in: .whitespacesAndNewlines).count <= 200 else {
            throw error("Keep the Todo title to 200 characters or fewer.")
        }
        guard request.guideId == nil else {
            throw error("Custom Todos cannot be linked to a guide.")
        }
        guard request.subjectKind != .undetermined else {
            throw error("Choose a member or Family before saving this Todo.")
        }
        guard request.dueAt == nil || request.precision == .day else {
            throw error("A due date needs a single-day schedule.")
        }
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

    static func validateTodoDocumentCreate(
        request: TodoDocumentCreateValidationRequest
    ) throws {
        try TodoContract(
            id: request.todoId,
            guideId: request.guideId,
            subscriptionId: request.subscriptionId,
            title: request.title,
            subjectKind: request.subjectKind,
            subjectMemberId: request.subjectMemberId,
            anchorRef: request.anchorRef,
            anchorOffset: request.anchorOffset,
            scheduleRule: request.scheduleRule,
            shiftIntent: request.shiftIntent,
            status: request.status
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

    static func validateCustomTodoSubjectMembers(
        subjectKind: SubjectKind,
        memberIds: [String],
        activeMemberIds: Set<String>
    ) throws {
        guard subjectKind == .member else { return }
        guard memberIds.allSatisfy(activeMemberIds.contains) else {
            throw error("Choose an active family member before saving.")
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
            anchorRef: AnchorRef(ownerMemberId: memberId, kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: rule,
            shiftIntent: .unchanged,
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
        CivilDatePolicy.parse(value)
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
