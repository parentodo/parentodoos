import Foundation

enum TodoCreateMutationValidator {
    static func validateCustomTodoCreate(
        familyId: String,
        request: TodoCustomTodoRequest
    ) throws {
        try requireNonEmpty(familyId, message: ErrorText.familyNotLoaded)
        try requireNonEmpty(
            request.actorMemberId,
            message: ErrorText.activeParentRequired
        )
        try requireNonEmpty(request.title, message: ErrorText.titleRequired)
        try validateSubject(subjectKind: request.subjectKind, memberIds: request.memberIds)
        _ = try validateWindow(start: request.windowStart, end: request.windowEnd)
        if let selection = request.selection {
            guard selection.isValid,
                  let today = request.today,
                  CivilDatePolicy.isCanonical(today),
                  let firstWeekday = request.firstWeekday,
                  (1...7).contains(firstWeekday) else {
                throw error(ErrorText.dateRangeInvalid)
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
            throw error(ErrorText.titleTooLong)
        }
        guard request.guideId == nil else {
            throw error(ErrorText.customTodoLinkedToGuide)
        }
        guard request.subjectKind != .undetermined else {
            throw error(ErrorText.memberOrFamilyRequired)
        }
        guard request.dueAt == nil || request.precision == .day else {
            throw error(ErrorText.dueDateNeedsSingleDay)
        }
    }

    static func validateGuideCreate(
        familyId: String,
        guide: Guide,
        memberId: String
    ) throws {
        try requireNonEmpty(familyId, message: ErrorText.familyNotLoaded)
        try requireNonEmpty(memberId, message: ErrorText.guideMemberRequired)
        try requireNonEmpty(guide.id, message: ErrorText.guideInvalid)
        try requireNonEmpty(guide.title, message: ErrorText.guideInvalid)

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
            try requireNonEmpty(memberId, message: ErrorText.inactiveMember)
        }
        switch subjectKind {
        case .member:
            guard !memberIds.isEmpty else {
                throw error(ErrorText.subjectRequired)
            }
        case .family:
            guard memberIds.isEmpty else {
                throw error(ErrorText.familyExcludesMembers)
            }
        case .undetermined:
            guard memberIds.isEmpty else {
                throw error(ErrorText.undeterminedExcludesMembers)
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
            throw error(ErrorText.inactiveMember)
        }
    }

    @discardableResult
    static func validateWindow(start: String, end: String) throws -> (Date, Date) {
        guard let startDate = exactISODate(start),
              let endDate = exactISODate(end) else {
            throw error(ErrorText.dateOnlyScheduleInvalid)
        }
        guard startDate <= endDate else {
            throw error(ErrorText.startAfterEnd)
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
            .filter { !supportedFields.contains($0) && value(of: components, named: $0) != nil }
    }

    private static func error(_ message: String) -> NSError {
        NSError(
            domain: "TodoCreateMutationValidator",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

private func value(of components: DateComponents, named name: String) -> Int? {
    switch name {
    case "era": return components.era
    case "hour": return components.hour
    case "minute": return components.minute
    case "second": return components.second
    case "nanosecond": return components.nanosecond
    case "weekday": return components.weekday
    case "weekdayOrdinal": return components.weekdayOrdinal
    case "quarter": return components.quarter
    case "yearForWeekOfYear": return components.yearForWeekOfYear
    default: return nil
    }
}
