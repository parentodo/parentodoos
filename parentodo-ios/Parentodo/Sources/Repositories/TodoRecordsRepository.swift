import Foundation
import FirebaseFirestore

// MARK: - Todo Firestore Model

/// Firestore document representation of a resolved todo.
struct Todo: Identifiable, Sendable, Equatable {
    let id: String                    // Firestore document ID
    let guideId: String?                // null = custom todo
    let guideItemId: String?       // null = custom todo
    let subscriptionId: String?          // GuideSubscription document ID; nil for manual todos
    var title: String
    let assignedMemberId: String?
    let subjectKindOverride: SubjectKind?
    let subjectMemberIdOverride: String?
    let anchorRef: AnchorRef?
    let anchorOffset: DateComponents?
    let scheduleRule: ScheduleRule?   // immutable, null for custom
    var shiftIntent: ShiftIntent?
    let guideVersion: Int?
    var userDeltaDays: Int
    var sortOrder: Int
    var windowStart: String           // "YYYY-MM-DD"
    var windowEnd: String             // "YYYY-MM-DD"
    var precision: Precision
    var dueAt: Date?
    var memo: String?
    var status: TodoStatus
    var completedAt: Date?
    let taskType: TaskType?           // immutable, assigned at creation from GuideItem; nil = Track 1 safety default
    let createdAt: Date?              // Firestore created_at; used as tie-breaker when windowStart is identical
    let archivedAt: Date?
    let archivedBy: String?
    let deletedAt: Date?
    let pendingPurgeAt: Date?

    init(
        id: String,
        guideId: String?,
        guideItemId: String?,
        subscriptionId: String? = nil,
        title: String,
        assignedMemberId: String?,
        subjectKindOverride: SubjectKind? = nil,
        subjectMemberIdOverride: String? = nil,
        anchorRef: AnchorRef? = nil,
        anchorOffset: DateComponents? = nil,
        scheduleRule: ScheduleRule?,
        shiftIntent: ShiftIntent? = nil,
        guideVersion: Int? = nil,
        userDeltaDays: Int,
        sortOrder: Int,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        dueAt: Date?,
        memo: String?,
        status: TodoStatus,
        completedAt: Date?,
        taskType: TaskType?,
        createdAt: Date?,
        archivedAt: Date? = nil,
        archivedBy: String? = nil,
        deletedAt: Date? = nil,
        pendingPurgeAt: Date? = nil
    ) {
        self.id = id
        self.guideId = guideId
        self.guideItemId = guideItemId
        self.subscriptionId = subscriptionId
        self.title = title
        self.assignedMemberId = assignedMemberId
        self.subjectKindOverride = subjectKindOverride
        self.subjectMemberIdOverride = subjectMemberIdOverride
        self.anchorRef = anchorRef
        self.anchorOffset = anchorOffset
        self.scheduleRule = scheduleRule
        self.shiftIntent = shiftIntent
        self.guideVersion = guideVersion
        self.userDeltaDays = userDeltaDays
        self.sortOrder = sortOrder
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.precision = precision
        self.dueAt = dueAt
        self.memo = memo
        self.status = status
        self.completedAt = completedAt
        self.taskType = taskType
        self.createdAt = createdAt
        self.archivedAt = archivedAt
        self.archivedBy = archivedBy
        self.deletedAt = deletedAt
        self.pendingPurgeAt = pendingPurgeAt
    }

    /// Composite identity used by ForEach to force row teardown/rebuild whenever
    /// the schedule shifts or status changes. Including windowStart / windowEnd
    /// / userDeltaDays / sortOrder / status means a mutation produces a fresh
    /// ForEach element identity, which bypasses SwiftUI's stale-body cache on
    /// @Observable updates.
    var renderIdentity: String {
        "\(id)|\(windowStart)|\(windowEnd)|\(userDeltaDays)|\(sortOrder)|\(status.rawValue)"
    }
}

// MARK: - Guide Firestore Model

/// Firestore document for a guide instance (created when user picks a Guide).
struct GuideRecord: Identifiable, Sendable {
    let id: String                    // Firestore document ID
    let sourceGuideId: String         // matches Guide.id
    let anchorType: AnchorType
    let assignedMemberIds: [String]
    let guideVersion: Int
    let createdAt: Date?
    let updatedAt: Date?
    let unsubscribedAt: Date?
    let pendingUpgradeTo: Int?
    let subscriptions: [GuideSubscription]

    init(
        id: String,
        sourceGuideId: String,
        anchorType: AnchorType,
        assignedMemberIds: [String],
        guideVersion: Int = 1,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        unsubscribedAt: Date? = nil,
        pendingUpgradeTo: Int? = nil,
        subscriptions: [GuideSubscription] = []
    ) {
        self.id = id
        self.sourceGuideId = sourceGuideId
        self.anchorType = anchorType
        self.assignedMemberIds = assignedMemberIds
        self.guideVersion = guideVersion
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.unsubscribedAt = unsubscribedAt
        self.pendingUpgradeTo = pendingUpgradeTo
        self.subscriptions = subscriptions
    }
}
