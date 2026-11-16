import Foundation

// MARK: - Todo persistence validation

struct TodoContract: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let guideId: String?
    let subscriptionId: String?
    let title: String
    let subjectKind: SubjectKind
    let subjectMemberId: String?
    let anchorRef: AnchorRef?
    let anchorOffset: DateComponents?
    let scheduleRule: ScheduleRule?
    let shiftIntent: ShiftIntent
    let status: TodoStatus

    init(
        id: String,
        guideId: String?,
        subscriptionId: String? = nil,
        title: String,
        subjectKind: SubjectKind,
        subjectMemberId: String?,
        anchorRef: AnchorRef?,
        anchorOffset: DateComponents?,
        scheduleRule: ScheduleRule?,
        shiftIntent: ShiftIntent,
        status: TodoStatus
    ) {
        self.id = id
        self.guideId = guideId
        self.subscriptionId = subscriptionId
        self.title = title
        self.subjectKind = subjectKind
        self.subjectMemberId = subjectMemberId
        self.anchorRef = anchorRef
        self.anchorOffset = anchorOffset
        self.scheduleRule = scheduleRule
        self.shiftIntent = shiftIntent
        self.status = status
    }

    func validationErrors() -> [TodoValidationError] {
        var errors: [TodoValidationError] = []
        appendIdentityErrors(to: &errors)
        appendSubjectErrors(to: &errors)
        appendAnchorErrors(to: &errors)
        appendDateComponentErrors(to: &errors)
        return errors
    }

    func validatePersistence() throws {
        if let firstError = validationErrors().first {
            throw firstError
        }
    }

    private func appendIdentityErrors(to errors: inout [TodoValidationError]) {
        if id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(.blankTodoId)
        }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(.blankTodoTitle)
        }
    }

    private func appendSubjectErrors(to errors: inout [TodoValidationError]) {
        if subjectKind == .member && subjectMemberId == nil {
            errors.append(.memberSubjectRequiresMemberId)
        }
        if subjectKind != .member && subjectMemberId != nil {
            errors.append(.onlyMemberSubjectCanStoreMemberId)
        }
    }

    private func appendAnchorErrors(to errors: inout [TodoValidationError]) {
        let hasAnchorDrivenSchedule = scheduleRule != nil || anchorOffset != nil
        if let anchorRef,
           anchorRef.ownerMemberId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(.anchorRefRequiresOwnerMemberId)
        }
        if hasAnchorDrivenSchedule && anchorRef == nil {
            errors.append(.anchorDrivenTodoRequiresAnchorRef)
        }
        if !hasAnchorDrivenSchedule && !shiftIntent.isPinned {
            errors.append(.floatingTodoRequiresPinnedWindow)
        }
        if case .pinned(let start, let end, _) = shiftIntent,
           start > end {
            errors.append(.pinnedWindowStartAfterEnd)
        }
    }

    private func appendDateComponentErrors(to errors: inout [TodoValidationError]) {
        errors.appendUnsupportedFields(from: anchorOffset, context: "anchorOffset")
        errors.appendUnsupportedFields(from: scheduleRule?.distance, context: "scheduleRule.distance")
        errors.appendUnsupportedFields(from: scheduleRule?.minIntervalFromPrevious, context: "scheduleRule.minInterval")
        if case .relativeOffset(let offset) = shiftIntent {
            errors.appendUnsupportedFields(from: offset, context: "shiftIntent.relativeOffset")
        }
    }
}

enum TodoValidationError: Error, Equatable, Sendable {
    case blankTodoId
    case blankTodoTitle
    case memberSubjectRequiresMemberId
    case onlyMemberSubjectCanStoreMemberId
    case anchorDrivenTodoRequiresAnchorRef
    case anchorRefRequiresOwnerMemberId
    case floatingTodoRequiresPinnedWindow
    case pinnedWindowStartAfterEnd
    case unsupportedDateComponents(context: String, fields: [String])
}

extension TodoValidationError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .blankTodoId:
            return ErrorText.invalidTodoId
        case .blankTodoTitle:
            return ErrorText.titleRequired
        case .memberSubjectRequiresMemberId:
            return ErrorText.subjectRequired
        case .onlyMemberSubjectCanStoreMemberId:
            return ErrorText.memberOnlySubject
        case .anchorDrivenTodoRequiresAnchorRef:
            return ErrorText.guideAnchorRequired
        case .anchorRefRequiresOwnerMemberId:
            return ErrorText.guideAnchorOwnerRequired
        case .floatingTodoRequiresPinnedWindow:
            return ErrorText.dateRequired
        case .pinnedWindowStartAfterEnd:
            return ErrorText.startAfterEnd
        case .unsupportedDateComponents(let context, let fields):
            return "\(context) uses unsupported schedule fields: \(fields.joined(separator: ", "))."
        }
    }
}

private extension Array where Element == TodoValidationError {
    mutating func appendUnsupportedFields(from components: DateComponents?, context: String) {
        guard let fields = components?.unsupportedTodoSchedulingFields,
              !fields.isEmpty else { return }
        append(.unsupportedDateComponents(context: context, fields: fields))
    }
}
