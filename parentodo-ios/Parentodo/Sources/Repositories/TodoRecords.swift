import Foundation
import FirebaseFirestore

// MARK: - Todo Firestore Model

/// Firestore document representation of a resolved todo.
struct Todo: Identifiable, Sendable, Equatable {
    let id: String                    // Firestore document ID
    let guideId: String?                // null = custom todo
    let sourceGuideId: String?           // Canonical Guide provenance across migration aliases
    let sourceGuideItemId: String?       // GuideItem provenance; nil for manual/custom todos
    let subscriptionId: String?          // GuideSubscription document ID; nil for manual todos
    var title: String
    let subjectKindOverride: SubjectKind?
    let subjectMemberIdOverride: String?
    let anchorRef: AnchorRef?
    let anchorOffset: DateComponents?
    let scheduleRule: ScheduleRule?   // immutable, null for custom
    var shiftIntent: ShiftIntent?
    var guideVersion: Int?
    var sortOrder: Int
    var windowStart: String           // "YYYY-MM-DD"
    var windowEnd: String             // "YYYY-MM-DD"
    var precision: Precision
    var dueAt: Date?
    var memo: String?
    var status: TodoStatus
    let updatedAt: Date?
    var updatedBy: String?
    var completedBy: String?
    var completedAt: Date?
    var occurredOn: String?           // "YYYY-MM-DD" actual occurrence date
    let taskType: TaskType?           // immutable, assigned at creation from GuideItem; nil = Track 1 safety default
    let createdAt: Date?              // Firestore created_at; used as tie-breaker when windowStart is identical
    let archivedAt: Date?
    let archivedBy: String?
    let deletedAt: Date?
    let pendingPurgeAt: Date?
    let previousStatus: TodoStatus?

    /// A custom Todo edits its own fields; a Guide Todo takes its window and rule from the Guide (U26).
    var isDetailsEditable: Bool { guideId == nil }

    /// A Todo that came from a Guide; the name it shows comes from the Store (U18).
    var isGuideTodo: Bool { guideId != nil }

    init(
        id: String,
        guideId: String? = nil,
        sourceGuideId: String? = nil,
        sourceGuideItemId: String? = nil,
        subscriptionId: String? = nil,
        title: String,
        subjectKindOverride: SubjectKind? = nil,
        subjectMemberIdOverride: String? = nil,
        anchorRef: AnchorRef? = nil,
        anchorOffset: DateComponents? = nil,
        scheduleRule: ScheduleRule? = nil,
        shiftIntent: ShiftIntent? = nil,
        guideVersion: Int? = nil,
        sortOrder: Int,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        dueAt: Date?,
        memo: String?,
        status: TodoStatus,
        updatedAt: Date? = nil,
        updatedBy: String? = nil,
        completedBy: String? = nil,
        completedAt: Date?,
        occurredOn: String? = nil,
        taskType: TaskType?,
        createdAt: Date?,
        archivedAt: Date? = nil,
        archivedBy: String? = nil,
        deletedAt: Date? = nil,
        pendingPurgeAt: Date? = nil,
        previousStatus: TodoStatus? = nil
    ) {
        self.id = id
        self.guideId = guideId
        self.sourceGuideId = sourceGuideId
        self.sourceGuideItemId = sourceGuideItemId
        self.subscriptionId = subscriptionId
        self.title = title
        self.subjectKindOverride = subjectKindOverride
        self.subjectMemberIdOverride = subjectMemberIdOverride
        self.anchorRef = anchorRef
        self.anchorOffset = anchorOffset
        self.scheduleRule = scheduleRule
        self.shiftIntent = shiftIntent
        self.guideVersion = guideVersion
        self.sortOrder = sortOrder
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.precision = precision
        self.dueAt = dueAt
        self.memo = memo
        self.status = status
        self.updatedAt = updatedAt
        self.updatedBy = updatedBy
        self.completedBy = completedBy
        self.completedAt = completedAt
        self.occurredOn = occurredOn
        self.taskType = taskType
        self.createdAt = createdAt
        self.archivedAt = archivedAt
        self.archivedBy = archivedBy
        self.deletedAt = deletedAt
        self.pendingPurgeAt = pendingPurgeAt
        self.previousStatus = previousStatus
    }

    /// Composite identity used by ForEach to force row teardown/rebuild whenever
    /// the schedule shifts or status changes. Including windowStart / windowEnd /
    /// sortOrder / status means a mutation produces a fresh ForEach element identity,
    /// which bypasses SwiftUI's stale-body cache on @Observable updates.
    var renderIdentity: String {
        "\(id)|\(windowStart)|\(windowEnd)|\(sortOrder)|\(status.rawValue)"
    }
}

// MARK: - Guide Firestore Model

/// Firestore document for a guide instance (created when user picks a Guide).
struct GuideRecord: Identifiable, Sendable {
    let id: String                    // Firestore document ID
    let sourceGuideId: String         // matches Guide.id
    let anchorType: AnchorType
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
        self.guideVersion = guideVersion
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.unsubscribedAt = unsubscribedAt
        self.pendingUpgradeTo = pendingUpgradeTo
        self.subscriptions = subscriptions
    }
}
