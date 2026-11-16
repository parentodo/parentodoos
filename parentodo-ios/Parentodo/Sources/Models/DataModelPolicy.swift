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
    let anchor: GuideAnchor?
    let anchorBackfill: GuideAnchorBackfill?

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
        approvedAt: Date? = nil,
        anchor: GuideAnchor? = nil,
        anchorBackfill: GuideAnchorBackfill? = nil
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
        self.anchor = anchor
        self.anchorBackfill = anchorBackfill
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
            approvedAt: approvedAt,
            anchor: anchor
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
            approvedAt: date,
            anchor: anchor
        )
    }
}
