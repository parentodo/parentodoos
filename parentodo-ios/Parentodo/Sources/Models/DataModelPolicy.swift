import Foundation

// MARK: - Member and anchor policy

enum MemberRole: String, Codable, CaseIterable, Sendable {
    case parent
    case child
    case extended
}
struct MemberAnchor: Codable, Equatable, Sendable {
    let memberId: String
    let kind: AnchorKind
    let date: Date
}
enum SubjectKind: String, Codable, CaseIterable, Sendable {
    case member
    case family
    case undetermined
}
// MARK: - Guide subscription and todo audit policy

struct GuideSubscription: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let guideId: String
    let subjectKind: SubjectKind
    let subjectMemberId: String?
    let anchorRef: AnchorRef?
    let guideVersion: Int
    let revisionDate: Date?
    let startedAt: Date
    let unsubscribedAt: Date?
    let pendingUpgradeTo: Int?
    let approvedAt: Date?

    init(
        id: String,
        guideId: String,
        subjectKind: SubjectKind = .member,
        subjectMemberId: String?,
        anchorRef: AnchorRef?,
        guideVersion: Int,
        startedAt: Date,
        revisionDate: Date? = nil,
        unsubscribedAt: Date? = nil,
        pendingUpgradeTo: Int? = nil,
        approvedAt: Date? = nil
    ) {
        self.id = id
        self.guideId = guideId
        self.subjectKind = subjectKind
        self.subjectMemberId = subjectMemberId
        self.anchorRef = anchorRef
        self.guideVersion = guideVersion
        self.revisionDate = revisionDate
        self.startedAt = startedAt
        self.unsubscribedAt = unsubscribedAt
        self.pendingUpgradeTo = pendingUpgradeTo
        self.approvedAt = approvedAt
    }

    var isActive: Bool {
        unsubscribedAt == nil
    }

    var isUpgradePending: Bool {
        pendingUpgradeTo != nil
    }

    func unsubscribed(at date: Date) -> Self {
        Self(
            id: id,
            guideId: guideId,
            subjectKind: subjectKind,
            subjectMemberId: subjectMemberId,
            anchorRef: anchorRef,
            guideVersion: guideVersion,
            startedAt: startedAt,
            revisionDate: revisionDate,
            unsubscribedAt: date,
            pendingUpgradeTo: pendingUpgradeTo,
            approvedAt: approvedAt
        )
    }

    func approvingPendingUpgrade(at date: Date) -> Self {
        Self(
            id: id,
            guideId: guideId,
            subjectKind: subjectKind,
            subjectMemberId: subjectMemberId,
            anchorRef: anchorRef,
            guideVersion: pendingUpgradeTo ?? guideVersion,
            startedAt: startedAt,
            revisionDate: revisionDate,
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: nil,
            approvedAt: date
        )
    }
}

struct TodoSnapshot: Codable, Equatable, Sendable {
    let todoId: String
    let title: String
    let status: TodoStatus
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let shiftIntent: ShiftIntent
    let subjectKind: SubjectKind
    let subjectMemberId: String?
    let guideId: String?
    let guideVersion: Int?
    let subscriptionId: String?
    let updatedBy: String?
    let completedBy: String?
    let completedAt: Date?
    let occurredOn: String?
    let subjectName: String?
    let completerName: String?

    init(
        todoId: String,
        title: String,
        status: TodoStatus,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        shiftIntent: ShiftIntent,
        subjectKind: SubjectKind,
        subjectMemberId: String?,
        guideId: String? = nil,
        guideVersion: Int? = nil,
        subscriptionId: String? = nil,
        updatedBy: String? = nil,
        completedBy: String? = nil,
        completedAt: Date? = nil,
        occurredOn: String? = nil,
        subjectName: String? = nil,
        completerName: String? = nil
    ) {
        self.todoId = todoId
        self.title = title
        self.status = status
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.precision = precision
        self.shiftIntent = shiftIntent
        self.subjectKind = subjectKind
        self.subjectMemberId = subjectMemberId
        self.guideId = guideId
        self.guideVersion = guideVersion
        self.subscriptionId = subscriptionId
        self.updatedBy = updatedBy
        self.completedBy = completedBy
        self.completedAt = completedAt
        self.occurredOn = occurredOn
        self.subjectName = subjectName
        self.completerName = completerName
    }
}

