import Foundation
@preconcurrency import FirebaseFirestore

// MARK: - Protocol (Foundation-only types)

struct ChildInput {
    let name: String
    let gender: String
    let birthDate: Date
    let isBorn: Bool
}

struct FamilyCreationResult: Sendable {
    let familyId: String
    let childMemberIds: [String]  // ordered same as input children
}

struct JoinFamilyResult: Sendable {
    let familyId: String
    let parentMemberId: String
    let childMemberIds: [String]
}

struct InviteResult: Sendable {
    let token: String
    let shortCode: String
}

struct Invite: Sendable {
    let token: String
    let familyId: String
    let shortCode: String
    let createdBy: String
    let expiresAt: Date
    let used: Bool
}

enum InviteError: Error {
    case inviteExpired
    case inviteAlreadyUsed
    case inviteNotFound
    case alreadyInFamily
    case familyNotFound
}

struct DepartParentTransactionContext {
    let familyRef: DocumentReference
    let memberRef: DocumentReference
    let userRef: DocumentReference
    let memberId: String
    let userId: String
    let now: Date
}

@MainActor
protocol FamilyRepositoryProtocol: Sendable {
    func createFamily(
        userId: String, memberName: String, gender: String,
        birthDate: Date?, children: [ChildInput]
    ) async throws -> FamilyCreationResult
    func fetchMembersWithNullBirthDate(familyId: String) async throws -> [[String: Any]]
    func createInvite(familyId: String, userId: String) async throws -> InviteResult
    func lookupInvite(token: String) async throws -> Invite?
    func lookupInviteByShortCode(_ code: String) async throws -> Invite?
    func createExtendedMember(familyId: String, label: String) async throws -> FamilyMemberInfo
    func joinFamily(
        familyId: String, userId: String,
        inviteToken: String, children: [ChildInput]
    ) async throws -> JoinFamilyResult
    func archiveMember(familyId: String, memberId: String, userId: String, reason: String) async throws
    func restoreMember(
        familyId: String,
        memberId: String,
        restoreTodos: Bool,
        expectedMemberRevision: Int
    ) async throws -> MemberRestoreReply
    func departParent(familyId: String, memberId: String, userId: String) async throws
    func updateMemberBirthDate(
        familyId: String,
        memberId: String,
        birthDate: Date,
        anchors: [MemberAnchor]
    ) async throws
    func backfillMemberBirthCivilDate(familyId: String, memberId: String, civilDate: String) async throws -> Bool
}

extension FamilyRepositoryProtocol {
    func updateMemberBirthDate(
        familyId: String,
        memberId: String,
        birthDate: Date,
        anchors: [MemberAnchor]
    ) async throws {
        throw NSError(
            domain: "FamilyRepository",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "This repository cannot correct a birth date."]
        )
    }

    func backfillMemberBirthCivilDate(familyId: String, memberId: String, civilDate: String) async throws -> Bool {
        throw NSError(
            domain: "FamilyRepository",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "This repository cannot backfill a civil birth date."]
        )
    }
}

// MARK: - Implementation

@MainActor
final class FamilyRepository: FamilyRepositoryProtocol {
    lazy var db = UserRepository.firestoreDB
}

extension FamilyRepository {
    func updateMemberBirthDate(
        familyId: String,
        memberId: String,
        birthDate: Date,
        anchors: [MemberAnchor]
    ) async throws {
        let update = Self.memberBirthDateUpdate(
            birthDate: birthDate,
            anchors: anchors,
            memberId: memberId
        )
        try await db.collection("family").document(familyId)
            .collection("members").document(memberId)
            .updateData(update)
    }

    func backfillMemberBirthCivilDate(familyId: String, memberId: String, civilDate: String) async throws -> Bool {
        let memberRef = db.collection("family").document(familyId)
            .collection("members").document(memberId)
        let written = try await db.runTransaction(
            Self.makeBirthCivilDateBackfillBlock(memberRef: memberRef, civilDate: civilDate)
        )
        return written as? Bool ?? false
    }

    nonisolated static func makeBirthCivilDateBackfillBlock(
        memberRef: DocumentReference,
        civilDate: String
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [memberRef, civilDate] transaction, errorPointer -> sending Any? in
            do {
                let snapshot = try transaction.getDocument(memberRef)
                guard snapshot.exists, !(snapshot.get("birth_civil_date") is String) else { return false }
                transaction.updateData([
                    "birth_civil_date": civilDate,
                    "updated_at": FieldValue.serverTimestamp()
                ], forDocument: memberRef)
                return true
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }

    static func memberBirthDateUpdate(
        birthDate: Date,
        anchors: [MemberAnchor],
        memberId: String
    ) -> [String: Any] {
        let corrected = anchorsReplacingBirthDate(anchors, memberId: memberId, birthDate: birthDate)
        let birth = MemberBirthDate.fields(pickedDate: birthDate)
        return [
            "birth_date": Timestamp(date: birth.timestamp),
            "birth_civil_date": birth.civilDate,
            "anchors": corrected.map { anchor -> [String: Any] in
                [
                    "member_id": anchor.memberId,
                    "kind": anchor.kind.rawValue,
                    "date": Timestamp(date: anchor.date)
                ]
            },
            "updated_at": FieldValue.serverTimestamp()
        ]
    }

    static func anchorsReplacingBirthDate(
        _ anchors: [MemberAnchor],
        memberId: String,
        birthDate: Date
    ) -> [MemberAnchor] {
        var replaced = false
        let updated = anchors.map { anchor -> MemberAnchor in
            guard anchor.kind == .birthDate, anchor.memberId == memberId else { return anchor }
            replaced = true
            return MemberAnchor(memberId: memberId, kind: .birthDate, date: birthDate)
        }
        guard !replaced else { return updated }
        return updated + [MemberAnchor(memberId: memberId, kind: .birthDate, date: birthDate)]
    }
}