enum TodoActivityAction: Codable, CaseIterable, RawRepresentable, Sendable {
    case todoCreated
    case todoDone
    case todoUndone
    case todoSkipped
    case todoShifted
    case todoPinned
    case todoArchived
    case todoRestored
    case todoHardDeleted
    case memberArchived
    case memberDeleted
    case memberRestored
    case subscriptionSubscribed
    case subscriptionUnsubscribed
    case guideUpgradeApplied
    case chainShiftConflict
    case memberAnchorRecalculated

    static let allCases: [Self] = [
        .todoCreated,
        .todoDone,
        .todoUndone,
        .todoSkipped,
        .todoShifted,
        .todoPinned,
        .todoArchived,
        .todoRestored,
        .todoHardDeleted,
        .memberArchived,
        .memberDeleted,
        .memberRestored,
        .subscriptionSubscribed,
        .subscriptionUnsubscribed,
        .guideUpgradeApplied,
        .chainShiftConflict,
        .memberAnchorRecalculated
    ]

    init?(rawValue: String) {
        switch rawValue {
        case ".todoCreated", "todoCreated":
            self = .todoCreated
        case ".todoDone", ".todoCompleted", "todoDone", "todoCompleted":
            self = .todoDone
        case ".todoUndone", ".todoUncompleted", "todoUndone", "todoUncompleted":
            self = .todoUndone
        case ".todoSkipped", "todoSkipped":
            self = .todoSkipped
        case ".todoShifted", ".todoShiftedSolo", ".todoShiftedChain",
             "todoShifted", "todoShiftedSolo", "todoShiftedChain":
            self = .todoShifted
        case ".todoPinned", "todoPinned":
            self = .todoPinned
        case ".todoArchived", "todoArchived":
            self = .todoArchived
        case ".todoRestored", "todoRestored":
            self = .todoRestored
        case ".todoHardDeleted", "todoHardDeleted":
            self = .todoHardDeleted
        case ".memberArchived", "memberArchived":
            self = .memberArchived
        case ".memberDeleted", "memberDeleted":
            self = .memberDeleted
        case ".memberRestored", "memberRestored":
            self = .memberRestored
        case ".subscriptionSubscribed", "subscriptionSubscribed":
            self = .subscriptionSubscribed
        case ".subscriptionUnsubscribed", "subscriptionUnsubscribed":
            self = .subscriptionUnsubscribed
        case ".guideUpgradeApplied", ".guideMigrationApplied",
             "guideUpgradeApplied", "guideMigrationApplied":
            self = .guideUpgradeApplied
        case ".chainShiftConflict", "chainShiftConflict":
            self = .chainShiftConflict
        case ".memberAnchorRecalculated", "memberAnchorRecalculated":
            self = .memberAnchorRecalculated
        default:
            return nil
        }
    }

    var rawValue: String {
        switch self {
        case .todoCreated:
            return ".todoCreated"
        case .todoDone:
            return ".todoDone"
        case .todoUndone:
            return ".todoUndone"
        case .todoSkipped:
            return ".todoSkipped"
        case .todoShifted:
            return ".todoShifted"
        case .todoPinned:
            return ".todoShifted"
        case .todoArchived:
            return ".todoArchived"
        case .todoRestored:
            return ".todoRestored"
        case .todoHardDeleted:
            return ".todoHardDeleted"
        case .memberArchived:
            return ".memberArchived"
        case .memberDeleted:
            return ".memberDeleted"
        case .memberRestored:
            return ".memberRestored"
        case .subscriptionSubscribed:
            return ".subscriptionSubscribed"
        case .subscriptionUnsubscribed:
            return ".subscriptionUnsubscribed"
        case .guideUpgradeApplied:
            return ".guideUpgradeApplied"
        case .chainShiftConflict:
            return ".chainShiftConflict"
        case .memberAnchorRecalculated:
            return ".memberAnchorRecalculated"
        }
    }
}
